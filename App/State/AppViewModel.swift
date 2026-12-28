import Foundation
import Observation
import DiaryCore
#if canImport(Network)
import Network
#endif
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

public enum DiaryViewMode: String, CaseIterable, Identifiable, Sendable {
    case day = "День"
    case week = "Неделя"

    public var id: String { rawValue }
}

enum GradeDestination: Hashable, Sendable {
    case subject(String)
    case subjectInPeriod(periodID: Int, subjectName: String)
    case work(periodID: Int, markID: Int)
}

public enum GradesSelectionMode: Hashable, Identifiable, Sendable {
    case period(PeriodItemDTO)
    case finalGrades

    public var id: String {
        switch self {
        case .period(let p): return "period_\(p.id)"
        case .finalGrades: return "final"
        }
    }

    public var title: String {
        switch self {
        case .period(let p): return p.name
        case .finalGrades: return "Итоговые"
        }
    }
}

@Observable
@MainActor
public final class AppViewModel {
    public let preferences: DiaryPreferences
    public let haptics: HapticsManager
    public let tokenManager: SessionTokenManager
    public let api: DiaryAPIClient
    public let syncHubClient: SyncHubClient
    public let liveActivity = LessonLiveActivityController()
    public let biometricLock = BiometricLockManager()
    public let notifications = DiaryNotificationManager()
    @ObservationIgnored private let syncHubCircuitBreaker: SyncHubCircuitBreaker
    @ObservationIgnored private let syncHubTokenStorage: any SecretStringStorage
    @ObservationIgnored private let cache: LocalCacheStore
    @ObservationIgnored private let scopeGuard = StudentScopeGuard()
#if canImport(Network)
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var lastNetworkSignature: String?
#endif

    // Auth & Root Navigation
    public var isAuthenticated = false
    public var isLoadingSession = true
    public var loginError: String?
    public var activeTab: DiaryTabID = .diary
    public var diaryViewMode: DiaryViewMode = .day
    public var showSettingsSheet = false
    public var openNotificationsOnSettingsAppear = false
    public var openSyncHubOnSettingsAppear = false
    public var globalBannerError: String?
    public var isRefreshingAll = false
    public var presentedTab: DiaryTabID?
    public var needsSignIn = false

    public var studentMonogram: String {
        guard let s = selectedStudent else { return "Д" }
        let f = s.firstName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)
        let l = s.surname.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)
        let combined = "\(f)\(l)".uppercased()
        return combined.isEmpty ? "Д" : combined
    }

    public var tomorrowRemainingCount: Int {
        latestSnapshot?.tomorrowRemainingCount ?? 0
    }

    public func scheduleNextSchoolRefresh() {
        let start = CalendarDay.today
        let extra = (0...7).map { start.addingDays($0) }.filter { day in
            day.isoWeekday > 5 && !slots(on: day).isEmpty
        }
        notifications.scheduleNextBackgroundRefresh(enabled: isAuthenticated && hasBackgroundAlertsEnabled,
                                                    extraSchoolDays: Set(extra))
    }

    public var hasBackgroundAlertsEnabled: Bool {
        preferences.notifyNewGrades || preferences.notifyGateway || preferences.notifyLowBalance || preferences.notifyHomeworkReminder
    }

    public var hasAnyAlertsEnabled: Bool {
        hasBackgroundAlertsEnabled || preferences.barkConfig.isConfigured
    }

    public var notificationsStatusLabel: String {
        if preferences.barkConfig.isConfigured {
            return "Bark"
        }
        if !hasAnyAlertsEnabled || notifications.isDenied {
            return "Выкл"
        }
        return notifications.isAuthorized ? "Вкл" : "Настроить"
    }

    // Student Scope
    public var students: [StudentProfile] = []
    public var selectedStudent: StudentProfile?

    // Homework & Diary
    public private(set) var calendar: DiaryCalendar?
    public var diarySections: [HomeworkDaySection] { calendar?.sections ?? [] }
    public private(set) var today = CalendarDay.today
    public var preparationDay: CalendarDay {
        calendar?.preparationDay(after: today) ?? PlannerEngine.preparationDay(today: today, sections: [])
    }

    /// Empty-day actions follow the date being viewed, even when it is weeks away from today.
    public func nextSchoolDay(after day: CalendarDay) -> CalendarDay? {
        guard let calendar else { return nil }
        let next = calendar.preparationDay(after: day)
        guard selectableDates.contains(next), !calendar.schedule.slots(on: next).isEmpty else { return nil }
        return next
    }

    public var diaryError: String?
    public var marksError: String?
    /// Single unified date shared across Diary and Schedule so tabs never drift out of sync.
    public var selectedDiaryDate: CalendarDay = .today
    public var diaryRangeStart: CalendarDay = CalendarDay.today.addingDays(-14)
    public var diaryRangeEnd: CalendarDay = CalendarDay.today.addingDays(14)
    public var isLoadingDiary = false
    private(set) var isRestoringDiary = false
    var lessonCoverage = LessonCoverage()
    var isWaitingForDiary: Bool { isRestoringDiary || isRefreshingAll || isLoadingDiary }
    public var rawLessons: [HomeworkLessonDTO] = []
    public var rawTimetable: [TimetableItem] = []

    // Subject catalog
    public var studiedSubjects: [StudiedSubject] = []

    // Grades & Periods
    public var schoolPeriods: [PeriodItemDTO] = []
    public var periods: [PeriodItemDTO] { schoolPeriods.filter { !$0.isVacation } }
    public var selectedGradeMode: GradesSelectionMode?
    var gradePath: [GradeDestination] = []
    public var marks: [MarkItemDTO] = []
    public var subjectGrades: [SubjectGradesSummary] = []
    public private(set) var currentPeriodSubjectGrades: [SubjectGradesSummary] = []
    public private(set) var gradeChangeJournal = GradeChangeJournal()
    public var suggestedCutoffInference: CutoffInferenceResult?
    public var isLoadingMarks = false

    public var currentPeriodKey: String? {
        guard case .period(let period) = selectedGradeMode else { return nil }
        return "p_\(period.id)"
    }

    public var latestPeriodMarks: [MarkItemDTO] {
        GradeCalculator.latestMarks(
            from: marks,
            excludePeriodSummaries: selectedGradeMode != .finalGrades,
            limit: 12
        )
    }

    public func gradeChanges(forSubject subjectName: String, periodKey: String? = nil) -> [GradeChangeEvent] {
        gradeChangeJournal.events(forSubject: subjectName, periodKey: periodKey)
    }

    public func clearGradeChangeJournal(periodKey: String? = nil) {
        gradeChangeJournal.clear(periodKey: periodKey)
        haptics.trigger(.confirm)
        guard let eduId = selectedStudent?.educationId else { return }
        let updated = gradeChangeJournal
        Task { await cache.saveGradeJournal(updated, educationId: eduId) }
    }

    func setPreviewGradeChangeJournal(_ journal: GradeChangeJournal) {
        gradeChangeJournal = journal
    }

    public func reapplyWorkWeights() {
        let isFinal = (selectedGradeMode == .finalGrades)
        let config = preferences.workWeights
        let grouped = GradeCalculator.groupBySubject(marks, excludePeriodSummaries: !isFinal, weightConfig: config)
        subjectGrades = grouped
        if case .period(let period) = selectedGradeMode,
           Self.pickCurrentPeriod(from: periods, today: today)?.id == period.id {
            currentPeriodSubjectGrades = grouped
        }
        publishSystemSnapshot(reindexSpotlight: true)
    }

    public func openSubjectInActivePeriod(_ subjectName: String, on day: CalendarDay) {
        let period = DiaryAPIClient.activePeriod(from: periods, on: day)
            ?? Self.pickCurrentPeriod(from: periods, today: today)
        openTab(.grades)
        if let period {
            if selectedGradeMode?.id != GradesSelectionMode.period(period).id {
                Task { await selectGradeMode(.period(period)) }
            }
            gradePath = [.subjectInPeriod(periodID: period.id, subjectName: subjectName)]
        } else {
            gradePath = [.subject(subjectName)]
        }
    }

    public func openCurrentPeriodFromFinalGrades(subjectName: String? = nil) {
        guard let active = Self.pickCurrentPeriod(from: periods, today: today) else { return }
        haptics.trigger(.navigation)
        if let subjectName, !subjectName.isEmpty {
            gradePath = [.subjectInPeriod(periodID: active.id, subjectName: subjectName)]
        } else {
            gradePath = []
        }
        Task { await selectGradeMode(.period(active)) }
    }

    public func acceptSuggestedCutoff() {
        guard let suggested = suggestedCutoffInference else { return }
        preferences.gradeRoundingCutoff = suggested.cutoff
        preferences.hasPromptedCutoffInference = true
        suggestedCutoffInference = nil
        haptics.trigger(.success)
        publishSystemSnapshot()
    }

    public func dismissSuggestedCutoff() {
        preferences.hasPromptedCutoffInference = true
        suggestedCutoffInference = nil
    }

    public func checkCutoffInferenceIfNeeded() async {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
        guard isAuthenticated,
              !preferences.hasUserCustomizedCutoff,
              !preferences.hasPromptedCutoffInference,
              suggestedCutoffInference == nil,
              let profile = selectedStudent else { return }
        let pastPeriods = periods.filter { period in
            guard let end = period.endDay else { return false }
            return end <= today
        }
        guard !pastPeriods.isEmpty else { return }

        var periodSamples: [(periodName: String, marks: [MarkItemDTO])] = []
        for period in pastPeriods {
            if let cached = await cache.loadMarks(educationId: profile.educationId, periodKey: "p_\(period.id)"),
               !cached.isEmpty {
                periodSamples.append((periodName: period.name, marks: cached))
            }
        }
        guard !periodSamples.isEmpty else { return }

        let finalMarks: [MarkItemDTO]
        if let cachedFinal = await cache.loadMarks(educationId: profile.educationId, periodKey: "final"), !cachedFinal.isEmpty {
            finalMarks = cachedFinal
        } else if let fetchedFinal = try? await api.fetchFinalGrades(educationId: profile.educationId, today: today), !fetchedFinal.isEmpty {
            await cache.saveMarks(fetchedFinal, educationId: profile.educationId, periodKey: "final")
            finalMarks = fetchedFinal
        } else {
            return
        }
        guard selectedStudent?.educationId == profile.educationId, !Task.isCancelled else { return }

        if let inferred = GradeCalculator.inferCutoff(
            periodMarksByPeriod: periodSamples,
            finalMarks: finalMarks,
            useWeights: preferences.isUsedWeight,
            weightConfig: preferences.workWeights
        ), abs(inferred.cutoff - preferences.gradeRoundingCutoff) >= 0.04 {
            suggestedCutoffInference = inferred
        }
    }

    // Schedule & System Snapshot
    public var latestSnapshot: SharedDiarySnapshot?
    public private(set) var bellTime = Date()

    public var liveLesson: LiveLessonState? {
        guard let snapshot = latestSnapshot?.forDay(CalendarDay(date: bellTime)), !snapshot.todayLessons.isEmpty else { return nil }
        let live = SharedDiarySnapshotStore.computeLiveLesson(from: snapshot.todayLessons, now: bellTime)
        return live.phase == .finished ? nil : live
    }

    /// One cancellable clock for all tabs. Text(timerInterval:) draws the countdown itself.
    public func followBells() async {
        let now = Date()
        bellTime = now
        let slots = latestSnapshot?.forDay(CalendarDay(date: now))?.todayLessons ?? []
        for boundary in SharedDiarySnapshotStore.bellBoundaryDates(from: slots, now: now, includeAccessory: true).dropFirst() {
            do { try await Task.sleep(for: .seconds(max(0, boundary.timeIntervalSinceNow))) }
            catch { return }
            guard !Task.isCancelled else { return }
            bellTime = Date()
            if CalendarDay(date: bellTime) != today {
                Task { await updateSchoolDay() }
                return
            }
            if let latestSnapshot, liveActivity.isActive {
                await liveActivity.syncActiveIfRunning(snapshot: latestSnapshot)
            }
        }
    }

    // Food & Turnstile
    public var foodAccounts: [FoodAccountDTO] = []
    public var foodSales: [FoodSaleDTO] = [] {
        didSet { foodSpending = FoodSpending(sales: foodSales, today: today) }
    }
    public private(set) var foodSpending = FoodSpending(sales: [], today: .today)
    var hasCurrentBalance = false
    public var canTransfer: Bool {
        hasCurrentBalance && !isTransferring && !isLoadingFood && foodError == nil &&
        foodAccounts.count >= 2 && foodAccounts.allSatisfy { !$0.id.isEmpty && $0.numericBalance != nil } &&
        Set(foodAccounts.map(\.id)).count == foodAccounts.count
    }
    public private(set) var salesUnavailable = false
    public var gatewayEvents: [GatewayItemDTO] = []
    public var showGatewayHistory = false
    public private(set) var gatewayUnavailable = false
    public var isLoadingFood = false
    public var foodError: String?
    public var isTransferring = false

    // Sync Hub v3 state
    public private(set) var hasSyncHubToken = false
    public private(set) var lastSyncHubETag: String?
    public private(set) var lastSyncHubLatencyMs: Int?
    public private(set) var lastSyncHubHealth: SyncHubHealth?
    public private(set) var lastSyncHubError: String?

    public var isSyncHubActive: Bool {
        preferences.syncHub.isConfigured(token: syncHubTokenStorage.load())
    }

    public var isSyncHubCircuitOpen: Bool {
        syncHubClient.isCircuitOpen || api.isSyncHubCircuitOpen
    }

    public func resetSyncHubCircuitBreakers() {
        syncHubClient.resetCircuitBreaker()
        api.resetSyncHubCircuitBreaker()
    }

    public func openSyncHubSettings() {
        showGatewayHistory = false
        openNotificationsOnSettingsAppear = false
        openSyncHubOnSettingsAppear = true
        showSettingsSheet = true
    }

    public var syncHubStatusLabel: String {
        guard isSyncHubActive else {
            if preferences.syncHub.transportMode == .directOnly && preferences.syncHub.isEnabled {
                return "Напрямую"
            }
            return preferences.syncHub.isEnabled ? "Настроить" : "Выкл"
        }
        if let ms = lastSyncHubLatencyMs {
            return "\(ms) мс"
        }
        return "Вкл"
    }

    public func syncHubTokenValue() -> String? {
        let raw = syncHubTokenStorage.load()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    public func reconfigureSyncHubProxy() {
        let token = syncHubTokenValue()
        hasSyncHubToken = (token != nil)
        resetSyncHubCircuitBreakers()
        api.configureSyncHubProxy(config: preferences.syncHub, token: token, useServerSession: true)
    }

    @discardableResult
    public func applySyncHubSetupLink(_ raw: String) -> Bool {
        guard let parsed = SyncHubConfig.parseSetupLink(raw) else { return false }
        var next = preferences.syncHub
        next.baseURLString = parsed.baseURL
        if let token = parsed.token, !token.isEmpty {
            syncHubTokenStorage.save(token)
            next.isEnabled = true
        }
        preferences.syncHub = next
        lastSyncHubETag = nil
        lastSyncHubError = nil
        reconfigureSyncHubProxy()
        return true
    }

    public func saveSyncHubToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            clearSyncHubToken()
            return
        }
        syncHubTokenStorage.save(trimmed)
        lastSyncHubETag = nil
        lastSyncHubError = nil
        reconfigureSyncHubProxy()
    }

    public func clearSyncHubToken() {
        syncHubTokenStorage.clear()
        lastSyncHubETag = nil
        lastSyncHubHealth = nil
        lastSyncHubLatencyMs = nil
        lastSyncHubError = nil
        reconfigureSyncHubProxy()
    }

    @discardableResult
    public func checkSyncHubHealth() async -> Result<(health: SyncHubHealth, latencyMs: Int), SyncHubError> {
        guard let baseURL = preferences.syncHub.normalizedBaseURL,
              let token = syncHubTokenValue() else {
            lastSyncHubError = SyncHubError.notConfigured.localizedDescription
            return .failure(.notConfigured)
        }
        resetSyncHubCircuitBreakers()
        let mode: SyncHubTransportMode = preferences.syncHub.transportMode == .directOnly ? .auto : preferences.syncHub.transportMode
        do {
            let res = try await syncHubClient.checkHealth(baseURL: baseURL, token: token, transportMode: mode)
            lastSyncHubHealth = res.health
            lastSyncHubLatencyMs = res.latencyMs
            lastSyncHubError = res.health.lastError
            return .success(res)
        } catch let err as SyncHubError {
            lastSyncHubError = err.localizedDescription
            return .failure(err)
        } catch {
            let wrapped = SyncHubError.transport(error.localizedDescription)
            lastSyncHubError = wrapped.localizedDescription
            return .failure(wrapped)
        }
    }

    public func syncNowViaSyncHub() async -> Result<Int, SyncHubError> {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return .success(0) }
