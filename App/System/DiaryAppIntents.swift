import Foundation
import AppIntents
import DiaryCore

public struct TomorrowHomeworkIntent: AppIntent {
    public static var title: LocalizedStringResource = "Озвучить задания"
    public static var description = IntentDescription("Показывает и озвучивает оставшиеся задания на следующий учебный день.")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = SharedDiarySnapshotStore.load()?.forDay() else {
            return .result(dialog: "Откройте приложение Дневник один раз, чтобы загрузить домашние задания.")
        }

        guard snapshot.homeworkAvailable else {
            return .result(dialog: "Откройте Дневник, чтобы обновить задания на \(snapshot.tomorrowTitle).")
        }
        if snapshot.tomorrowTotalCount == 0 {
            return .result(dialog: "На \(snapshot.tomorrowTitle) заданий пока нет.")
        }

        let active = snapshot.tomorrowTasks.filter { !$0.isCompleted }
        if snapshot.tomorrowRemainingCount == 0 {
            return .result(dialog: "На \(snapshot.tomorrowTitle) всё выполнено.")
        }

        let preview = active.prefix(4).map { "\($0.subject): \($0.text)" }.joined(separator: ". ")
        return .result(dialog: "На \(snapshot.tomorrowTitle) осталось \(snapshot.tomorrowRemainingCount) из \(snapshot.tomorrowTotalCount). \(preview)")
    }
}

public struct CurrentLessonIntent: AppIntent {
    public static var title: LocalizedStringResource = "Какой сейчас урок"
    public static var description = IntentDescription("Подсказывает текущий или ближайший урок и сколько минут осталось.")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = SharedDiarySnapshotStore.load()?.forDay() else {
            return .result(dialog: "Расписание ещё не синхронизировано. Откройте Дневник.")
        }

        let live = SharedDiarySnapshotStore.computeLiveLesson(from: snapshot.todayLessons)
        switch live.phase {
        case .inProgress:
            guard let lesson = live.lesson else {
                return .result(dialog: "Сейчас идёт урок.")
            }
            let mins = max(1, Int((live.endDate?.timeIntervalSinceNow ?? 60) / 60))
            let nextText = live.nextLesson.map { ", дальше \($0.subjectName)" } ?? ""
            return .result(dialog: "Сейчас \(lesson.number) урок: \(lesson.subjectName). До звонка \(mins) мин\(nextText).")
        case .upcoming:
            guard let lesson = live.lesson else {
                return .result(dialog: "Скоро следующий урок.")
            }
            let mins = max(1, Int((live.endDate?.timeIntervalSinceNow ?? 60) / 60))
            if !live.showsAccessory {
                return .result(dialog: "Следующий урок в \(lesson.startTimeLabel) — \(lesson.subjectName).")
            }
            return .result(dialog: "Через \(mins) мин начнётся \(lesson.subjectName).")
        case .finished:
            if snapshot.todayLessons.isEmpty {
                return .result(dialog: "Сегодня уроков нет.")
            }
            return .result(dialog: "На сегодня уроки закончились.")
        }
    }
}

public struct AverageGradeIntent: AppIntent {
    public static var title: LocalizedStringResource = "Средний балл"
    public static var description = IntentDescription("Сообщает общий средний балл и ключевые предметы.")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = SharedDiarySnapshotStore.load(),
              let overall = snapshot.overallAverageText else {
            return .result(dialog: "Оценки ещё не загружены. Откройте вкладку «Оценки» в Дневнике.")
        }

        let thresholds = GradeThresholds(cutoff: snapshot.gradeCutoff)
        let topList = snapshot.topSubjectAverages
            .sorted { $0.key < $1.key }
            .prefix(4)
            .map { "\($0.key) \(thresholds.averageLabel($0.value))" }
            .joined(separator: ", ")

        if topList.isEmpty {
            return .result(dialog: "Общий средний балл: \(overall).")
        }
        return .result(dialog: "Общий средний балл: \(overall). По предметам: \(topList).")
    }
}

public struct DiaryAppShortcuts: AppShortcutsProvider {
    public static var shortcutTileColor: ShortcutTileColor = .navy

    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TomorrowHomeworkIntent(),
            phrases: [
                "Что задано на завтра в \(.applicationName)",
                "Домашка на завтра в \(.applicationName)"
            ],
            shortTitle: "Озвучить задания",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: CurrentLessonIntent(),
            phrases: [
                "Какой сейчас урок в \(.applicationName)",
                "Когда звонок в \(.applicationName)"
            ],
            shortTitle: "Текущий урок",
            systemImageName: "clock"
        )
        AppShortcut(
            intent: AverageGradeIntent(),
            phrases: [
                "Мой средний балл в \(.applicationName)",
                "Какие оценки в \(.applicationName)"
            ],
            shortTitle: "Средний балл",
            systemImageName: "chart.bar.xaxis"
        )
        AppShortcut(
            intent: OpenPlannerControlIntent(),
            phrases: [
                "Открой задания в \(.applicationName)"
            ],
            shortTitle: "Открыть задания",
            systemImageName: "checkmark.circle"
        )
    }
}
