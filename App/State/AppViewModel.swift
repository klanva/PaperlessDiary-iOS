import Foundation
import Observation
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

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
    public let liveActivity = LessonLiveActivityController()
    public let biometricLock = BiometricLockManager()
    @ObservationIgnored private let cache: LocalCacheStore
    @ObservationIgnored private let scopeGuard = StudentScopeGuard()

    // Auth & Root Navigation
    public var isAuthenticated = false
    public var isLoadingSession = true
    public var loginError: String?
    public var activeTab: DiaryTabID = .diary
    public var showPlannerModal = false
    public var showSettingsSheet = false
    public var globalBannerError: String?
    public var isRefreshingAll = false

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

    // Student Scope
    public var students: [StudentProfile] = []
    public var selectedStudent: StudentProfile?

    // Homework & Diary
    public var diarySections: [HomeworkDaySection] = []
    public var selectedDiaryDate: CalendarDay = .today
    public var diaryRangeStart: CalendarDay = CalendarDay.today.addingDays(-14)
    public var diaryRangeEnd: CalendarDay = CalendarDay.today.addingDays(14)
    public var isLoadingDiary = false
    public var rawLessons: [HomeworkLessonDTO] = []
    public var rawTimetable: [TimetableItem] = []

    // Studied Subjects & History
    public var studiedSubjects: [StudiedSubject] = []
    public var subjectHistoryLessons: [HomeworkLessonDTO] = []
    public var isLoadingSubjectHistory = false

    // Grades & Periods
    public var periods: [PeriodItemDTO] = []
    public var selectedGradeMode: GradesSelectionMode?
    public var marks: [MarkItemDTO] = []
    public var subjectGrades: [SubjectGradesSummary] = []
    public var isLoadingMarks = false

    // Schedule & System Snapshot
    public var weeklySchedule: [[ScheduleSlot]] = Array(repeating: [], count: 7)
    public var latestSnapshot: SharedDiarySnapshot?

    // Food & Turnstile
    public var foodAccounts: [FoodAccountDTO] = []
    public var foodSales: [FoodSaleDTO] = []
    public var gatewayEvents: [GatewayItemDTO] = []
    public var isLoadingFood = false
    public var foodError: String?
    public var isTransferring = false

    // Attachment preview & toast
    public var downloadedPreviewURL: URL?
    public var isDownloadingAttachment = false
    public var attachmentError: String?
    public var copyToastText: String?

    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var systemSyncTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSpotlightReindex = false
    @ObservationIgnored private var hasPickedInitialDiaryDate = false

    public init() {
        let prefs = DiaryPreferences()
        self.preferences = prefs
        self.haptics = HapticsManager(prefs: prefs)
#if canImport(Security)
        let storage = KeychainTokenStorage()
#else
        let storage = InMemoryTokenStorage()
#endif
        let tm = SessionTokenManager(storage: storage)
        self.tokenManager = tm
        self.api = DiaryAPIClient(tokenManager: tm)
        self.cache = LocalCacheStore()
        self.latestSnapshot = SharedDiarySnapshotStore.load()
        let horizon = prefs.diaryHorizonDays
        self.diaryRangeStart = CalendarDay.today.addingDays(-horizon)
        self.diaryRangeEnd = CalendarDay.today.addingDays(horizon)
    }

    public func bootstrap() async {
        isLoadingSession = true
        let hasTok = await tokenManager.hasSession()
        isAuthenticated = hasTok
        if hasTok && preferences.biometricLockEnabled {
            biometricLock.lockIfEnabled(enabled: true)
            await biometricLock.authenticate()
        }
        isLoadingSession = false

        if hasTok {
            syncPendingWidgetOverridesIfNeeded()
            await loadCachedStudentsFirst()
            consumePendingRouteIfNeeded()
            liveActivity.syncStatus()
            await refreshAll(forceNetwork: true)
        }
    }

    public func signInWithEmail(email: String, password: String) async {
        loginError = nil
        do {
            _ = try await api.loginWithEmail(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            haptics.trigger(.success)
            isAuthenticated = true
            await refreshAll(forceNetwork: true)
        } catch {
            haptics.trigger(.error)
            loginError = error.localizedDescription
        }
    }

    public func completeWebLogin(jwtToken: String, cookies: [String: String]) async {
        loginError = nil
        await tokenManager.saveCredentials(SessionCredentials(
            jwtToken: jwtToken,
            ssoKey: cookies["sso-key"],
            extraCookies: cookies
        ))
        haptics.trigger(.success)
        isAuthenticated = true
        await refreshAll(forceNetwork: true)
    }

    public func completeManualTokenLogin(_ rawToken: String) async {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            loginError = "Вставьте непустой ключ доступа"
            return
        }
        await tokenManager.updateToken(trimmed)
        haptics.trigger(.success)
        isAuthenticated = true
        await refreshAll(forceNetwork: true)
    }

    public func fetchESIALoginURL() async throws -> URL {
        try await api.fetchESIALoginURL()
    }

    public func logout() async {
        haptics.trigger(.confirm)
        await liveActivity.endAll()
        SharedDiarySnapshotStore.clear()
        SpotlightIndexer.clearIndex()
        latestSnapshot = nil
#if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
#endif
        _ = await scopeGuard.reset()
        await tokenManager.logout()
        await cache.clearAll()
        students = []
        selectedStudent = nil
        rawLessons = []
        rawTimetable = []
        diarySections = []
        periods = []
        marks = []
        subjectGrades = []
        studiedSubjects = []
        foodAccounts = []
        foodSales = []
        gatewayEvents = []
        hasPickedInitialDiaryDate = false
        systemSyncTask?.cancel()
        isAuthenticated = false
        globalBannerError = nil
    }

    // MARK: - Data Loading

    private func loadCachedStudentsFirst() async {
        guard let cached = await cache.loadStudents(), !cached.isEmpty else { return }
        students = cached
        let savedId = preferences.selectedEducationId
        let picked = cached.first(where: { $0.educationId == savedId }) ?? cached[0]
        await activateStudent(picked, fetchRemote: false)
    }

    public func refreshAll(forceNetwork: Bool = true) async {
        guard isAuthenticated else { return }
        isRefreshingAll = true
        globalBannerError = nil
        defer { isRefreshingAll = false }

        do {
            let fetchedStudents = try await api.fetchStudents()
            if !fetchedStudents.isEmpty {
                await cache.saveStudents(fetchedStudents)
                students = fetchedStudents
                let desiredId = selectedStudent?.educationId ?? preferences.selectedEducationId
                let target = fetchedStudents.first(where: { $0.educationId == desiredId }) ?? fetchedStudents[0]
                await activateStudent(target, fetchRemote: forceNetwork)
                haptics.trigger(.refreshSnap)
            } else if selectedStudent == nil {
                globalBannerError = "Сервер не вернул список учеников"
            }
        } catch DiaryAPIError.unauthenticated {
            await handleUnauthenticated()
        } catch {
            if students.isEmpty {
                globalBannerError = error.localizedDescription
            } else if let cur = selectedStudent, forceNetwork {
                await activateStudent(cur, fetchRemote: true)
            }
        }
    }

    public func selectStudent(_ profile: StudentProfile) async {
        haptics.trigger(.navigation)
        preferences.selectedEducationId = profile.educationId
        await activateStudent(profile, fetchRemote: true)
    }

    private func activateStudent(_ profile: StudentProfile, fetchRemote: Bool) async {
        selectedStudent = profile
        preferences.selectedEducationId = profile.educationId
        let ticket = await scopeGuard.selectStudent(educationId: profile.educationId)

        let horizon = preferences.diaryHorizonDays
        diaryRangeStart = CalendarDay.today.addingDays(-horizon)
        diaryRangeEnd = CalendarDay.today.addingDays(horizon)
        selectedDiaryDate = .today
        hasPickedInitialDiaryDate = false
        rawLessons = await cache.loadLessons(educationId: profile.educationId) ?? []
        rawTimetable = await cache.loadTimetable(educationId: profile.educationId) ?? []
        studiedSubjects = await cache.loadSubjects(educationId: profile.educationId) ?? []
        periods = await cache.loadPeriods(educationId: profile.educationId) ?? []
        foodAccounts = await cache.loadFoodAccounts(educationId: profile.educationId) ?? []
        foodSales = await cache.loadFoodSales(educationId: profile.educationId) ?? []
        gatewayEvents = await cache.loadGateway(educationId: profile.educationId) ?? []

        rebuildHomeworkAndSchedule()
        pickDefaultPeriodAndLoadCachedMarks(educationId: profile.educationId)

        guard fetchRemote else { return }

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadDiaryAndSchedule(for: profile, ticket: ticket) }
            group.addTask { await self.loadPeriodsAndMarks(for: profile, ticket: ticket) }
            group.addTask { await self.loadSubjects(for: profile, ticket: ticket) }
            group.addTask { await self.loadFoodAndGateway(for: profile, ticket: ticket) }
        }
    }

    public func rebuildHomeworkAndSchedule() {
        let sections = HomeworkTransferEngine.buildDiaryDays(
            lessons: rawLessons,
            timetable: rawTimetable,
            startDate: diaryRangeStart,
            endDate: diaryRangeEnd,
            transferToNextLesson: preferences.isTransferHwEnabled
        )
        diarySections = sections

        let idx = HomeworkTransferEngine.buildLessonIndex(lessons: rawLessons, timetable: rawTimetable)
        weeklySchedule = idx.effectiveWeekly

        let outOfRange = !sections.contains(where: { $0.date == selectedDiaryDate })
        if !hasPickedInitialDiaryDate || outOfRange {
            if let todaySec = sections.first(where: { $0.date == selectedDiaryDate }), !todaySec.items.isEmpty {
                hasPickedInitialDiaryDate = true
            } else if let nearest = sections.first(where: { $0.date >= .today && $0.items.contains(where: { !$0.isPlaceholder }) }) {
                selectedDiaryDate = nearest.date
                hasPickedInitialDiaryDate = true
            } else if let firstDay = sections.first?.date {
                selectedDiaryDate = firstDay
            }
        }

        publishSystemSnapshot(reindexSpotlight: true)
    }

    public func syncPendingWidgetOverridesIfNeeded() {
        let overrides = SharedDiarySnapshotStore.consumePendingWidgetOverrides()
        guard !overrides.isEmpty else { return }
        for (eduId, map) in overrides {
            let targetEdu = eduId > 0 ? eduId : (selectedStudent?.educationId ?? preferences.selectedEducationId)
            guard targetEdu > 0 else { continue }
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
        let wasCompleted = preferences.completedKeys(for: educationId).contains(key)
        preferences.toggleTaskCompleted(key, educationId: educationId)
        haptics.trigger(wasCompleted ? .toggleOff : .taskComplete)
        publishSystemSnapshot()
    }

    public func setAllTasksCompleted(for summary: PlannerDaySummary, completed: Bool, educationId: Int) {
        let keys = summary.tasks.map(\.id)
        guard !keys.isEmpty else { return }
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
        preferences.setTasksCompleted(keys, completed: !alreadyDone, educationId: eduId)
        haptics.trigger(alreadyDone ? .toggleOff : .taskComplete)
        showToast(alreadyDone ? "Возвращено в план ДЗ" : "Отмечено выполненным")
        publishSystemSnapshot()
    }

    private func plannerKeys(for card: HomeworkDayCard, on date: CalendarDay) -> [String] {
        guard let eduId = selectedStudent?.educationId, !card.isPlaceholder else { return [] }
        return card.tasks.compactMap { task in
            let raw = HomeworkTextFormatter.fixGluedURLs(
                task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            )
            let files = task.files ?? []
            let hasText = !raw.isEmpty && raw != HomeworkTransferEngine.noDataText
            guard hasText || !files.isEmpty else { return nil }
            let effectiveText = hasText ? raw : "См. вложения"
            return PlannerEngine.taskKey(
                educationId: eduId,
                date: date,
                subject: card.subject,
                text: effectiveText,
                files: files
            )
        }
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
        guard let student = selectedStudent else { return }
        let today = CalendarDay.today
        let dow = max(0, min(6, today.isoWeekday - 1))
        let todaySlotsRaw: [ScheduleSlot] = (0..<weeklySchedule.count).contains(dow) ? weeklySchedule[dow] : []
        let todayLessons = todaySlotsRaw.map { slot in
            SharedLessonSlot(
                number: slot.number,
                subjectName: slot.subjectName,
                startMinutes: slot.startMinutes,
                endMinutes: slot.endMinutes,
                startTimeLabel: slot.startTimeLabel ?? "",
                endTimeLabel: slot.endTimeLabel ?? ""
            )
        }

        let prepDay = PlannerEngine.preparationDay(today: today, sections: diarySections)
        let plannerDays = PlannerEngine.buildPlannerDays(
            sections: diarySections,
            educationId: student.educationId,
            completedKeys: preferences.completedKeys(for: student.educationId),
            behavior: .strike
        )
        let prepSummary = plannerDays.first(where: { $0.date == prepDay }) ?? plannerDays.first(where: { $0.date >= today })
        let tomorrowTasks = (prepSummary?.tasks ?? []).prefix(6).map { task in
            SharedHomeworkPreview(
                id: task.id,
                subject: task.subject,
                text: task.displayText,
                isCompleted: task.isCompleted
            )
        }

        let avgs = subjectGrades.compactMap { $0.displayedAverage(useWeights: preferences.isUsedWeight) }
        let overallVal: Double? = avgs.isEmpty ? nil : (avgs.reduce(0, +) / Double(avgs.count))
        var topMap: [String: Double] = [:]
        for item in subjectGrades.prefix(12) {
            if let v = item.displayedAverage(useWeights: preferences.isUsedWeight) {
                topMap[item.subjectName] = v
            }
        }

        let snapshot = SharedDiarySnapshot(
            updatedAt: Date(),
            educationId: student.educationId,
            studentName: student.shortName,
            groupName: student.groupName,
            todayIsoDate: today.isoString,
            todayLessons: todayLessons,
            tomorrowTitle: (prepSummary?.date ?? prepDay).ruShortDateTitle,
            tomorrowIsoDate: (prepSummary?.date ?? prepDay).isoString,
            tomorrowRemainingCount: prepSummary?.remainingCount ?? 0,
            tomorrowTotalCount: prepSummary?.totalCount ?? 0,
            tomorrowTasks: tomorrowTasks,
            overallAverageText: overallVal.map { GradeCalculator.formatAverage($0) },
            overallAverageValue: overallVal,
            topSubjectAverages: topMap,
            gradeCutoff: preferences.gradeRoundingCutoff
        )

        SharedDiarySnapshotStore.save(snapshot)
        latestSnapshot = snapshot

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
                SpotlightIndexer.index(sections: self.diarySections, grades: self.subjectGrades)
            }
            if let latest = self.latestSnapshot {
                await self.liveActivity.syncActiveIfRunning(snapshot: latest)
            }
        }
    }

    // MARK: - Deep Links & Quick Actions

    public func consumePendingRouteIfNeeded() {
        if let pending = SharedDiarySnapshotStore.consumePendingRoute() {
            handleDeepLink(pending)
        }
    }

    public func handleDeepLink(_ url: URL) {
        guard let route = DiaryDeepLink.parse(url) else { return }
        haptics.trigger(.navigation)
        switch route {
        case .diary(let date):
            activeTab = .diary
            showPlannerModal = false
            if let date {
                Task { await jumpToDate(date) }
            }
        case .planner:
            if preferences.isTabVisible(.planner) {
                activeTab = .planner
                showPlannerModal = false
            } else {
                activeTab = .diary
                showPlannerModal = true
            }
        case .grades:
            activeTab = .grades
            showPlannerModal = false
        case .schedule:
            activeTab = .schedule
            showPlannerModal = false
        case .food:
            activeTab = .food
            showPlannerModal = false
        case .more:
            showSettingsSheet = true
            showPlannerModal = false
        case .toggleLiveActivity:
            activeTab = .schedule
            showPlannerModal = false
            Task { await toggleLiveLessonActivity() }
        }
    }

    public func handleQuickAction(type: String) {
        haptics.trigger(.navigation)
        switch type {
        case "com.andrewbpc.paperlessdiary.tomorrow":
            activeTab = .diary
            showPlannerModal = false
            selectedDiaryDate = PlannerEngine.preparationDay(sections: diarySections)
        case "com.andrewbpc.paperlessdiary.planner":
            if preferences.isTabVisible(.planner) {
                activeTab = .planner
                showPlannerModal = false
            } else {
                activeTab = .diary
                showPlannerModal = true
            }
        case "com.andrewbpc.paperlessdiary.grades":
            activeTab = .grades
            showPlannerModal = false
        case "com.andrewbpc.paperlessdiary.schedule":
            activeTab = .schedule
            showPlannerModal = false
        default:
            break
        }
    }

    private func loadDiaryAndSchedule(for profile: StudentProfile, ticket: UInt64) async {
        isLoadingDiary = true
        defer { isLoadingDiary = false }

        let bounds = HomeworkTransferEngine.currentSchoolWeekBounds()
        async let ttTask = try? api.fetchWeeklySchedule(
            educationId: profile.educationId,
            weekFrom: bounds.monday,
            weekTo: bounds.sunday
        )
        async let lessonsTask = try? api.fetchLessons(
            educationId: profile.educationId,
            fromDay: diaryRangeStart.addingDays(-7),
            toDay: diaryRangeEnd.addingDays(7)
        )

        let tt = await ttTask
        let lessons = await lessonsTask
        guard await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }

        if let tt {
            rawTimetable = tt
            await cache.saveTimetable(tt, educationId: profile.educationId)
        }
        if let lessons {
            rawLessons = mergeLessonArrays(existing: rawLessons, incoming: lessons)
            await cache.saveLessons(rawLessons, educationId: profile.educationId)
        }
        rebuildHomeworkAndSchedule()
    }

    public func loadEarlierHomework() async {
        guard let profile = selectedStudent, !isLoadingDiary else { return }
        let ticket = await scopeGuard.epoch
        isLoadingDiary = true
        defer { isLoadingDiary = false }

        let oldStart = diaryRangeStart
        let newStart = oldStart.addingDays(-14)
        diaryRangeStart = newStart
        if let more = try? await api.fetchLessons(educationId: profile.educationId, fromDay: newStart.addingDays(-7), toDay: oldStart),
           await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) {
            rawLessons = mergeLessonArrays(existing: rawLessons, incoming: more)
            await cache.saveLessons(rawLessons, educationId: profile.educationId)
            rebuildHomeworkAndSchedule()
        }
    }

    public func loadLaterHomework() async {
        guard let profile = selectedStudent, !isLoadingDiary else { return }
        let ticket = await scopeGuard.epoch
        isLoadingDiary = true
        defer { isLoadingDiary = false }

        let oldEnd = diaryRangeEnd
        let newEnd = oldEnd.addingDays(14)
        diaryRangeEnd = newEnd
        if let more = try? await api.fetchLessons(educationId: profile.educationId, fromDay: oldEnd, toDay: newEnd.addingDays(7)),
           await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) {
            rawLessons = mergeLessonArrays(existing: rawLessons, incoming: more)
            await cache.saveLessons(rawLessons, educationId: profile.educationId)
            rebuildHomeworkAndSchedule()
        }
    }

    public func applyDiaryHorizonChange() async {
        let horizon = preferences.diaryHorizonDays
        let newStart = CalendarDay.today.addingDays(-horizon)
        let newEnd = CalendarDay.today.addingDays(horizon)
        diaryRangeStart = newStart
        diaryRangeEnd = newEnd
        rebuildHomeworkAndSchedule()

        guard let profile = selectedStudent else { return }
        let ticket = await scopeGuard.epoch
        if let fetched = try? await api.fetchLessons(
            educationId: profile.educationId,
            fromDay: newStart.addingDays(-7),
            toDay: newEnd.addingDays(7)
        ), await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) {
            rawLessons = mergeLessonArrays(existing: rawLessons, incoming: fetched)
            await cache.saveLessons(rawLessons, educationId: profile.educationId)
            rebuildHomeworkAndSchedule()
        }
    }

    public func jumpToDate(_ day: CalendarDay) async {
        selectedDiaryDate = day
        if day >= diaryRangeStart && day <= diaryRangeEnd {
            rebuildHomeworkAndSchedule()
            return
        }
        diaryRangeStart = min(diaryRangeStart, day.addingDays(-7))
        diaryRangeEnd = max(diaryRangeEnd, day.addingDays(7))
        rebuildHomeworkAndSchedule()

        guard let profile = selectedStudent else { return }
        let ticket = await scopeGuard.epoch
        if let fetched = try? await api.fetchLessons(
            educationId: profile.educationId,
            fromDay: day.addingDays(-7),
            toDay: day.addingDays(7)
        ), await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) {
            rawLessons = mergeLessonArrays(existing: rawLessons, incoming: fetched)
            await cache.saveLessons(rawLessons, educationId: profile.educationId)
            rebuildHomeworkAndSchedule()
        }
    }

    private func loadSubjects(for profile: StudentProfile, ticket: UInt64) async {
        guard let list = try? await api.fetchStudiedSubjects(educationId: profile.educationId, groupId: profile.groupId) else {
            return
        }
        guard await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
        studiedSubjects = list.sorted { $0.name < $1.name }
        await cache.saveSubjects(studiedSubjects, educationId: profile.educationId)
    }

    public func loadSubjectHistory(subject: StudiedSubject) async {
        guard let profile = selectedStudent else { return }
        let ticket = await scopeGuard.epoch
        isLoadingSubjectHistory = true
        defer { isLoadingSubjectHistory = false }

        let bounds = DiaryDates.academicYearBounds()
        let fromDay = CalendarDay.parse(bounds.from) ?? CalendarDay.today.addingDays(-180)
        let toDay = CalendarDay.parse(bounds.to) ?? CalendarDay.today.addingDays(60)
        if let list = try? await api.fetchLessonsBySubject(
            educationId: profile.educationId,
            groupId: profile.groupId,
            subjectId: subject.id,
            fromDay: fromDay,
            toDay: toDay
        ), await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) {
            subjectHistoryLessons = list.sorted {
                (CalendarDay.parse($0.datetimeFrom) ?? .today) > (CalendarDay.parse($1.datetimeFrom) ?? .today)
            }
        }
    }

    private func pickDefaultPeriodAndLoadCachedMarks(educationId: Int) {
        if let current = Self.pickCurrentPeriod(from: periods) {
            selectedGradeMode = .period(current)
            Task {
                if let cachedMarks = await cache.loadMarks(educationId: educationId, periodKey: "p_\(current.id)") {
                    guard self.selectedStudent?.educationId == educationId else { return }
                    self.marks = cachedMarks
                    self.subjectGrades = GradeCalculator.groupBySubject(cachedMarks, excludePeriodSummaries: true)
                    self.publishSystemSnapshot()
                }
            }
        } else if !periods.isEmpty {
            selectedGradeMode = .period(periods[0])
        } else {
            selectedGradeMode = nil
            marks = []
            subjectGrades = []
        }
    }

    private func loadPeriodsAndMarks(for profile: StudentProfile, ticket: UInt64) async {
        do {
            let loadedPeriods = try await api.fetchPeriods(groupId: profile.groupId)
            guard await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
            periods = loadedPeriods
            await cache.savePeriods(loadedPeriods, educationId: profile.educationId)

            let chosen: GradesSelectionMode
            if let cur = selectedGradeMode, case .finalGrades = cur {
                chosen = .finalGrades
            } else if let cur = Self.pickCurrentPeriod(from: loadedPeriods) {
                chosen = .period(cur)
            } else if let first = loadedPeriods.first {
                chosen = .period(first)
            } else {
                chosen = .finalGrades
            }
            selectedGradeMode = chosen
            await fetchMarksForMode(chosen, profile: profile, ticket: ticket)
        } catch DiaryAPIError.unauthenticated {
            await handleUnauthenticated()
        } catch {
            // Keep cached marks if network fails
        }
    }

    public func selectGradeMode(_ mode: GradesSelectionMode) async {
        guard let profile = selectedStudent else { return }
        haptics.trigger(.navigation)
        selectedGradeMode = mode
        let ticket = await scopeGuard.epoch
        await fetchMarksForMode(mode, profile: profile, ticket: ticket)
    }

    private func fetchMarksForMode(_ mode: GradesSelectionMode, profile: StudentProfile, ticket: UInt64) async {
        isLoadingMarks = true
        defer { isLoadingMarks = false }

        let isFinal = (mode == .finalGrades)
        let cacheKey: String
        switch mode {
        case .period(let p): cacheKey = "p_\(p.id)"
        case .finalGrades: cacheKey = "final"
        }

        if let cached = await cache.loadMarks(educationId: profile.educationId, periodKey: cacheKey),
           await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) {
            marks = cached
            subjectGrades = GradeCalculator.groupBySubject(cached, excludePeriodSummaries: !isFinal)
            publishSystemSnapshot()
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
                fetched = try await api.fetchFinalGrades(educationId: profile.educationId)
            }
            guard await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }
            marks = fetched
            subjectGrades = GradeCalculator.groupBySubject(fetched, excludePeriodSummaries: !isFinal)
            await cache.saveMarks(fetched, educationId: profile.educationId, periodKey: cacheKey)
            publishSystemSnapshot(reindexSpotlight: true)
        } catch DiaryAPIError.unauthenticated {
            await handleUnauthenticated()
        } catch {
            // keep cached snapshot visible
        }
    }

    public func loadFoodAndGateway(for profile: StudentProfile, ticket: UInt64) async {
        isLoadingFood = true
        foodError = nil
        defer { isLoadingFood = false }

        let toDay = CalendarDay.today
        let fromDay = toDay.addingDays(-60)

        async let accTask: Result<[FoodAccountDTO], Error> = {
            do { return .success(try await api.fetchFoodAccounts(regId: profile.regId)) }
            catch { return .failure(error) }
        }()
        async let salesTask = try? api.fetchFoodSales(regId: profile.regId, fromDay: fromDay, toDay: toDay)
        async let gwTask = try? api.fetchGatewayEvents(educationId: profile.educationId, limit: 30)

        let (accResult, sales, gw) = await (accTask, salesTask, gwTask)
        guard await scopeGuard.isCurrent(educationId: profile.educationId, ticketEpoch: ticket) else { return }

        switch accResult {
        case .success(let accs):
            foodAccounts = accs
            foodError = nil
            await cache.saveFoodAccounts(accs, educationId: profile.educationId)
        case .failure(let err):
            if foodAccounts.isEmpty {
                foodError = err.localizedDescription
            }
        }
        if let sales {
            foodSales = sales
            await cache.saveFoodSales(sales, educationId: profile.educationId)
        }
        if let gw {
            gatewayEvents = gw
            await cache.saveGateway(gw, educationId: profile.educationId)
        }
    }

    public func refreshFoodNow() async {
        guard let profile = selectedStudent else { return }
        let ticket = await scopeGuard.epoch
        await loadFoodAndGateway(for: profile, ticket: ticket)
        haptics.trigger(.refreshSnap)
    }

    public func transferFoodMoney(fromId: String, toId: String, amount: Decimal) async throws {
        guard let profile = selectedStudent else {
            throw DiaryAPIError.serverMessage("Ученик не выбран")
        }
        isTransferring = true
        defer { isTransferring = false }
        try await api.transferBetweenFoodWallets(
            regId: profile.regId,
            fromAccountId: fromId,
            toAccountId: toId,
            amount: amount
        )
        haptics.trigger(.success)
        let ticket = await scopeGuard.epoch
        await loadFoodAndGateway(for: profile, ticket: ticket)
    }

    // MARK: - Attachments & Toast

    public func openAttachment(_ file: AttachmentFileDTO) async {
        guard let uuid = file.uuid, !uuid.isEmpty else {
            attachmentError = "Отсутствует идентификатор вложения"
            return
        }
        haptics.trigger(.tap)
        isDownloadingAttachment = true
        attachmentError = nil
        defer { isDownloadingAttachment = false }

        do {
            let (data, suggested) = try await api.downloadAttachment(uuid: uuid)
            let rawName = suggested ?? file.displayName
            let safeName = rawName.replacingOccurrences(of: "/", with: "_")
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DiaryAttachments", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let targetURL = tempDir.appendingPathComponent(safeName)
            try data.write(to: targetURL, options: .atomic)
            downloadedPreviewURL = targetURL
        } catch {
            haptics.trigger(.warning)
            attachmentError = error.localizedDescription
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
        globalBannerError = "Сессия истекла. Войдите снова."
    }

    private static func pickCurrentPeriod(from periods: [PeriodItemDTO], today: CalendarDay = .today) -> PeriodItemDTO? {
        if let active = periods.first(where: { p in
            guard let s = p.startDay, let e = p.endDay else { return false }
            return today >= s && today <= e
        }) {
            return active
        }
        let sorted = periods.sorted { ($0.endDay ?? .today) > ($1.endDay ?? .today) }
        return sorted.first(where: { ($0.endDay ?? .today) <= today }) ?? periods.last
    }

    private func mergeLessonArrays(existing: [HomeworkLessonDTO], incoming: [HomeworkLessonDTO]) -> [HomeworkLessonDTO] {
        var map: [String: HomeworkLessonDTO] = [:]
        func key(_ item: HomeworkLessonDTO) -> String {
            if let id = item.identity?.id { return "id:\(id)" }
            return "\(item.datetimeFrom ?? "")|\(item.subjectId ?? 0)|\(item.number ?? 0)"
        }
        for item in existing { map[key(item)] = item }
        for item in incoming { map[key(item)] = item }
        return Array(map.values)
    }
}