#endif
        guard let baseURL = preferences.syncHub.normalizedBaseURL,
              let token = syncHubTokenValue() else {
            return .failure(.notConfigured)
        }
        resetSyncHubCircuitBreakers()
        let mode: SyncHubTransportMode = preferences.syncHub.transportMode == .directOnly ? .auto : preferences.syncHub.transportMode
        do {
            let res = try await syncHubClient.triggerRefresh(baseURL: baseURL, token: token, transportMode: mode)
            lastSyncHubETag = res.etag
            lastSyncHubLatencyMs = res.latencyMs
            lastSyncHubError = nil
            await hydrateFromSyncHubSnapshot(res.snapshot, allowSynthesizedProfile: true)
            lastRefresh = Date()
            return .success(res.latencyMs)
        } catch let err as SyncHubError {
            lastSyncHubError = err.localizedDescription
            return .failure(err)
        } catch {
            let wrapped = SyncHubError.transport(error.localizedDescription)
            lastSyncHubError = wrapped.localizedDescription
            return .failure(wrapped)
        }
    }

    // Attachment preview & toast
    public private(set) var isDownloadingAttachment = false
    public var copyToastText: String?

    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var systemSyncTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSpotlightReindex = false
    @ObservationIgnored private var weekCompletion = WeekCompletionHistory()
    @ObservationIgnored private var projectionID = UUID()
    @ObservationIgnored private var refreshID = UUID()
    @ObservationIgnored private var marksID = UUID()
    @ObservationIgnored private var foodID = UUID()
    @ObservationIgnored private var diaryID = UUID()
    @ObservationIgnored private var pendingDiaryRange: ClosedRange<CalendarDay>?
    @ObservationIgnored private var fetchedLessonRange: ClosedRange<CalendarDay>?
    @ObservationIgnored private var attachmentID = UUID()
    @ObservationIgnored private var gradePeriodChosenByUser = false
    @ObservationIgnored private var deferredRoute: URL?
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var horizonUpdate: Task<Void, Never>?
    private static let foregroundStaleInterval: TimeInterval = 45

    public var selectableDates: ClosedRange<CalendarDay> {
        let startYear = today.month >= 9 ? today.year : today.year - 1
        return min(today.addingDays(-56), CalendarDay(year: startYear, month: 9, day: 1))...max(today.addingDays(56), CalendarDay(year: startYear + 1, month: 8, day: 31))
    }

    public init() {
#if targetEnvironment(simulator)
        let preview = ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil
        let defaults = preview ? UserDefaults(suiteName: "DiaryPreview")! : .standard
        if preview { defaults.removePersistentDomain(forName: "DiaryPreview") }
        let prefs = DiaryPreferences(defaults: defaults)
        let hubSecretStorage: any SecretStringStorage = preview ? InMemorySecretStorage() : KeychainSecretStorage()
#else
        let prefs = DiaryPreferences()
#if canImport(Security)
        let hubSecretStorage: any SecretStringStorage = KeychainSecretStorage()
#else
        let hubSecretStorage: any SecretStringStorage = InMemorySecretStorage()
#endif
#endif
        self.preferences = prefs
        self.haptics = HapticsManager(prefs: prefs)
#if canImport(Security)
        let storage = KeychainTokenStorage()
#else
        let storage = InMemoryTokenStorage()
#endif
        let tm = SessionTokenManager(storage: storage)
        let sharedBreaker = SyncHubCircuitBreaker()
        let routedTransport = RoutedDiaryHTTPTransport(circuitBreaker: sharedBreaker)
        self.tokenManager = tm
        self.syncHubCircuitBreaker = sharedBreaker
        self.api = DiaryAPIClient(tokenManager: tm, transport: routedTransport)
        self.syncHubClient = SyncHubClient(circuitBreaker: sharedBreaker)
        self.syncHubTokenStorage = hubSecretStorage
        self.cache = LocalCacheStore()
        let horizon = prefs.diaryHorizonDays
        self.diaryRangeStart = CalendarDay.today.addingDays(-horizon)
        self.diaryRangeEnd = CalendarDay.today.addingDays(horizon)
        self.reconfigureSyncHubProxy()
        // Set the notification delegate at application creation, before SwiftUI mounts the first window.
        notifications.configure { [weak self] url in self?.handleDeepLink(url) }
        startNetworkPathMonitoring()
    }

    private func startNetworkPathMonitoring() {
#if canImport(Network)
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let interfaces = path.availableInterfaces
                .map { "\($0.name):\($0.type)" }
                .sorted()
                .joined(separator: ",")
            let signature = "\(path.status)|\(path.isExpensive)|\(path.isConstrained)|\(interfaces)"
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let prev = self.lastNetworkSignature, prev != signature {
                    self.resetSyncHubCircuitBreakers()
                }
                self.lastNetworkSignature = signature
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.andrewbpc.paperlessdiary.netpath", qos: .utility))
        self.pathMonitor = monitor
#endif
    }

    public func bootstrap() async {
#if targetEnvironment(simulator)
        if let screen = ProcessInfo.processInfo.environment["DIARY_PREVIEW"] {
            await loadPreview(screen)
            return
        }
#endif
        isLoadingSession = true
        let hasTok = await tokenManager.hasSession()
        let hubReady = isSyncHubActive
        isAuthenticated = hasTok || hubReady
        if isAuthenticated && preferences.biometricLockEnabled {
            biometricLock.lockIfEnabled(enabled: true)
            await biometricLock.authenticate()
        }
        isLoadingSession = false

        if isAuthenticated {
            syncPendingWidgetOverridesIfNeeded()
            await loadCachedStudentsFirst()
            consumePendingRouteIfNeeded()
            liveActivity.syncStatus()
            await refreshAll(forceNetwork: false)
            scheduleNextSchoolRefresh()
        }
    }

    @discardableResult
    public func signInWithEmail(email: String, password: String) async -> Bool {
        loginError = nil
        do {
            _ = try await api.loginWithEmail(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            _ = try await api.fetchStudents()
            haptics.trigger(.success)
            isAuthenticated = true
            await refreshAll(forceNetwork: true)
            return true
        } catch {
            await tokenManager.logout()
            haptics.trigger(.error)
            loginError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func completeWebLogin(jwtToken: String, cookies: [String: String]) async -> Bool {
        loginError = nil
        await tokenManager.saveCredentials(SessionCredentials(
            jwtToken: jwtToken,
            ssoKey: cookies["sso-key"],
            extraCookies: cookies
        ))
        do {
            _ = try await api.fetchStudents()
            haptics.trigger(.success)
            isAuthenticated = true
            await refreshAll(forceNetwork: true)
            return true
        } catch {
            await tokenManager.logout()
            haptics.trigger(.error)
            loginError = "Портал не подтвердил сессию. Попробуйте войти снова."
            return false
        }
    }

    @discardableResult
    public func completeManualTokenLogin(_ rawToken: String) async -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            loginError = "Вставьте непустой ключ доступа"
            return false
        }
        loginError = nil
        await tokenManager.updateToken(trimmed)
        do {
            _ = try await api.fetchStudents()
            haptics.trigger(.success)
            isAuthenticated = true
            await refreshAll(forceNetwork: true)
            return true
        } catch {
            await tokenManager.logout()
            haptics.trigger(.error)
            loginError = "Ключ доступа не принят порталом. Проверьте значение и повторите."
            return false
        }
    }

    public func fetchESIALoginURL() async throws -> URL {
        try await api.fetchESIALoginURL()
    }

    public func logout() async {
        let studentIds = Array(Set(students.map(\.educationId) + (selectedStudent.map { [$0.educationId] } ?? [])))
        haptics.trigger(.confirm)
        isLoadingSession = true
        isAuthenticated = false
        refreshID = UUID()
        scopeGuard.reset()
        resetStudentData()
        isRefreshingAll = false
        students = []
        selectedStudent = nil
        showSettingsSheet = false
        openNotificationsOnSettingsAppear = false
        openSyncHubOnSettingsAppear = false
        presentedTab = nil
        deferredRoute = nil
        activeTab = .diary
        diaryViewMode = .day
        preferences.selectedEducationId = 0
        biometricLock.lockIfEnabled(enabled: false)
        notifications.clearAll(educationIds: studentIds)
        SharedDiarySnapshotStore.clear()
        SpotlightIndexer.clearIndex()
#if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
#endif
        await tokenManager.logout()
        clearSyncHubToken()
        preferences.syncHub.isEnabled = false
        await liveActivity.endAll()
        await cache.clearAll()
        try? FileManager.default.removeItem(at: attachmentsDirectory)
        globalBannerError = nil
        loginError = needsSignIn ? "Войдите снова, чтобы обновить дневник." : nil
        needsSignIn = false
        isLoadingSession = false
    }

    private func resetStudentData() {
        weekCompletion = WeekCompletionHistory()
        lastRefresh = .distantPast
        presentedTab = nil
        showSettingsSheet = false
        openNotificationsOnSettingsAppear = false
        openSyncHubOnSettingsAppear = false
        projectionID = UUID()
        marksID = UUID()
        foodID = UUID()
        diaryID = UUID()
        pendingDiaryRange = nil
        fetchedLessonRange = nil
        isRestoringDiary = false
        lessonCoverage = LessonCoverage()
        attachmentID = UUID()
        systemSyncTask?.cancel()
        pendingSpotlightReindex = false
        horizonUpdate?.cancel()
        dismissCopyToastImmediately()
        isDownloadingAttachment = false
        latestSnapshot = nil
        calendar = nil
        let horizon = preferences.diaryHorizonDays
        diaryRangeStart = today.addingDays(-horizon)
        diaryRangeEnd = today.addingDays(horizon)
        selectedDiaryDate = today
        diaryViewMode = .day
        rawLessons = []
        rawTimetable = []
        schoolPeriods = []
        selectedGradeMode = nil
        gradePath = []
        gradePeriodChosenByUser = false
        marks = []
        subjectGrades = []
        currentPeriodSubjectGrades = []
        gradeChangeJournal = GradeChangeJournal()
        suggestedCutoffInference = nil
        studiedSubjects = []
        foodAccounts = []
        hasCurrentBalance = false
        salesUnavailable = false
        foodSales = []
        gatewayEvents = []
        showGatewayHistory = false
        gatewayUnavailable = false
        foodError = nil
        diaryError = nil
        marksError = nil
        isLoadingDiary = false
        isLoadingMarks = false
        isLoadingFood = false
    }

    // MARK: - Data Loading

    private func loadCachedStudentsFirst() async {
        isRestoringDiary = true
        defer { isRestoringDiary = false }
        guard let cached = await cache.loadStudents(), !cached.isEmpty, isAuthenticated, selectedStudent == nil else { return }
        students = cached
        let savedId = preferences.selectedEducationId
        let picked = cached.first(where: { $0.educationId == savedId }) ?? cached[0]
        await activateStudent(picked, fetchRemote: false)
    }

    public func refreshAll(forceNetwork: Bool = true) async {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
        guard isAuthenticated, !isRefreshingAll else { return }
        let request = UUID()
        refreshID = request
        isRefreshingAll = true
        globalBannerError = nil
        defer { if refreshID == request { isRefreshingAll = false } }

        // Fast path: Sync Hub v3 (<150ms cached snapshot / 304 Not Modified, or single-round-trip forced refresh).
        if forceNetwork {
            resetSyncHubCircuitBreakers()
        }
        if isSyncHubActive,
           let baseURL = preferences.syncHub.normalizedBaseURL,
           let token = syncHubTokenValue() {
            let mode = preferences.syncHub.transportMode
            let handled = await refreshViaSyncHub(baseURL: baseURL, token: token, force: forceNetwork, request: request)
            if handled {
                guard refreshID == request, !Task.isCancelled else { return }
                if diaryError == nil, !needsSignIn {
                    lastRefresh = Date()
                    if forceNetwork {
                        haptics.trigger(.refreshSnap)
                    }
                }
                return
            }
            if mode == .syncHubOnly {
                guard refreshID == request, !Task.isCancelled else { return }
                if globalBannerError == nil {
                    globalBannerError = lastSyncHubError ?? "Нет связи с сервером синхронизации."
                }
                return
            }
            guard isAuthenticated, refreshID == request, !Task.isCancelled else { return }
        }

        do {
            let fetchedStudents = try await api.fetchStudents()
            guard isAuthenticated, refreshID == request else { return }
            if !fetchedStudents.isEmpty {
                needsSignIn = false
                await cache.saveStudents(fetchedStudents)
                guard isAuthenticated, refreshID == request else { return }
                students = fetchedStudents
                let desiredId = selectedStudent?.educationId ?? preferences.selectedEducationId
                let target = fetchedStudents.first(where: { $0.educationId == desiredId }) ?? fetchedStudents[0]
                await activateStudent(target, fetchRemote: forceNetwork)
                guard refreshID == request, !Task.isCancelled else { return }
                if forceNetwork, diaryError == nil, !needsSignIn {
                    lastRefresh = Date()
                    haptics.trigger(.refreshSnap)
                }
            } else {
                globalBannerError = selectedStudent == nil
                    ? "Школа не вернула список учеников."
                    : "Список учеников не обновился. Показаны сохранённые данные."
            }
        } catch DiaryAPIError.unauthenticated {
            guard refreshID == request else { return }
            await handleUnauthenticated()
        } catch {
            guard refreshID == request, !Task.isCancelled else { return }
            if students.isEmpty {
                globalBannerError = "Не удалось загрузить профиль. Проверьте подключение."
            } else if let cur = selectedStudent, forceNetwork {
                globalBannerError = "Нет связи со школой. Показаны сохранённые данные."
                if case DiaryAPIError.transport = error { return }
                await activateStudent(cur, fetchRemote: true)
            }
        }
    }

    public func selectStudent(_ profile: StudentProfile) async {
        guard isAuthenticated, !isTransferring, selectedStudent?.educationId != profile.educationId else { return }
        refreshID = UUID()
        isRefreshingAll = false
        haptics.trigger(.navigation)
        preferences.selectedEducationId = profile.educationId
#if targetEnvironment(simulator)
        if let screen = ProcessInfo.processInfo.environment["DIARY_PREVIEW"] {
            resetStudentData()
            await loadPreview(screen, educationID: profile.educationId)
            return
        }
#endif
        await activateStudent(profile, fetchRemote: true)
        if selectedStudent?.educationId == profile.educationId, diaryError == nil, !needsSignIn, !Task.isCancelled {
            lastRefresh = Date()
        }
    }

    private func activateStudent(_ profile: StudentProfile, fetchRemote: Bool) async {
        let changed = selectedStudent?.educationId != profile.educationId
        let id = profile.educationId
        let ticket = changed ? scopeGuard.selectStudent(educationId: id) : scopeGuard.epoch
        if changed {
            syncPendingWidgetOverridesIfNeeded()
            resetStudentData()
            if selectedStudent != nil {
                notifications.resetDeliveryScope()
                SharedDiarySnapshotStore.clear()
                SpotlightIndexer.clearIndex()
                Task { await liveActivity.endAll() }
            }
        }
        selectedStudent = profile
        preferences.selectedEducationId = id
        if changed {
            isRestoringDiary = true
            defer {
                if scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket) { isRestoringDiary = false }
            }
            let saved = await cache.studentData(educationId: id)
            let savedJournal = await cache.loadGradeJournal(educationId: id)
            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket) else { return }
            lessonCoverage = saved.coverage
            rawLessons = saved.lessons
            rawTimetable = saved.schedule
            studiedSubjects = saved.subjects
            schoolPeriods = saved.periods
            foodAccounts = saved.accounts
            foodSales = saved.sales.filter { !$0.isRemoved }
            gatewayEvents = DiaryNotificationEngine.gatewayTimeline(saved.events)
            gradeChangeJournal = savedJournal
            if let period = Self.pickCurrentPeriod(from: periods, today: today) {
                let mode = GradesSelectionMode.period(period)
                selectedGradeMode = mode
                let stored = await cache.loadMarks(educationId: id, periodKey: "p_\(period.id)")
                guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket) else { return }
                if mode == selectedGradeMode, let stored {
                    marks = stored
                    let grouped = GradeCalculator.groupBySubject(stored, weightConfig: preferences.workWeights)
                    subjectGrades = grouped
                    currentPeriodSubjectGrades = grouped
                }
            }
            if !rawLessons.isEmpty || !rawTimetable.isEmpty || !lessonCoverage.isEmpty {
                await rebuildHomeworkAndSchedule()
            }
            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket) else { return }
            if let route = deferredRoute {
                deferredRoute = nil
                handleDeepLink(route)
            }
        }

        guard fetchRemote else { return }

        if isSyncHubActive,
           let baseURL = preferences.syncHub.normalizedBaseURL,
           let token = syncHubTokenValue() {
            let mode = preferences.syncHub.transportMode
            do {
                let result = try await syncHubClient.fetchSnapshot(
                    baseURL: baseURL,
                    token: token,
                    etag: lastSyncHubETag,
                    transportMode: mode
                )
                guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }
                switch result {
                case .notModified(let etag):
                    if let etag { lastSyncHubETag = etag }
                    lastSyncHubError = nil
                    return
                case .snapshot(let snap, let etag, let latencyMs):
                    if snap.educationId == 0 || snap.educationId == id {
                        lastSyncHubETag = etag
                        lastSyncHubLatencyMs = latencyMs
                        lastSyncHubError = nil
                        await applySyncHubSnapshot(snap, for: profile, ticket: ticket)
                        return
                    }
                }
            } catch SyncHubError.unauthorized {
                lastSyncHubError = SyncHubError.unauthorized.localizedDescription
                if mode == .syncHubOnly { return }
            } catch {
                lastSyncHubError = error.localizedDescription
                if mode == .syncHubOnly { return }
            }
        }

        await loadDashboardBatch(for: profile, ticket: ticket)
    }

    private func refreshViaSyncHub(baseURL: URL, token: String, force: Bool, request: UUID) async -> Bool {
        let mode = preferences.syncHub.transportMode
        do {
            let snapshot: SyncHubSnapshot?
            let etag: String?
            let latencyMs: Int?
            if force {
                let res = try await syncHubClient.triggerRefresh(baseURL: baseURL, token: token, transportMode: mode)
                snapshot = res.snapshot
                etag = res.etag
                latencyMs = res.latencyMs
            } else {
                let res = try await syncHubClient.fetchSnapshot(
                    baseURL: baseURL,
                    token: token,
                    etag: lastSyncHubETag,
                    transportMode: mode
                )
                switch res {
                case .notModified(let newTag):
                    if let newTag { lastSyncHubETag = newTag }
                    lastSyncHubError = nil
                    if selectedStudent != nil {
                        return true
                    }
                    let forced = try await syncHubClient.fetchSnapshot(
                        baseURL: baseURL,
                        token: token,
                        etag: nil,
                        transportMode: mode
                    )
                    if case .snapshot(let snap, let tag, let ms) = forced {
                        snapshot = snap
                        etag = tag
                        latencyMs = ms
                    } else {
                        return false
                    }
                case .snapshot(let snap, let tag, let ms):
                    snapshot = snap
                    etag = tag
                    latencyMs = ms
                }
            }

            guard isAuthenticated, refreshID == request, !Task.isCancelled, let snapshot else { return false }
            lastSyncHubETag = etag
            lastSyncHubLatencyMs = latencyMs
            lastSyncHubError = nil
            needsSignIn = false

            // Multi-student safety: if the user switched to a different student than the hub serves, fall back to direct/proxied path.
            if let current = selectedStudent, snapshot.educationId > 0, current.educationId != snapshot.educationId {
                return false
            }

            await hydrateFromSyncHubSnapshot(snapshot, allowSynthesizedProfile: true)
            return true
        } catch SyncHubError.unauthorized {
            lastSyncHubError = SyncHubError.unauthorized.localizedDescription
            globalBannerError = "Токен сервера синхронизации не принят. Проверьте настройки сервера."
            return false
        } catch {
            lastSyncHubError = error.localizedDescription
            return false
        }
    }

    private func backfillRegIdIfNeeded(from snap: SyncHubSnapshot) async {
        let incomingRegId = snap.regId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !incomingRegId.isEmpty else { return }
        var updatedStudents = students
        var changed = false

        if let cur = selectedStudent,
           (snap.educationId == 0 || cur.educationId == snap.educationId),
           cur.regId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let patched = StudentProfile(
                educationId: cur.educationId,
                groupId: cur.groupId > 0 ? cur.groupId : snap.groupId,
                groupName: cur.groupName,
                institutionName: cur.institutionName,
                firstName: cur.firstName,
                surname: cur.surname,
                middleName: cur.middleName,
                regId: incomingRegId
            )
            selectedStudent = patched
            if let idx = updatedStudents.firstIndex(where: { $0.educationId == patched.educationId }) {
                updatedStudents[idx] = patched
            }
            changed = true
        } else if snap.educationId > 0,
                  let idx = updatedStudents.firstIndex(where: { $0.educationId == snap.educationId }),
                  updatedStudents[idx].regId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let cur = updatedStudents[idx]
            updatedStudents[idx] = StudentProfile(
                educationId: cur.educationId,
                groupId: cur.groupId > 0 ? cur.groupId : snap.groupId,
                groupName: cur.groupName,
                institutionName: cur.institutionName,
                firstName: cur.firstName,
                surname: cur.surname,
                middleName: cur.middleName,
                regId: incomingRegId
            )
            changed = true
        }

        if changed {
            students = updatedStudents
            await cache.saveStudents(updatedStudents)
        }
    }

    private func hydrateFromSyncHubSnapshot(_ snap: SyncHubSnapshot, allowSynthesizedProfile: Bool) async {
        // Resolve student profile: prefer existing/cached or proxied `fetchStudents()`, with graceful fallback from snapshot IDs.
        if selectedStudent == nil || students.isEmpty {
            if let fetched = try? await api.fetchStudents(), !fetched.isEmpty {
                await cache.saveStudents(fetched)
                students = fetched
            }
        }
        await backfillRegIdIfNeeded(from: snap)
        let targetProfile: StudentProfile?
        if let existing = selectedStudent, (snap.educationId == 0 || existing.educationId == snap.educationId) {
            targetProfile = existing
        } else if let match = students.first(where: { $0.educationId == snap.educationId && snap.educationId > 0 }) {
            targetProfile = match
        } else if let first = students.first {
            targetProfile = first
        } else if allowSynthesizedProfile && snap.educationId > 0 {
            let synthetic = StudentProfile(
                educationId: snap.educationId,
                groupId: snap.groupId,
                groupName: "",
                institutionName: "Школа",
                firstName: "Ученик",
                surname: "",
                regId: snap.regId
            )
            students = [synthetic]
            await cache.saveStudents([synthetic])
            targetProfile = synthetic
        } else {
            targetProfile = nil
        }

        guard let profile = targetProfile else { return }
        if selectedStudent?.educationId != profile.educationId {
            await activateStudent(profile, fetchRemote: false)
        }
        await backfillRegIdIfNeeded(from: snap)
        let resolvedProfile = selectedStudent ?? profile
        let ticket = scopeGuard.epoch
        await applySyncHubSnapshot(snap, for: resolvedProfile, ticket: ticket)
    }

    private func applySyncHubSnapshot(_ snap: SyncHubSnapshot, for profile: StudentProfile, ticket: UInt64) async {
        let id = profile.educationId
        guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }
        await backfillRegIdIfNeeded(from: snap)
        guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }

        diaryError = nil
        marksError = nil
        foodError = nil

        // 1. Periods & Studied Subjects
        if !snap.periods.isEmpty {
            schoolPeriods = snap.periods
            await cache.savePeriods(snap.periods, educationId: id)
        }
        if !snap.studiedSubjects.isEmpty {
            studiedSubjects = snap.studiedSubjects.sorted { $0.name < $1.name }
            await cache.saveSubjects(studiedSubjects, educationId: id)
        }
        guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }

        // 2. Timetable & Lessons
        if !snap.timetable.isEmpty {
            rawTimetable = snap.timetable
            await cache.saveTimetable(rawTimetable, educationId: id)
        }
        if !snap.lessons.isEmpty || (snap.lessonsFromDay != nil && snap.lessonsToDay != nil) {
            let rangeStart = snap.lessonsFromDay ?? today.addingDays(-14)
            let rangeEnd = snap.lessonsToDay ?? today.addingDays(21)
            if rangeStart <= rangeEnd {
                let query = rangeStart...rangeEnd
                let oldLessons = rawLessons
                let incoming = snap.lessons
                let merged = await Task.detached(priority: .userInitiated) {
                    DiaryCalendar.replacing(query, in: oldLessons, with: incoming)
                }.value
                guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }
                rawLessons = merged
                fetchedLessonRange = query
                lessonCoverage.record(query)
                await cache.saveLessons(rawLessons, educationId: id, coverage: lessonCoverage)
            }
        }
        await rebuildHomeworkAndSchedule()
        guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }

        // 3. Marks, Final Grades & 24/7 Grade Change Journal
        let weightConfig = preferences.workWeights
        if !snap.finalGrades.isEmpty {
            await cache.saveMarks(snap.finalGrades, educationId: id, periodKey: "final")
        }
        if let activePeriod = snap.marksPeriod ?? Self.pickCurrentPeriod(from: periods, today: today) {
            let activeGrouped = await Task.detached(priority: .userInitiated) {
                GradeCalculator.groupBySubject(snap.marks, excludePeriodSummaries: true, weightConfig: weightConfig)
            }.value
            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }
            currentPeriodSubjectGrades = activeGrouped
            await cache.saveMarks(snap.marks, educationId: id, periodKey: "p_\(activePeriod.id)")

            let wantsFinal = gradePeriodChosenByUser && selectedGradeMode == .finalGrades
            if wantsFinal && !snap.finalGrades.isEmpty {
                let finalGrouped = await Task.detached(priority: .userInitiated) {
                    GradeCalculator.groupBySubject(snap.finalGrades, excludePeriodSummaries: false, weightConfig: weightConfig)
                }.value
                if scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled {
                    selectedGradeMode = .finalGrades
                    marks = snap.finalGrades
                    subjectGrades = finalGrouped
                }
            } else if !gradePeriodChosenByUser || selectedGradeMode?.id == GradesSelectionMode.period(activePeriod).id || selectedGradeMode == nil {
                selectedGradeMode = .period(activePeriod)
                marks = snap.marks
                subjectGrades = activeGrouped
            }
        }

        if !snap.gradeChanges.isEmpty {
            gradeChangeJournal.mergeRemote(snap.gradeChanges)
            let updatedJournal = gradeChangeJournal
            await cache.saveGradeJournal(updatedJournal, educationId: id)
        }

        // 4. Food & Turnstile Gateway
        if !snap.foodAccounts.isEmpty {
            foodAccounts = snap.foodAccounts
            hasCurrentBalance = snap.foodAccounts.allSatisfy { $0.numericBalance != nil }
            await cache.saveFoodAccounts(snap.foodAccounts, educationId: id)
        }
        if !snap.foodSales.isEmpty {
            salesUnavailable = false
            foodSales = snap.foodSales.filter { !$0.isRemoved }
            await cache.saveFoodSales(snap.foodSales, educationId: id)
        }
        gatewayUnavailable = false
        gatewayEvents = DiaryNotificationEngine.gatewayTimeline(snap.gatewayEvents)
        await cache.saveGateway(snap.gatewayEvents, educationId: id)

        publishSystemSnapshot(reindexSpotlight: true)
        if !preferences.hasUserCustomizedCutoff && !preferences.hasPromptedCutoffInference {
            Task { await self.checkCutoffInferenceIfNeeded() }
        }
    }

    /// Parallel stale-while-revalidate dashboard loader backed by `DiaryAPIClient.fetchDashboardData(...)`.
    private func loadDashboardBatch(for profile: StudentProfile, ticket: UInt64) async {
        let id = profile.educationId
        guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket) else { return }

        let diaryRequest = UUID()
        let marksRequest = UUID()
        let foodRequest = UUID()
        diaryID = diaryRequest
        marksID = marksRequest
        foodID = foodRequest

        isLoadingDiary = true
        isLoadingMarks = true
        isLoadingFood = true
        diaryError = nil
        marksError = nil
        foodError = nil

        let visible = diaryRangeStart...diaryRangeEnd
        pendingDiaryRange = visible
        let query = DiaryCalendar.lessonQuery(for: visible, periods: schoolPeriods)
        let weekStart = today.weekStart
        let weekEnd = weekStart.addingDays(13)
        let wantsFinalGrades = gradePeriodChosenByUser && selectedGradeMode == .finalGrades
        let targetMarksPeriod: PeriodItemDTO? = {
            if case .work(let periodID, _) = gradePath.first,
               let requested = periods.first(where: { $0.id == periodID }) {
                return requested
            }
            if case .subjectInPeriod(let periodID, _) = gradePath.first,
               let requested = periods.first(where: { $0.id == periodID }) {
                return requested
            }
            if !wantsFinalGrades, gradePeriodChosenByUser,
               case .period(let previous) = selectedGradeMode,
               let matching = periods.first(where: { $0.id == previous.id }) {
                return matching
            }
            return Self.pickCurrentPeriod(from: periods, today: today)
        }()

        let salesTo = today
        let salesFrom = today.addingDays(-59)
        let api = self.api
        let currentToday = today

        defer {
            if diaryID == diaryRequest {
                isLoadingDiary = false
                pendingDiaryRange = nil
            }
            if marksID == marksRequest {
                isLoadingMarks = false
            }
            if foodID == foodRequest {
                isLoadingFood = false
            }
        }

        do {
            async let batchTask = api.fetchDashboardData(
                educationId: id,
                groupId: profile.groupId,
                regId: profile.regId,
                weekFrom: weekStart,
                weekTo: weekEnd,
                lessonsFrom: query.lowerBound,
                lessonsTo: query.upperBound,
                knownPeriods: [],
                targetMarksPeriod: targetMarksPeriod,
                includeGateway: true,
                includeFoodAccounts: true,
                today: currentToday
            )
            async let subjectsTask: [StudiedSubject]? = try? await api.fetchStudiedSubjects(
                educationId: id,
                groupId: profile.groupId
            )
            async let salesTask: [FoodSaleDTO]? = {
                guard !profile.regId.isEmpty else { return nil }
                return try? await api.fetchFoodSales(regId: profile.regId, fromDay: salesFrom, toDay: salesTo)
            }()
            async let finalMarksTask: [MarkItemDTO]? = {
                guard wantsFinalGrades else { return nil }
                return try? await api.fetchFinalGrades(educationId: id, today: currentToday)
            }()

            let batch = try await batchTask
            let (fetchedSubjects, fetchedSales, fetchedFinalMarks) = await (subjectsTask, salesTask, finalMarksTask)

            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }

            // 1. Periods & Studied Subjects
            schoolPeriods = batch.periods
            await cache.savePeriods(batch.periods, educationId: id)
            if let fetchedSubjects {
                studiedSubjects = fetchedSubjects.sorted { $0.name < $1.name }
                await cache.saveSubjects(studiedSubjects, educationId: id)
            }
            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }

            // 2. Timetable & Lessons (Diary)
            if diaryID == diaryRequest {
                rawTimetable = batch.timetable
                await cache.saveTimetable(rawTimetable, educationId: id)

                let oldLessons = rawLessons
                let mergedLessons = await Task.detached(priority: .userInitiated) {
                    DiaryCalendar.replacing(query, in: oldLessons, with: batch.lessons)
                }.value
                guard diaryID == diaryRequest, scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }
                rawLessons = mergedLessons
                fetchedLessonRange = query
                lessonCoverage.record(visible)
                await cache.saveLessons(rawLessons, educationId: id, coverage: lessonCoverage)
                await rebuildHomeworkAndSchedule()
            }

            // 3. Marks & Grade Change Evaluation
            if marksID == marksRequest {
                let chosen: GradesSelectionMode
                if case .work(let periodID, _) = gradePath.first,
                   let requested = periods.first(where: { $0.id == periodID }) {
                    chosen = .period(requested)
                } else if case .subjectInPeriod(let periodID, _) = gradePath.first,
                          let requested = periods.first(where: { $0.id == periodID }) {
                    chosen = .period(requested)
                } else if wantsFinalGrades {
                    chosen = .finalGrades
                } else if gradePeriodChosenByUser,
                          case .period(let previous) = selectedGradeMode,
                          let current = periods.first(where: { $0.id == previous.id }) {
                    chosen = .period(current)
                } else if let resolved = batch.marksPeriod {
                    chosen = .period(resolved)
                } else if let active = Self.pickCurrentPeriod(from: periods, today: today) {
                    chosen = .period(active)
                } else {
                    chosen = .finalGrades
                }

                switch chosen {
                case .finalGrades:
                    if let fetchedFinalMarks {
                        let weightConfig = preferences.workWeights
                        let grouped = await Task.detached(priority: .userInitiated) {
                            GradeCalculator.groupBySubject(fetchedFinalMarks, excludePeriodSummaries: false, weightConfig: weightConfig)
                        }.value
                        if marksID == marksRequest, scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled {
                            selectedGradeMode = .finalGrades
                            marks = fetchedFinalMarks
                            subjectGrades = grouped
                            await cache.saveMarks(fetchedFinalMarks, educationId: id, periodKey: "final")
                        }
                    } else {
                        await fetchMarksForMode(.finalGrades, profile: profile, ticket: ticket)
                    }
                    if let currentMarks = batch.marks, let currentPeriod = batch.marksPeriod {
                        let weightConfig = preferences.workWeights
                        let activeGrouped = await Task.detached(priority: .userInitiated) {
                            GradeCalculator.groupBySubject(currentMarks, excludePeriodSummaries: true, weightConfig: weightConfig)
                        }.value
                        if scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled {
                            currentPeriodSubjectGrades = activeGrouped
                            publishSystemSnapshot(reindexSpotlight: true)
                        }
                        await checkCurrentMarks(currentMarks, period: currentPeriod, profile: profile, ticket: ticket)
                    }
                case .period(let chosenPeriod):
                    if batch.marksPeriod?.id == chosenPeriod.id, let fetchedMarks = batch.marks {
                        let weightConfig = preferences.workWeights
                        let grouped = await Task.detached(priority: .userInitiated) {
                            GradeCalculator.groupBySubject(fetchedMarks, excludePeriodSummaries: true, weightConfig: weightConfig)
                        }.value
                        if marksID == marksRequest, scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled {
                            selectedGradeMode = .period(chosenPeriod)
                            marks = fetchedMarks
                            subjectGrades = grouped
                            if Self.pickCurrentPeriod(from: periods, today: today)?.id == chosenPeriod.id {
                                currentPeriodSubjectGrades = grouped
                                publishSystemSnapshot(reindexSpotlight: true)
                            }
                            await cache.saveMarks(fetchedMarks, educationId: id, periodKey: "p_\(chosenPeriod.id)")
                            await checkCurrentMarks(fetchedMarks, period: chosenPeriod, profile: profile, ticket: ticket)
                        }
                    } else {
                        await fetchMarksForMode(.period(chosenPeriod), profile: profile, ticket: ticket)
                    }

                    if let active = Self.pickCurrentPeriod(from: periods, today: today),
                       chosenPeriod.id != active.id {
                        if let freshCurrent = try? await api.fetchPeriodMarks(
                            educationId: id,
                            fromDateRu: active.dateFrom,
                            toDateRu: active.dateTo
                        ) {
                            let weightConfig = preferences.workWeights
                            let activeGrouped = await Task.detached(priority: .userInitiated) {
                                GradeCalculator.groupBySubject(freshCurrent, excludePeriodSummaries: true, weightConfig: weightConfig)
                            }.value
                            if scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled {
                                currentPeriodSubjectGrades = activeGrouped
                                publishSystemSnapshot(reindexSpotlight: true)
                            }
                            if preferences.notifyNewGrades {
                                await checkCurrentMarks(freshCurrent, period: active, profile: profile, ticket: ticket)
                            }
                        }
                    }
                }
            }

            // 4. Food & Turnstile Gateway
            if foodID == foodRequest, scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled {
                let accResult: Result<[FoodAccountDTO], Error>? = batch.foodAccounts.map { .success($0) }
                if let accs = batch.foodAccounts {
                    foodAccounts = accs
                    foodError = nil
                    hasCurrentBalance = !accs.isEmpty && accs.allSatisfy { $0.numericBalance != nil }
                    await cache.saveFoodAccounts(accs, educationId: id)
                } else if !profile.regId.isEmpty {
                    hasCurrentBalance = false
                    if foodAccounts.isEmpty {
                        foodError = "Не удалось обновить данные питания."
                    }
                }
                salesUnavailable = fetchedSales == nil && !profile.regId.isEmpty
                if let fetchedSales {
                    foodSales = fetchedSales.filter { !$0.isRemoved }
                    await cache.saveFoodSales(fetchedSales, educationId: id)
                }
                gatewayUnavailable = batch.gatewayEvents == nil
                if let gw = batch.gatewayEvents {
                    gatewayEvents = DiaryNotificationEngine.gatewayTimeline(gw)
                    await cache.saveGateway(gw, educationId: id)
                }
                await evaluateFoodAndGatewayNotifications(
                    gateway: batch.gatewayEvents,
                    accountsResult: accResult,
                    profile: profile,
                    requestID: foodRequest
                )
            }

            // 5. Re-check lesson boundaries if the freshly fetched vacation calendar expanded the range
            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled,
                  diaryError == nil, let fetched = fetchedLessonRange else { return }
            let needed = DiaryCalendar.lessonQuery(for: visible, periods: schoolPeriods)
            if needed.lowerBound < fetched.lowerBound || needed.upperBound > fetched.upperBound {
                await loadLessons(in: visible, epoch: ticket)
            }
            if !preferences.hasUserCustomizedCutoff && !preferences.hasPromptedCutoffInference {
                Task { await self.checkCutoffInferenceIfNeeded() }
            }
        } catch DiaryAPIError.unauthenticated {
            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket) else { return }
            await handleUnauthenticated()
        } catch {
            guard scopeGuard.isCurrent(educationId: id, ticketEpoch: ticket), !Task.isCancelled else { return }
            if case DiaryAPIError.transport = error {
                diaryError = "Не удалось обновить задания. Проверьте подключение."
                return
            }
            // Fall back to independent per-endpoint loading if a single batch endpoint glitched.
            if diaryID == diaryRequest { isLoadingDiary = false; pendingDiaryRange = nil }
            if marksID == marksRequest { isLoadingMarks = false }
            if foodID == foodRequest { isLoadingFood = false }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.loadDiaryAndSchedule(for: profile, ticket: ticket) }
                group.addTask { await self.loadPeriodsAndMarks(for: profile, ticket: ticket) }
                group.addTask { await self.loadSubjects(for: profile, ticket: ticket) }
                group.addTask { await self.loadFoodAndGateway(for: profile, ticket: ticket) }
            }
        }
    }

    public func rebuildHomeworkAndSchedule() async {
        guard let id = selectedStudent?.educationId else { return }
        let request = UUID()
        projectionID = request
        let lessons = rawLessons, schedule = rawTimetable, periods = schoolPeriods
        let range = diaryRangeStart...diaryRangeEnd
        let transfer = preferences.isTransferHwEnabled
        let coverage = lessonCoverage
        let result = await Task.detached(priority: .userInitiated) {
            DiaryCalendar(lessons: lessons, timetable: schedule, periods: periods,
                          range: range, educationId: id, transfer: transfer, coverage: coverage)
        }.value
        guard projectionID == request, selectedStudent?.educationId == id else { return }
        let completed = preferences.completedKeys(for: id)
        let upgraded = result.migratingCompletions(completed)
        if completed != upgraded { preferences.plannerCompletedMap[id] = upgraded }
        calendar = result
        publishSystemSnapshot(reindexSpotlight: true)
    }

    public func plan(on date: CalendarDay) -> PlannerDaySummary? {
        guard let id = selectedStudent?.educationId else { return nil }
        return calendar?.summary(on: date, completed: preferences.completedKeys(for: id))
    }

    public func slots(on date: CalendarDay) -> [ScheduleSlot] {
        calendar?.schedule.slots(on: date) ?? []
    }

    public func syncPendingWidgetOverridesIfNeeded() {
        let overrides = SharedDiarySnapshotStore.consumePendingWidgetOverrides()
        guard !overrides.isEmpty else { return }
        for (eduId, map) in overrides {
            let targetEdu = eduId > 0 ? eduId : (selectedStudent?.educationId ?? preferences.selectedEducationId)
            guard targetEdu > 0 else { continue }
            if targetEdu == selectedStudent?.educationId { weekCompletion.invalidate(taskIDs: Set(map.keys)) }
            let completedKeys = map.filter { $0.value }.map(\.key)
            let uncompletedKeys = map.filter { !$0.value }.map(\.key)
            if !completedKeys.isEmpty {
                preferences.setTasksCompleted(completedKeys, completed: true, educationId: targetEdu)
            }
            if !uncompletedKeys.isEmpty {
                preferences.setTasksCompleted(uncompletedKeys, completed: false, educationId: targetEdu)
            }
        }
        publishSystemSnapshot(reindexSpotlight: false)
    }

    public func togglePlannerTask(key: String, educationId: Int) {
        guard selectedStudent?.educationId == educationId else { return }
        let wasCompleted = preferences.completedKeys(for: educationId).contains(key)
        weekCompletion.invalidate(taskIDs: [key])
        preferences.toggleTaskCompleted(key, educationId: educationId)
        haptics.trigger(wasCompleted ? .toggleOff : .taskComplete)
        publishSystemSnapshot()
    }

    public func toggleWeekDay(_ shown: PlannerDaySummary) {
        guard let id = selectedStudent?.educationId, let current = plan(on: shown.date),
              current == shown else { return }
        let before = preferences.completedKeys(for: id)
        let after = weekCompletion.apply(current, to: before)
        guard before != after else { return }
        preferences.plannerCompletedMap[id] = after
        haptics.trigger(after.count > before.count ? .taskComplete : .toggleOff)
        publishSystemSnapshot()
    }

    public func setAllTasksCompleted(for summary: PlannerDaySummary, completed: Bool, educationId: Int) {
        guard selectedStudent?.educationId == educationId else { return }
        let keys = calendar?.plan[summary.date]?.tasks.map(\.id) ?? []
        guard !keys.isEmpty else { return }
        weekCompletion.invalidate(taskIDs: Set(keys))
        preferences.setTasksCompleted(keys, completed: completed, educationId: educationId)
        haptics.trigger(completed ? .taskComplete : .toggleOff)
        publishSystemSnapshot()
    }

    public func isDiaryCardCompleted(_ card: HomeworkDayCard, on date: CalendarDay) -> Bool {
        let keys = plannerKeys(for: card, on: date)
        guard !keys.isEmpty, let eduId = selectedStudent?.educationId else { return false }
        let completed = preferences.completedKeys(for: eduId)
        return keys.allSatisfy { completed.contains($0) }
    }

    public func toggleDiaryCardCompleted(_ card: HomeworkDayCard, on date: CalendarDay) {
        guard let eduId = selectedStudent?.educationId else { return }
        let keys = plannerKeys(for: card, on: date)
        guard !keys.isEmpty else { return }
        let alreadyDone = isDiaryCardCompleted(card, on: date)
        weekCompletion.invalidate(taskIDs: Set(keys))
        preferences.setTasksCompleted(keys, completed: !alreadyDone, educationId: eduId)
        haptics.trigger(alreadyDone ? .toggleOff : .taskComplete)
        showToast(alreadyDone ? "Отметка снята" : "Отмечено выполненным")
        publishSystemSnapshot()
    }

    private func plannerKeys(for card: HomeworkDayCard, on date: CalendarDay) -> [String] {
        guard !card.isPlaceholder else { return [] }
        return calendar?.plan[date]?.tasks(for: card).map(\.id) ?? []
    }

    public func toggleLiveLessonActivity() async {
        haptics.trigger(.confirm)
        publishSystemSnapshot()
        await liveActivity.toggle(snapshot: latestSnapshot)
        if let msg = liveActivity.lastStatusMessage {
            showToast(msg)
        }
    }

    public func publishSystemSnapshot(reindexSpotlight: Bool = false) {
        guard let student = selectedStudent, let calendar else { return }
        let widgetGrades: [SubjectGradesSummary]
        if !currentPeriodSubjectGrades.isEmpty {
            widgetGrades = currentPeriodSubjectGrades
        } else if selectedGradeMode == .finalGrades {
            widgetGrades = []
        } else {
            widgetGrades = subjectGrades
        }
        let snapshot = calendar.snapshot(for: today, student: student,
            completed: preferences.completedKeys(for: student.educationId), grades: widgetGrades,
            useWeights: preferences.isUsedWeight, thresholds: preferences.gradeThresholds,
            reminderMinutes: preferences.notifyHomeworkReminder ? preferences.homeworkReminderMinutes : nil)
        latestSnapshot = snapshot
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
        SharedDiarySnapshotStore.save(snapshot)

        if reindexSpotlight {
            pendingSpotlightReindex = true
        }
        systemSyncTask?.cancel()
        systemSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
#if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
#endif
            if self.pendingSpotlightReindex {
                self.pendingSpotlightReindex = false
                let spotlightGrades = self.currentPeriodSubjectGrades.isEmpty
                    ? (self.selectedGradeMode == .finalGrades ? [] : self.subjectGrades)
                    : self.currentPeriodSubjectGrades
                SpotlightIndexer.index(sections: self.diarySections, grades: spotlightGrades, useWeights: self.preferences.isUsedWeight)
            }
            if let latest = self.latestSnapshot {
                await self.liveActivity.syncActiveIfRunning(snapshot: latest)
            }
            await self.syncEveningHomeworkReminder()
        }
    }

    public func syncEveningHomeworkReminder() async {
        let prep = preparationDay
        await notifications.syncHomeworkReminder(
            summary: plan(on: prep),
            preparationDay: prep,
            today: today,
            enabled: isAuthenticated && preferences.notifyHomeworkReminder,
            reminderMinutes: preferences.homeworkReminderMinutes
        )
    }

    /// Lightweight BGAppRefreshTask entry point: checks new grades, turnstile events, and low balance.
    public func performBackgroundRefresh() async {
        // A system wake may launch the app without presenting a window.
        if isLoadingSession {
            guard await tokenManager.hasSession() else { return }
            isAuthenticated = true
            if selectedStudent == nil { await loadCachedStudentsFirst() }
        }
        scheduleNextSchoolRefresh()
        guard isAuthenticated, hasBackgroundAlertsEnabled, !isRefreshingAll, !isTransferring else { return }
        syncPendingWidgetOverridesIfNeeded()
        if CalendarDay.today != today {
            await updateSchoolDay()
            await syncEveningHomeworkReminder()
            return
        }
        guard let profile = selectedStudent else { await refreshAll(); return }
        let ticket = scopeGuard.epoch
        await withTaskGroup(of: Void.self) { group in
            if preferences.notifyNewGrades {
                group.addTask { await self.loadPeriodsAndMarks(for: profile, ticket: ticket, currentOnly: true) }
            }
            if preferences.notifyHomeworkReminder && !isLoadingDiary && !isRefreshingAll {
                group.addTask { await self.refreshUpcomingLessons(for: profile, ticket: ticket) }
            }
            if (preferences.notifyGateway || preferences.notifyLowBalance) && !isLoadingFood {
                group.addTask { await self.loadFoodAndGateway(for: profile, ticket: ticket, alertsOnly: true) }
            }
        }
        await syncEveningHomeworkReminder()
    }

    private func refreshUpcomingLessons(for profile: StudentProfile, ticket: UInt64) async {
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket), !isLoadingDiary else { return }
        // A background wake must not re-download every week the user has browsed.
        let start = max(today.addingDays(-7), diaryRangeStart)
        let end = min(today.addingDays(14), diaryRangeEnd)
        guard start <= end else { return }
        await loadLessons(in: start...end, preserveRange: true, epoch: ticket)
    }

    // MARK: - Deep Links & Quick Actions

    public func consumePendingRouteIfNeeded() {
        if let pending = SharedDiarySnapshotStore.consumePendingRoute() {
            handleDeepLink(pending)
        }
    }

    public func handleDeepLink(_ url: URL) {
        guard let route = DiaryDeepLink.parse(url) else { return }
        guard selectedStudent != nil else { deferredRoute = url; return }
        switch route {
        case .diary(let date):
            openTab(.diary, date: date)
            diaryViewMode = .day
            if let date {
                Task { await ensureWeek(date) }
            }
            refreshFromDeepLinkIfNeeded()
        case .planner:
            openHomeworkFocus(on: preparationDay)
            refreshFromDeepLinkIfNeeded()
        case .grades:
            openTab(.grades)
            if let period = Self.pickCurrentPeriod(from: periods, today: today),
               selectedGradeMode?.id != GradesSelectionMode.period(period).id {
                Task { await selectGradeMode(.period(period)) }
            }
            refreshFromDeepLinkIfNeeded(force: true)
        case .grade(let periodID, let markID):
            openTab(.grades)
            gradePath = [.work(periodID: periodID, markID: markID)]
            refreshFromDeepLinkIfNeeded(force: true)
        case .gradeSubject(let subjectName):
            openTab(.grades)
            let requestedPeriodID: Int? = {
                guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "period" })?.value else { return nil }
                let digits = raw.hasPrefix("p_") ? String(raw.dropFirst(2)) : raw
                guard let parsed = Int(digits), parsed > 0 else { return nil }
                return parsed
            }()
            if let periodID = requestedPeriodID {
                if let period = periods.first(where: { $0.id == periodID }),
                   selectedGradeMode?.id != GradesSelectionMode.period(period).id {
                    Task { await selectGradeMode(.period(period)) }
                }
                gradePath = [.subjectInPeriod(periodID: periodID, subjectName: subjectName)]
            } else {
                if let period = Self.pickCurrentPeriod(from: periods, today: today) {
                    if selectedGradeMode?.id != GradesSelectionMode.period(period).id {
                        Task { await selectGradeMode(.period(period)) }
                    }
                    gradePath = [.subjectInPeriod(periodID: period.id, subjectName: subjectName)]
                } else {
                    gradePath = [.subject(subjectName)]
                }
            }
            refreshFromDeepLinkIfNeeded(force: true)
        case .schedule:
            openTab(.schedule, date: today)
        case .scheduleDay(let date):
            let chosen = selectableDates.contains(date) ? date : today
            openTab(.schedule, date: chosen)
            Task { await ensureWeek(chosen) }
        case .gateway:
            showSettingsSheet = false
            presentedTab = nil
            showGatewayHistory = true
            refreshFromDeepLinkIfNeeded()
        case .food:
            openTab(.food)
            refreshFromDeepLinkIfNeeded()
        case .more:
            showSettingsSheet = true
        case .notifications:
            showGatewayHistory = false
            openNotificationsOnSettingsAppear = true
            showSettingsSheet = true
        case .toggleLiveActivity:
            openTab(.schedule, date: today)
            Task { await toggleLiveLessonActivity() }
        }
    }

    private func refreshFromDeepLinkIfNeeded(force: Bool = false) {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
        guard isAuthenticated, !isRefreshingAll, !isTransferring, !needsSignIn else { return }
        if !force && Date().timeIntervalSince(lastRefresh) < 15 { return }
        Task { await refreshAll(forceNetwork: true) }
    }

    public func copyBarkRelayEnv(includeSession: Bool) async {
        let creds = includeSession ? await tokenManager.currentCredentials() : nil
        let envText = BarkRelayConfigBuilder.envFile(
            config: preferences.barkConfig,
            educationId: selectedStudent?.educationId,
            cutoff: preferences.gradeRoundingCutoff,
            useWeights: preferences.isUsedWeight,
            lowBalanceRub: preferences.lowBalanceThresholdRub,
            notifyGrades: preferences.notifyNewGrades,
            notifyGateway: preferences.notifyGateway,
            notifyLowBalance: preferences.notifyLowBalance,
            credentials: creds
        )
        copyHomeworkText(envText, label: includeSession ? "Конфиг с сессией скопирован" : "Конфиг .env скопирован")
    }

    public func copyBarkRelayInstallCommand() {
        copyHomeworkText(BarkRelayConfigBuilder.quickInstallCommand, label: "Команда для сервера скопирована")
    }

    /// Jumps directly into the unified Diary prepared for homework completion (deep links, Siri, Control Center).
    public func openHomeworkFocus(on date: CalendarDay) {
        let target = selectableDates.contains(date) ? date : today
        diaryViewMode = .day
        openTab(.diary, date: target)
        Task { await ensureWeek(target) }
    }

    public func openTab(_ tab: DiaryTabID, date: CalendarDay? = nil) {
        if let date, selectableDates.contains(date) {
            selectedDiaryDate = date
        }
        showSettingsSheet = false
        showGatewayHistory = false
        if tab == .grades { gradePath = [] }
        let hidden = !preferences.isTabVisible(tab)
        presentedTab = hidden ? tab : nil
        if !hidden { activeTab = tab }
    }

    public func handleQuickAction(type: String) {
        switch type {
        case "com.andrewbpc.paperlessdiary.tomorrow",
             "com.andrewbpc.paperlessdiary.planner":
            openHomeworkFocus(on: preparationDay)
        case "com.andrewbpc.paperlessdiary.week":
            selectedDiaryDate = today
            diaryViewMode = .week
            openTab(.diary, date: today)
        case "com.andrewbpc.paperlessdiary.grades":
            openTab(.grades)
        case "com.andrewbpc.paperlessdiary.schedule":
            openTab(.schedule, date: today)
        default:
            break
        }
    }

    private func loadDiaryAndSchedule(for profile: StudentProfile, ticket: UInt64) async {
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
        let start = today.weekStart
        async let schedule = try? api.fetchWeeklySchedule(educationId: profile.educationId, weekFrom: start, weekTo: start.addingDays(6))
        async let next = try? api.fetchWeeklySchedule(educationId: profile.educationId, weekFrom: start.addingDays(7), weekTo: start.addingDays(13))
        async let lessons: Void = loadLessons(in: diaryRangeStart...diaryRangeEnd, epoch: ticket)
        let (currentWeek, nextWeek) = await (schedule, next)
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
        if currentWeek != nil || nextWeek != nil {
            let old = rawTimetable
            let cached = old.filter { item in
                guard let day = DiaryDates.schoolDay(item.datetimeFrom) else { return false }
                return (currentWeek == nil && day.weekStart == start) || (nextWeek == nil && day.weekStart == start.addingDays(7))
            }
            rawTimetable = cached + (currentWeek ?? []) + (nextWeek ?? [])
            await cache.saveTimetable(rawTimetable, educationId: profile.educationId)
            guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
            if old != rawTimetable { await rebuildHomeworkAndSchedule() }
        }
        await lessons
    }

    private func loadLessons(in range: ClosedRange<CalendarDay>, extending: Bool = false,
                             preserveRange: Bool = false, epoch: UInt64? = nil) async {
        guard !Task.isCancelled, let profile = selectedStudent, epoch == nil || epoch == scopeGuard.epoch else { return }
        let request = UUID()
        diaryID = request
        isLoadingDiary = true
        diaryError = nil
        pendingDiaryRange = range
        defer {
            if request == diaryID {
                isLoadingDiary = false
                pendingDiaryRange = nil
            }
        }
        let previous = extending ? (diaryRangeStart...diaryRangeEnd) : nil
        let query = DiaryCalendar.lessonQuery(for: range, extending: previous, periods: schoolPeriods)
        do {
            let fetched = try await api.fetchLessons(educationId: profile.educationId, fromDay: query.lowerBound, toDay: query.upperBound)
            guard request == diaryID, !Task.isCancelled else { return }
            let old = rawLessons
            let updated = await Task.detached(priority: .userInitiated) {
                DiaryCalendar.replacing(query, in: old, with: fetched)
            }.value
            guard request == diaryID, !Task.isCancelled else { return }
            rawLessons = updated
            if !preserveRange {
                if extending, let previous = fetchedLessonRange, previous.overlaps(query) {
                    fetchedLessonRange = min(previous.lowerBound, query.lowerBound)...max(previous.upperBound, query.upperBound)
                } else {
                    fetchedLessonRange = query
                }
                diaryRangeStart = range.lowerBound
                diaryRangeEnd = range.upperBound
            }
            lessonCoverage.record(range)
            await cache.saveLessons(rawLessons, educationId: profile.educationId, coverage: lessonCoverage)
            guard request == diaryID else { return }
            await rebuildHomeworkAndSchedule()
        } catch {
            guard request == diaryID, !Task.isCancelled else { return }
            if case DiaryAPIError.unauthenticated = error { await handleUnauthenticated() }
            else { diaryError = "Не удалось обновить задания. Проверьте подключение." }
        }
    }

    public func requestHorizonChange() {
        horizonUpdate?.cancel()
        horizonUpdate = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            let span = self.preferences.diaryHorizonDays
            let start = min(self.today.addingDays(-span), self.selectedDiaryDate.weekStart)
            let end = max(self.today.addingDays(span), self.selectedDiaryDate.weekStart.addingDays(6))
            await self.loadLessons(in: start...end)
        }
    }

    public func resumeSchoolDay() async {
        let hadAccess = notifications.isAuthorized
        await notifications.refreshAuthorizationStatus()
        guard isAuthenticated, !isLoadingSession else { return }
        if selectedStudent == nil {
            if !needsSignIn && !isRefreshingAll { await refreshAll() }
            return
        }
        if today != CalendarDay.today {
            await updateSchoolDay()
        } else if Date().timeIntervalSince(lastRefresh) >= Self.foregroundStaleInterval && !isTransferring && !isLoadingDiary && !needsSignIn {
            await refreshAll(forceNetwork: !isSyncHubActive)
        }
        if hadAccess != notifications.isAuthorized {
            await syncEveningHomeworkReminder()
        }
    }

    public func updateSchoolDay() async {
        let now = CalendarDay.today
        guard now != today else { return }
        let previous = today
        if selectedDiaryDate == previous { selectedDiaryDate = now }
        today = now
        hasCurrentBalance = false
        foodSpending = FoodSpending(sales: foodSales, today: now)
        guard isAuthenticated, selectedStudent != nil else { return }
        let span = preferences.diaryHorizonDays
        diaryRangeStart = min(now.addingDays(-span), selectedDiaryDate.weekStart)
        diaryRangeEnd = max(now.addingDays(span), selectedDiaryDate.weekStart.addingDays(6))
        await rebuildHomeworkAndSchedule()
        await refreshAll()
    }

    public func ensureWeek(_ day: CalendarDay) async {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
        guard selectableDates.contains(day) else { return }
        let start = day.weekStart
        let end = start.addingDays(6)
        if start < diaryRangeStart || end > diaryRangeEnd {
            if let pendingDiaryRange, pendingDiaryRange.contains(start), pendingDiaryRange.contains(end) { return }
            let lo = min(start.addingDays(-7), diaryRangeStart)
            let hi = max(end.addingDays(7), diaryRangeEnd)
            // A navigation request can supersede an in-flight initial load. In that case
            // it must fetch the original interval too, otherwise today would be left stale.
            let canExtend = !isLoadingDiary && fetchedLessonRange != nil
            await loadLessons(in: lo...hi, extending: canExtend)
        }
    }

    public func jumpToDate(_ day: CalendarDay) async {
        guard selectableDates.contains(day) else { return }
        selectedDiaryDate = day
        await ensureWeek(day)
    }

    private func loadSubjects(for profile: StudentProfile, ticket: UInt64) async {
        guard let list = try? await api.fetchStudiedSubjects(educationId: profile.educationId, groupId: profile.groupId) else {
            return
        }
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
        studiedSubjects = list.sorted { $0.name < $1.name }
        await cache.saveSubjects(studiedSubjects, educationId: profile.educationId)
    }

    private func loadPeriodsAndMarks(for profile: StudentProfile, ticket: UInt64, currentOnly: Bool = false) async {
        do {
            let loadedPeriods = try await api.fetchPeriods(groupId: profile.groupId)
            guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
            let changed = schoolPeriods.filter(\.isVacation) != loadedPeriods.filter(\.isVacation)
            schoolPeriods = loadedPeriods
            await cache.savePeriods(loadedPeriods, educationId: profile.educationId)
            guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
            if changed && calendar != nil { await rebuildHomeworkAndSchedule() }
            guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }

            let chosen: GradesSelectionMode
            if case .work(let periodID, _) = gradePath.first, let requested = periods.first(where: { $0.id == periodID }) {
                chosen = .period(requested)
            } else if case .subjectInPeriod(let periodID, _) = gradePath.first,
                      let requested = periods.first(where: { $0.id == periodID }) {
                chosen = .period(requested)
            } else if gradePeriodChosenByUser, selectedGradeMode == .finalGrades {
                chosen = .finalGrades
            } else if gradePeriodChosenByUser, case .period(let previous) = selectedGradeMode,
                      let current = periods.first(where: { $0.id == previous.id }) {
                chosen = .period(current)
            } else if let cur = Self.pickCurrentPeriod(from: periods, today: today) {
                chosen = .period(cur)
            } else {
                chosen = .finalGrades
            }
            let current = Self.pickCurrentPeriod(from: periods, today: today)
            if let current, chosen.id != GradesSelectionMode.period(current).id, preferences.notifyNewGrades {
                // Checking the current term must never change a historical selection.
                if let fresh = try? await api.fetchPeriodMarks(educationId: profile.educationId,
                                                               fromDateRu: current.dateFrom, toDateRu: current.dateTo) {
                    await checkCurrentMarks(fresh, period: current, profile: profile, ticket: ticket)
                }
                if currentOnly { return }
                guard chosen.id == selectedGradeMode?.id else { return }
            }
            await fetchMarksForMode(chosen, profile: profile, ticket: ticket)
        } catch DiaryAPIError.unauthenticated {
            guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
            await handleUnauthenticated()
        } catch {
            guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
            marksError = "Не удалось обновить учебные периоды."
        }
    }

    public func selectGradeMode(_ mode: GradesSelectionMode) async {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil {
            selectedGradeMode = mode
            applyPreviewMarks(for: mode)
            return
        }
#endif
        guard let profile = selectedStudent else { return }
        if selectedGradeMode != mode { haptics.trigger(.navigation) }
        gradePeriodChosenByUser = true
        await fetchMarksForMode(mode, profile: profile, ticket: scopeGuard.epoch)
    }

    private func fetchMarksForMode(_ mode: GradesSelectionMode, profile: StudentProfile, ticket: UInt64) async {
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
        let request = UUID()
        marksID = request
        let switching = selectedGradeMode?.id != mode.id
        selectedGradeMode = mode
        marksError = nil
        if switching {
            marks = []
            subjectGrades = []
        }
        isLoadingMarks = true
        defer { if request == marksID { isLoadingMarks = false } }

        let isFinal = (mode == .finalGrades)
        let isActiveCurrentPeriod: Bool = {
            guard case .period(let p) = mode else { return false }
            return Self.pickCurrentPeriod(from: periods, today: today)?.id == p.id
        }()
        let cacheKey: String
        switch mode {
        case .period(let p): cacheKey = "p_\(p.id)"
        case .finalGrades: cacheKey = "final"
        }

        if marks.isEmpty, let cached = await cache.loadMarks(educationId: profile.educationId, periodKey: cacheKey),
           request == marksID {
            marks = cached
            let grouped = GradeCalculator.groupBySubject(cached, excludePeriodSummaries: !isFinal, weightConfig: preferences.workWeights)
            subjectGrades = grouped
            if isActiveCurrentPeriod {
                currentPeriodSubjectGrades = grouped
                publishSystemSnapshot()
            }
        }

        guard request == marksID else { return }
        if isFinal && isSyncHubActive,
           let baseURL = preferences.syncHub.normalizedBaseURL,
           let token = syncHubTokenValue() {
            let mode = preferences.syncHub.transportMode
            do {
                let res = try await syncHubClient.fetchSnapshot(
                    baseURL: baseURL,
                    token: token,
                    etag: nil,
                    transportMode: mode
                )
                guard request == marksID, !Task.isCancelled else { return }
                if case .snapshot(let snap, let etag, let latencyMs) = res,
                   (snap.educationId == 0 || snap.educationId == profile.educationId),
                   !snap.finalGrades.isEmpty {
                    lastSyncHubETag = etag
                    lastSyncHubLatencyMs = latencyMs
                    lastSyncHubError = nil
                    let weightConfig = preferences.workWeights
                    let grouped = await Task.detached(priority: .userInitiated) {
                        GradeCalculator.groupBySubject(snap.finalGrades, excludePeriodSummaries: false, weightConfig: weightConfig)
                    }.value
                    guard request == marksID, !Task.isCancelled else { return }
                    marks = snap.finalGrades
                    subjectGrades = grouped
                    await cache.saveMarks(snap.finalGrades, educationId: profile.educationId, periodKey: "final")
                    return
                }
            } catch SyncHubError.unauthorized {
                lastSyncHubError = SyncHubError.unauthorized.localizedDescription
                if mode == .syncHubOnly {
                    marksError = SyncHubError.unauthorized.localizedDescription
                    return
                }
            } catch {
                lastSyncHubError = error.localizedDescription
                if mode == .syncHubOnly {
                    marksError = error.localizedDescription
                    return
                }
            }
        }
        do {
            let fetched: [MarkItemDTO]
            switch mode {
            case .period(let p):
                fetched = try await api.fetchPeriodMarks(
                    educationId: profile.educationId,
                    fromDateRu: p.dateFrom,
                    toDateRu: p.dateTo
                )
            case .finalGrades:
                fetched = try await api.fetchFinalGrades(educationId: profile.educationId, today: today)
            }
            let weightConfig = preferences.workWeights
            let grouped = await Task.detached(priority: .userInitiated) {
                GradeCalculator.groupBySubject(fetched, excludePeriodSummaries: !isFinal, weightConfig: weightConfig)
            }.value
            guard request == marksID, !Task.isCancelled else { return }
            marks = fetched
            subjectGrades = grouped
            if isActiveCurrentPeriod {
                currentPeriodSubjectGrades = grouped
                publishSystemSnapshot(reindexSpotlight: true)
            }
            await cache.saveMarks(fetched, educationId: profile.educationId, periodKey: cacheKey)
            if case .period(let period) = mode {
                await checkCurrentMarks(fetched, period: period, profile: profile, ticket: ticket)
            }
        } catch DiaryAPIError.unauthenticated {
            guard request == marksID else { return }
            await handleUnauthenticated()
        } catch {
            guard request == marksID, !Task.isCancelled else { return }
            marksError = "Не удалось обновить оценки за выбранный период."
        }
    }

    private func checkCurrentMarks(_ marks: [MarkItemDTO], period: PeriodItemDTO,
                                   profile: StudentProfile, ticket: UInt64) async {
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket),
              !Task.isCancelled, Self.pickCurrentPeriod(from: periods, today: today)?.id == period.id else { return }
        let result = DiaryNotificationEngine.evaluateNewMarks(
            previousState: notifications.loadState(for: profile.educationId),
            periodKey: "p_\(period.id)", marks: marks, useWeights: preferences.isUsedWeight,
            thresholds: preferences.gradeThresholds
        )
        notifications.saveState(result.state, for: profile.educationId)
        if !result.events.isEmpty {
            gradeChangeJournal.append(result.events)
            let updatedJournal = gradeChangeJournal
            await cache.saveGradeJournal(updatedJournal, educationId: profile.educationId)
        }
        if preferences.notifyNewGrades {
            await notifications.deliver(result.notifications, bark: preferences.barkConfig)
        }
    }

    public func loadFoodAndGateway(for profile: StudentProfile, ticket: UInt64, alertsOnly: Bool = false) async {
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
        let request = UUID()
        foodID = request
        isLoadingFood = true
        if !alertsOnly { foodError = nil }
        defer { if request == foodID { isLoadingFood = false } }

        // A background gateway check should not fetch two months of purchases.
        let checkAccounts = !alertsOnly || preferences.notifyLowBalance
        let checkGateway = !alertsOnly || preferences.notifyGateway
        let toDay = self.today
        let fromDay = toDay.addingDays(-59)
        let api = self.api
        async let accTask: Result<[FoodAccountDTO], Error>? = {
            guard checkAccounts else { return nil }
            do { return .success(try await api.fetchFoodAccounts(regId: profile.regId)) }
            catch { return .failure(error) }
        }()
        async let salesTask: [FoodSaleDTO]? = {
            guard !alertsOnly else { return nil }
            return try? await api.fetchFoodSales(regId: profile.regId, fromDay: fromDay, toDay: toDay)
        }()
        async let gwTask: [GatewayItemDTO]? = {
            guard checkGateway else { return nil }
            return try? await api.fetchGatewayEvents(educationId: profile.educationId, limit: 30)
        }()

        let (accResult, sales, gw) = await (accTask, salesTask, gwTask)
        guard request == foodID, !Task.isCancelled,
              scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }

        switch accResult {
        case nil: break
        case .success(let accs)?:
            foodAccounts = accs
            foodError = nil
            hasCurrentBalance = !accs.isEmpty && accs.allSatisfy { $0.numericBalance != nil }
        case .failure(let err)?:
            foodError = err.localizedDescription
            hasCurrentBalance = false
        }
        if !alertsOnly { salesUnavailable = sales == nil }
        if let sales { foodSales = sales.filter { !$0.isRemoved } }
        if checkGateway { gatewayUnavailable = gw == nil }
        if let gw { gatewayEvents = DiaryNotificationEngine.gatewayTimeline(gw) }
        if case .success(let accs)? = accResult { await cache.saveFoodAccounts(accs, educationId: profile.educationId) }
        if let sales, request == foodID { await cache.saveFoodSales(sales, educationId: profile.educationId) }
        if let gw, request == foodID { await cache.saveGateway(gw, educationId: profile.educationId) }

        await evaluateFoodAndGatewayNotifications(
            gateway: gw,
            accountsResult: accResult,
            profile: profile,
            requestID: request
        )
    }

    private func evaluateFoodAndGatewayNotifications(
        gateway: [GatewayItemDTO]?,
        accountsResult: Result<[FoodAccountDTO], Error>?,
        profile: StudentProfile,
        requestID: UUID
    ) async {
        guard requestID == foodID, !Task.isCancelled else { return }
        var state = notifications.loadState(for: profile.educationId)
        var outgoing: [DiaryNotificationPayload] = []

        if let gw = gateway {
            let snapshot = latestSnapshot?.forDay(today)
            let eval = DiaryNotificationEngine.evaluateNewGatewayEvents(
                previousState: state,
                events: gw,
                today: today,
                schoolName: profile.institutionName,
                todayLessons: snapshot?.todayLessons ?? [],
                tomorrowRemainingCount: snapshot?.homeworkAvailable == true ? snapshot?.tomorrowRemainingCount : nil,
                tomorrowTitle: snapshot?.tomorrowTitle ?? preparationDay.ruShortDateTitle
            )
            state = eval.state
            if preferences.notifyGateway { outgoing.append(contentsOf: eval.notifications) }
        }

        if case .success(let accs)? = accountsResult, preferences.notifyLowBalance {
            let eval = DiaryNotificationEngine.evaluateLowBalance(
                previousState: state,
                accounts: accs,
                thresholdRub: preferences.lowBalanceThresholdRub,
                today: today
            )
            state = eval.state
            if let alert = eval.notification {
                outgoing.append(alert)
            }
        }

        notifications.saveState(state, for: profile.educationId)
        if !outgoing.isEmpty {
            await notifications.deliver(outgoing, bark: preferences.barkConfig)
        }
    }

    public func refreshFoodNow() async {
        guard let profile = selectedStudent else { return }
        guard !isLoadingFood, !isTransferring else { return }
        if isSyncHubActive,
           let baseURL = preferences.syncHub.normalizedBaseURL,
           let token = syncHubTokenValue() {
            let ticket = scopeGuard.epoch
            let request = UUID()
            foodID = request
            isLoadingFood = true
            foodError = nil
            resetSyncHubCircuitBreakers()
            let mode = preferences.syncHub.transportMode
            do {
                let res = try await syncHubClient.triggerRefresh(baseURL: baseURL, token: token, transportMode: mode)
                guard request == foodID, scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket), !Task.isCancelled else {
                    if request == foodID { isLoadingFood = false }
                    return
                }
                if res.snapshot.educationId == 0 || res.snapshot.educationId == profile.educationId {
                    lastSyncHubETag = res.etag
                    lastSyncHubLatencyMs = res.latencyMs
                    lastSyncHubError = nil
                    isLoadingFood = false
                    await applySyncHubSnapshot(res.snapshot, for: profile, ticket: ticket)
                    lastRefresh = Date()
                    haptics.trigger(.refreshSnap)
                    return
                }
            } catch SyncHubError.unauthorized {
                if request == foodID { isLoadingFood = false }
                lastSyncHubError = SyncHubError.unauthorized.localizedDescription
                if mode == .syncHubOnly {
                    foodError = SyncHubError.unauthorized.localizedDescription
                    return
                }
            } catch {
                if request == foodID { isLoadingFood = false }
                lastSyncHubError = error.localizedDescription
                if mode == .syncHubOnly {
                    foodError = error.localizedDescription
                    return
                }
            }
            if request == foodID { isLoadingFood = false }
        }
        await loadFoodAndGateway(for: profile, ticket: scopeGuard.epoch)
        haptics.trigger(.refreshSnap)
    }

    public func transferFoodMoney(_ review: FoodTransferReview) async throws {
        guard let profile = selectedStudent else {
            throw DiaryAPIError.serverMessage("Ученик не выбран")
        }
        guard canTransfer else {
            throw DiaryAPIError.serverMessage("Дождитесь обновления баланса.")
        }
        try review.validateCurrent(educationId: profile.educationId, accounts: foodAccounts)
        let ticket = scopeGuard.epoch
        isTransferring = true
        hasCurrentBalance = false
        defer { isTransferring = false }
        do {
            try await api.transferBetweenFoodWallets(regId: profile.regId, fromAccountId: review.source.id,
                                                    toAccountId: review.destination.id, amount: review.amount)
        } catch {
            await loadFoodAndGateway(for: profile, ticket: ticket)
            throw error
        }
        guard scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
        haptics.trigger(.success)
        showToast("Перевод выполнен")
        await loadFoodAndGateway(for: profile, ticket: ticket)
    }

    // MARK: - Attachments & Toast

    private var attachmentsDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("DiaryAttachments", isDirectory: true)
    }

    public func downloadAttachment(_ file: AttachmentFileDTO) async throws -> URL {
        guard let uuid = file.uuid, !uuid.isEmpty else {
            throw DiaryAPIError.serverMessage("Отсутствует идентификатор вложения")
        }
        try Task.checkCancellation()
        let request = UUID()
        attachmentID = request
        haptics.trigger(.tap)
        isDownloadingAttachment = true
        defer { if request == attachmentID { isDownloadingAttachment = false } }

        let (data, suggested) = try await api.downloadAttachment(uuid: uuid)
        guard request == attachmentID, !Task.isCancelled else { throw CancellationError() }
        let name = (suggested ?? file.displayName).replacingOccurrences(of: "/", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = ["", ".", ".."].contains(name) ? "Вложение" : name
        let tempDir = attachmentsDirectory.appendingPathComponent(request.uuidString, isDirectory: true)
        let targetURL = tempDir.appendingPathComponent(safeName, isDirectory: false)
        do {
            try await Task.detached {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                try data.write(to: targetURL, options: .atomic)
            }.value
            guard request == attachmentID, !Task.isCancelled else { throw CancellationError() }
            return targetURL
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            throw error
        }
    }

    public func copyHomeworkText(_ text: String, label: String = "ДЗ скопировано") {
#if canImport(UIKit)
        UIPasteboard.general.string = text
#endif
        haptics.trigger(.copySuccess)
        guard preferences.showCopyToast else { return }
        showToast(label)
    }

    public func showToast(_ label: String) {
        copyToastText = label
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self.copyToastText = nil
        }
    }

    public func dismissCopyToastImmediately() {
        toastTask?.cancel()
        if copyToastText != nil {
            copyToastText = nil
        }
    }

    private func handleUnauthenticated() async {
        guard isAuthenticated else { return }
        needsSignIn = true
        globalBannerError = "Сессия истекла. Войдите снова."
    }

    private static func pickCurrentPeriod(from periods: [PeriodItemDTO], today: CalendarDay = .today) -> PeriodItemDTO? {
        DiaryAPIClient.activePeriod(from: periods, on: today)
    }

}
