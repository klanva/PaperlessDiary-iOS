import Foundation
import AppIntents
import DiaryCore
#if canImport(WidgetKit)
import WidgetKit
#endif

public struct ToggleHomeworkWidgetIntent: AppIntent {
    public static var title: LocalizedStringResource = "Отметить ДЗ выполненным"
    public static var description = IntentDescription("Переключает статус выполнения домашнего задания прямо с экрана «Домой».")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Идентификатор задания")
    public var taskId: String

    public init() {
        self.taskId = ""
    }

    public init(taskId: String) {
        self.taskId = taskId
    }

    public func perform() async throws -> some IntentResult {
        guard !taskId.isEmpty else { return .result() }
        guard let snapshot = SharedDiarySnapshotStore.toggleTaskCompletion(taskId: taskId) else { return .result() }
        await HomeworkReminderDelivery.syncWidgetChange(snapshot)
#if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: "HomeworkWidget")
#endif
        return .result()
    }
}

public struct OpenPlannerControlIntent: AppIntent {
    public static var title: LocalizedStringResource = "Открыть задания"
    public static var description = IntentDescription("Открывает задания на следующий учебный день.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        SharedDiarySnapshotStore.savePendingRoute("paperlessdiary://planner")
        return .result()
    }
}

public struct OpenScheduleControlIntent: AppIntent {
    public static var title: LocalizedStringResource = "Открыть расписание"
    public static var description = IntentDescription("Открывает расписание уроков на сегодня.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        SharedDiarySnapshotStore.savePendingRoute("paperlessdiary://schedule")
        return .result()
    }
}

public struct ToggleLiveLessonControlIntent: AppIntent {
    public static var title: LocalizedStringResource = "Живой урок на экране блокировки"
    public static var description = IntentDescription("Запускает или останавливает живой таймер урока на экране блокировки.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        SharedDiarySnapshotStore.savePendingRoute("paperlessdiary://live-activity/toggle")
        return .result()
    }
}
