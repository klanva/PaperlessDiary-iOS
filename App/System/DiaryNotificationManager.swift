import Foundation
import Observation
import DiaryCore
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

#if canImport(UserNotifications)
private final class DiaryNotificationDelegateProxy: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    var onOpen: (@MainActor @Sendable (URL) -> Void)?
    static let openHomeworkAction = "OPEN_HOMEWORK"
    static let snoozeOneHourAction = "SNOOZE_1H"
    static let openGradesAction = "OPEN_GRADES"
    static let openGatewayAction = "OPEN_GATEWAY"

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if response.actionIdentifier == Self.snoozeOneHourAction {
            let content = response.notification.request.content.mutableCopy() as? UNMutableNotificationContent ?? UNMutableNotificationContent()
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)
            let snoozeRequest = UNNotificationRequest(
                identifier: "homework-snooze-" + (userInfo["deepLink"] as? String ?? "legacy"),
                content: content,
                trigger: trigger
            )
            center.add(snoozeRequest) { _ in
                completionHandler()
            }
            return
        }

        if let link = userInfo["deepLink"] as? String, let url = URL(string: link) {
            Task { @MainActor in self.onOpen?(url) }
        }
        completionHandler()
    }
}
#endif

/// Native iOS local notification + BGAppRefresh coordinator (zero server, zero paid entitlements).
@Observable
@MainActor
public final class DiaryNotificationManager {
    public static let backgroundRefreshTaskID = "com.andrewbpc.paperlessdiary.refresh"

    public private(set) var isAuthorized = false
    public private(set) var isDenied = false
    public private(set) var authorizationLoaded = false
    public private(set) var lastBarkDeliveryError: String?
    public private(set) var lastBarkDeliveredAt: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let barkClient = BarkPushClient()
#if canImport(UserNotifications)
    @ObservationIgnored private let delegateProxy = DiaryNotificationDelegateProxy()
#endif
    @ObservationIgnored private var configured = false
    @ObservationIgnored private var reminderRevision = UUID()
    @ObservationIgnored private var deliveryScope = UUID()

    public func resetDeliveryScope() {
        reminderRevision = UUID()
        deliveryScope = UUID()
#if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
#endif
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func configure(onOpen: (@MainActor @Sendable (URL) -> Void)? = nil) {
#if canImport(UserNotifications)
        if let onOpen { delegateProxy.onOpen = onOpen }
#endif
        guard !configured else { return }
        configured = true
#if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        center.delegate = delegateProxy

        let openHw = UNNotificationAction(
            identifier: DiaryNotificationDelegateProxy.openHomeworkAction,
            title: "Открыть ДЗ",
            options: [.foreground]
        )
        let snoozeHw = UNNotificationAction(
            identifier: DiaryNotificationDelegateProxy.snoozeOneHourAction,
            title: "Напомнить через час",
            options: []
        )
        let hwCategory = UNNotificationCategory(
            identifier: DiaryNotificationCategory.homeworkReminder.rawValue,
            actions: [openHw, snoozeHw],
            intentIdentifiers: [],
            options: []
        )

        let openGrades = UNNotificationAction(
            identifier: DiaryNotificationDelegateProxy.openGradesAction,
            title: "Открыть оценки",
            options: [.foreground]
        )
        let gradeCategory = UNNotificationCategory(
            identifier: DiaryNotificationCategory.grade.rawValue,
            actions: [openGrades],
            intentIdentifiers: [],
            options: []
        )

        let openFood = UNNotificationAction(
            identifier: DiaryNotificationDelegateProxy.openGatewayAction,
            title: "Открыть проходную",
            options: [.foreground]
        )
        let gatewayCategory = UNNotificationCategory(
            identifier: DiaryNotificationCategory.gateway.rawValue,
            actions: [openFood],
            intentIdentifiers: [],
            options: []
        )

        center.setNotificationCategories([hwCategory, gradeCategory, gatewayCategory])
#endif
        Task { await refreshAuthorizationStatus() }
    }

    public func refreshAuthorizationStatus() async {
#if canImport(UserNotifications)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            isAuthorized = true
            isDenied = false
        case .denied:
            isAuthorized = false
            isDenied = true
        default:
            isAuthorized = false
            isDenied = false
        }
        authorizationLoaded = true
#endif
    }

