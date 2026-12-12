import Foundation
import Combine
import DiaryCore
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
public final class LessonLiveActivityController: ObservableObject {
    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var lastStatusMessage: String?

    public init() {
        syncStatus()
    }

    public func syncStatus() {
#if canImport(ActivityKit)
        isActive = !Activity<LessonLiveActivityAttributes>.activities.isEmpty
#else
        isActive = false
#endif
    }

    public func toggle(snapshot: SharedDiarySnapshot?) async {
#if canImport(ActivityKit)
        if !Activity<LessonLiveActivityAttributes>.activities.isEmpty {
            await endAll()
            lastStatusMessage = "Живой урок остановлен"
            return
        }
        guard let snapshot else {
            lastStatusMessage = "Сначала дождитесь загрузки расписания"
            return
        }
        await startOrUpdate(snapshot: snapshot)
#else
        lastStatusMessage = "Живой урок недоступен на этой платформе"
#endif
    }

    public func startOrUpdate(snapshot: SharedDiarySnapshot) async {
#if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastStatusMessage = "Разрешите «Эфир активности» в Настройках"
            return
        }

        let live = SharedDiarySnapshotStore.computeLiveLesson(from: snapshot.todayLessons)
        guard live.phase != .finished, let targetLesson = live.lesson else {
            await endAll()
            lastStatusMessage = "На сегодня уроки уже закончились"
            return
        }

        let now = Date()
        let start = live.startDate ?? now
        let end = max(start.addingTimeInterval(60), live.endDate ?? now.addingTimeInterval(2700))

        let state = LessonLiveActivityAttributes.ContentState(
            subjectName: targetLesson.subjectName,
            lessonNumber: targetLesson.number,
            isBreak: live.phase == .upcoming,
            nextSubjectName: live.phase == .upcoming ? targetLesson.subjectName : live.nextLesson?.subjectName,
            startTime: start,
            endTime: end,
            remainingHomeworkCount: snapshot.tomorrowRemainingCount
        )

        let existing = Activity<LessonLiveActivityAttributes>.activities
        if let active = existing.first {
            await active.update(ActivityContent(state: state, staleDate: end))
            isActive = true
            lastStatusMessage = live.phase == .upcoming
                ? "Скоро \(targetLesson.subjectName)"
                : "Идёт \(targetLesson.subjectName)"
            return
        }

        let attrs = LessonLiveActivityAttributes(
            studentName: snapshot.studentName,
            dayTitle: CalendarDay.today.ruShortDateTitle
        )
        do {
            _ = try Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: end),
                pushType: nil
            )
            isActive = true
            lastStatusMessage = "Живой урок на экране блокировки запущен"
        } catch {
            lastStatusMessage = "Не удалось запустить живой урок: \(error.localizedDescription)"
        }
#endif
    }

    public func syncActiveIfRunning(snapshot: SharedDiarySnapshot) async {
#if canImport(ActivityKit)
        guard !Activity<LessonLiveActivityAttributes>.activities.isEmpty else {
            isActive = false
            return
        }
        await startOrUpdate(snapshot: snapshot)
#endif
    }

    public func endAll() async {
#if canImport(ActivityKit)
        for activity in Activity<LessonLiveActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        isActive = false
#endif
    }
}
