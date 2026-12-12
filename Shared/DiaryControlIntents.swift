import Foundation
import AppIntents
import DiaryCore

public struct OpenPlannerControlIntent: AppIntent {
    public static var title: LocalizedStringResource = "Открыть план ДЗ"
    public static var description = IntentDescription("Открывает план домашнего задания в Петербургском Дневнике.")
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
