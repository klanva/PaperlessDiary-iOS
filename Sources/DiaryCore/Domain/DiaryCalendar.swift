import Foundation

/// A single date-specific projection shared by the diary, planner, bell schedule and widgets.
public struct DiaryCalendar: Sendable {
    public let schedule: LessonScheduleIndex
    public let sections: [HomeworkDaySection]
    public let days: [CalendarDay: HomeworkDaySection]
    public let plan: [CalendarDay: PlannerDaySummary]

    public init(lessons: [HomeworkLessonDTO], timetable: [TimetableItem], periods: [PeriodItemDTO],
                range: ClosedRange<CalendarDay>, educationId: Int, transfer: Bool) {
        let index = HomeworkTransferEngine.buildLessonIndex(lessons: lessons, timetable: timetable, periods: periods)
        let sections = HomeworkTransferEngine.buildDiaryDays(lessons: lessons, index: index,
            startDate: range.lowerBound, endDate: range.upperBound, transferToNextLesson: transfer)
        let summaries = PlannerEngine.buildPlannerDays(sections: sections, educationId: educationId,
            completedKeys: [], behavior: .strike)
        self.schedule = index
        self.sections = sections
        self.days = Dictionary(uniqueKeysWithValues: sections.map { ($0.date, $0) })
        self.plan = Dictionary(uniqueKeysWithValues: summaries.map { ($0.date, $0) })
    }

    public func summary(on date: CalendarDay, completed: Set<String>) -> PlannerDaySummary? {
        plan[date]?.marking(completed)
    }

    /// A completed response replaces its interval, including removed and moved lessons.
    public static func replacing(_ range: ClosedRange<CalendarDay>, in cached: [HomeworkLessonDTO],
                                 with incoming: [HomeworkLessonDTO]) -> [HomeworkLessonDTO] {
        var results: [String: HomeworkLessonDTO] = [:]
        let retained = cached.filter { lesson in
            guard let day = CalendarDay.parse(lesson.datetimeFrom) else { return false }
            return !range.contains(day)
        }
        for lesson in retained + incoming {
            guard CalendarDay.parse(lesson.datetimeFrom) != nil else { continue }
            let key: String
            if let id = lesson.identity?.id, id > 0 { key = "id:\(id)" }
            else { key = "\(lesson.datetimeFrom ?? "")|\(lesson.subjectId ?? 0)|\(lesson.subjectName ?? "")|\(lesson.number ?? 0)" }
            results[key] = lesson
        }
        return results.values.sorted { ($0.datetimeFrom ?? "", $0.subjectName ?? "") < ($1.datetimeFrom ?? "", $1.subjectName ?? "") }
    }
}
