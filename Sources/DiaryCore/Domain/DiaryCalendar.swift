import Foundation

/// A single date-specific projection shared by the diary, planner, bell schedule and widgets.
public struct DiaryCalendar: Sendable {
    public let schedule: LessonScheduleIndex
    public let sections: [HomeworkDaySection]
    public let days: [CalendarDay: HomeworkDaySection]
    public let plan: [CalendarDay: PlannerDaySummary]
    private let nextSchoolDays: [CalendarDay: CalendarDay]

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
        var next: CalendarDay?
        var following: [CalendarDay: CalendarDay] = [:]
        for section in sections.reversed() {
            following[section.date] = next
            if !section.items.isEmpty { next = section.date }
        }
        self.nextSchoolDays = following
    }

    public func preparationDay(after day: CalendarDay) -> CalendarDay {
        if let next = nextSchoolDays[day] { return next }
        if days[day] == nil, let section = sections.first(where: { $0.date > day && !$0.items.isEmpty }) {
            return section.date
        }
        // A holiday can extend past the downloaded range. Jump over the entire break,
        // then use the known weekday pattern instead of pointing the widget into it.
        var candidate = day.addingDays(1)
        var fallback: CalendarDay?
        var checked = 0
        while checked < 7 {
            if let holiday = schedule.holidays.first(where: { $0.contains(candidate) }) {
                candidate = holiday.upperBound.addingDays(1)
                continue
            }
            if !schedule.slots(on: candidate).isEmpty { return candidate }
            if fallback == nil, candidate.isoWeekday <= 5 { fallback = candidate }
            checked += 1
            candidate = candidate.addingDays(1)
        }
        return fallback ?? candidate
    }

    /// Consume each exact legacy key once, preserving completions outside the loaded date range.
    /// Keeping both keys would silently re-check a task after the user unchecks it.
    public func migratingCompletions(_ completed: Set<String>) -> Set<String> {
        guard completed.contains(where: { !$0.hasPrefix("issued-") }) else { return completed }
        var migrated = completed
        for day in plan.values {
            for task in day.tasks {
                guard let legacy = task.legacyDueKey, migrated.remove(legacy) != nil else { continue }
                migrated.insert(task.id)
            }
        }
        return migrated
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