    @discardableResult
    public func requestAuthorizationIfNeeded() async -> Bool {
#if canImport(UserNotifications)
        configure()
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            isAuthorized = true
            isDenied = false
            authorizationLoaded = true
            return true
        case .denied:
            isAuthorized = false
            isDenied = true
            authorizationLoaded = true
            return false
        default:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            await refreshAuthorizationStatus()
            return granted
        }
#else
        return false
#endif
    }

    // MARK: - Baseline State Persistence (per student educationId)

    public func loadState(for educationId: Int) -> DiaryNotificationState {
        let key = "diaryNotificationState_\(educationId)"
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(DiaryNotificationState.self, from: data) else {
            return DiaryNotificationState()
        }
        return decoded
    }

    public func saveState(_ state: DiaryNotificationState, for educationId: Int) {
        let key = "diaryNotificationState_\(educationId)"
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: key)
        }
    }

    public func clearAll(educationIds: [Int]) {
        for id in educationIds {
            defaults.removeObject(forKey: "diaryNotificationState_\(id)")
        }
        resetDeliveryScope()
#if canImport(BackgroundTasks) && !targetEnvironment(simulator)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundRefreshTaskID)
#endif
    }

    // MARK: - Delivery & Local Scheduling

    public func deliver(_ payloads: [DiaryNotificationPayload], bark: BarkConfiguration = BarkConfiguration()) async {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
        let scope = deliveryScope
        guard !payloads.isEmpty else { return }

        var localQueue: [DiaryNotificationPayload] = []
        if bark.shouldSendFromApp {
            for payload in payloads {
                guard scope == deliveryScope, !Task.isCancelled else { return }
                do {
                    try await barkClient.send(payload, config: bark)
                    lastBarkDeliveredAt = Date()
                    lastBarkDeliveryError = nil
                    if bark.deliveryMode == .barkAndLocal {
                        localQueue.append(payload)
                    }
                } catch {
                    lastBarkDeliveryError = error.localizedDescription
                    localQueue.append(payload)
                }
            }
        } else {
            localQueue = payloads
        }

        guard !localQueue.isEmpty else { return }
        await refreshAuthorizationStatus()
        guard isAuthorized else { return }
#if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        for payload in localQueue {
            guard scope == deliveryScope, !Task.isCancelled else { return }
            let content = UNMutableNotificationContent()
            content.title = payload.title
            if let subtitle = payload.subtitle, !subtitle.isEmpty {
                content.subtitle = subtitle
            }
            content.body = payload.body
            content.sound = .default
            content.threadIdentifier = payload.threadIdentifier
            content.categoryIdentifier = payload.category.rawValue
            content.userInfo = ["deepLink": payload.deepLink]
            content.interruptionLevel = .active

            let request = UNNotificationRequest(identifier: payload.id, content: content, trigger: nil)
            try? await center.add(request)
        }
#endif
    }

    public func syncHomeworkReminder(
        summary: PlannerDaySummary?,
        preparationDay: CalendarDay,
        today: CalendarDay,
        enabled: Bool,
        reminderMinutes: Int
    ) async {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil { return }
#endif
#if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        let revision = UUID()
        reminderRevision = revision
        let pending = await center.pendingNotificationRequests()
        guard revision == reminderRevision else { return }
        let scheduled = enabled ? DiaryNotificationEngine.buildHomeworkReminder(
            summary: summary, preparationDay: preparationDay, today: today,
            reminderMinutes: reminderMinutes, now: Date()
        ) : nil
        let validLink = enabled && (summary?.remainingCount ?? 0) > 0
            ? "paperlessdiary://diary?date=\(preparationDay.isoString)" : nil
        let obsolete = pending.filter { request in
            if request.identifier.hasPrefix("homework-snooze-") {
                return validLink == nil || request.content.userInfo["deepLink"] as? String != validLink
            }
            return request.identifier.hasPrefix("homework-digest-") && request.identifier != scheduled?.payload.id
        }
        center.removePendingNotificationRequests(withIdentifiers: obsolete.map(\.identifier))
        guard let scheduled else { return }
        await refreshAuthorizationStatus()
        guard revision == reminderRevision, isAuthorized else { return }

        try? await center.add(HomeworkReminderDelivery.request(for: scheduled))
#endif
    }

    @discardableResult
    public func sendTestBarkNotification(config: BarkConfiguration) async -> Result<Void, BarkPushError> {
        do {
            try await barkClient.sendTest(config: config)
            lastBarkDeliveredAt = Date()
            lastBarkDeliveryError = nil
            return .success(())
        } catch let err as BarkPushError {
            lastBarkDeliveryError = err.localizedDescription
            return .failure(err)
        } catch {
            let wrapped = BarkPushError.transport(error.localizedDescription)
            lastBarkDeliveryError = wrapped.localizedDescription
            return .failure(wrapped)
        }
    }

    @discardableResult
    public func sendTestNotification() async -> Bool {
        let granted = await requestAuthorizationIfNeeded()
        guard granted else { return false }
#if canImport(UserNotifications)
        let content = UNMutableNotificationContent()
        content.title = "Проверка уведомлений"
        content.subtitle = "Пример · Алгебра"
        content.body = "Оценка 5 · Контрольная работа (×1,5) · средний 4,50 → 4,62 (+0,12)"
        content.sound = .default
        content.threadIdentifier = "diary.grades"
        content.categoryIdentifier = DiaryNotificationCategory.grade.rawValue
        content.userInfo = ["deepLink": "paperlessdiary://grades"]
        content.interruptionLevel = .active

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        let request = UNNotificationRequest(identifier: "diary-test-\(UUID().uuidString)", content: content, trigger: trigger)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch { return false }
#else
        return false
#endif
    }

    public func scheduleNextBackgroundRefresh(enabled: Bool, extraSchoolDays: Set<CalendarDay>) {
#if canImport(BackgroundTasks) && !targetEnvironment(simulator)
        let scheduler = BGTaskScheduler.shared
        guard enabled else {
            scheduler.cancel(taskRequestWithIdentifier: Self.backgroundRefreshTaskID)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshTaskID)
        request.earliestBeginDate = DiaryNotificationEngine.nextBackgroundRefreshDate(from: Date(), extraSchoolDays: extraSchoolDays)
        try? scheduler.submit(request)
#endif
    }
}
