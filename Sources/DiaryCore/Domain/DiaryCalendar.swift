import Foundation

/// A single date-specific projection shared by the diary, planner, bell schedule and widgets.
public struct DiaryCalendar: Sendable {
    public let schedule: LessonScheduleIndex
    public let coverage: LessonCoverage
    public let sections: [HomeworkDaySection]
    public let days: [CalendarDay: HomeworkDaySection]
    public let plan: [CalendarDay: PlannerDaySummary]
    private let nextSchoolDays: [CalendarDay: CalendarDay]

    public init(lessons: [HomeworkLessonDTO], timetable: [TimetableItem], periods: [PeriodItemDTO],
                range: ClosedRange<CalendarDay>, educationId: Int, transfer: Bool,
                coverage: LessonCoverage? = nil) {
        if let coverage {
            self.coverage = coverage
        } else {
            var full = LessonCoverage()
            full.record(range)
            self.coverage = full
        }
        let index = HomeworkTransferEngine.buildLessonIndex(lessons: lessons, timetable: timetable, periods: periods)
        // Project one extra school day for the widget, even across a long holiday.
        // Leave the displayed interval alone so navigating there still requests a fresh week.
        let preview = index.nextSchoolDay(after: range.upperBound)
        let projected = HomeworkTransferEngine.buildDiaryDays(lessons: lessons, index: index,
            startDate: range.lowerBound, endDate: range.upperBound, transferToNextLesson: transfer, previewDate: preview)
        let sections = projected.filter { $0.date <= range.upperBound }
        let summaries = PlannerEngine.buildPlannerDays(sections: projected, educationId: educationId,
            completedKeys: [], behavior: .strike)
        self.schedule = index
        self.sections = sections
        self.days = Dictionary(uniqueKeysWithValues: sections.map { ($0.date, $0) })
        self.plan = Dictionary(uniqueKeysWithValues: summaries.map { ($0.date, $0) })
        var next: CalendarDay? = preview
        var following: [CalendarDay: CalendarDay] = [:]
        for section in sections.reversed() {
            following[section.date] = next
            if !index.slots(on: section.date).isEmpty { next = section.date }
        }
        self.nextSchoolDays = following
    }

    public func preparationDay(after day: CalendarDay) -> CalendarDay {
        if let next = nextSchoolDays[day] { return next }
        if days[day] == nil, let section = sections.first(where: { $0.date > day && !$0.items.isEmpty }) {
            return section.date
        }
        return schedule.nextSchoolDay(after: day)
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

    /// Keep a full lookback for issued tasks and overlap the previous interval on expansion.
    /// A vacation at either boundary must not hide the last or the first teaching week.
    public static func lessonQuery(for range: ClosedRange<CalendarDay>,
                                   extending previous: ClosedRange<CalendarDay>? = nil,
                                   periods: [PeriodItemDTO]) -> ClosedRange<CalendarDay> {
        var first = range.lowerBound, last = range.upperBound
        if let previous {
            if first == previous.lowerBound && last > previous.upperBound {
                first = previous.upperBound
            } else if last == previous.upperBound && first < previous.lowerBound {
                last = previous.lowerBound
            }
        }
        var start = first.addingDays(-HomeworkTransferEngine.maxFallbackDays)
        var end = last.addingDays(7)
        let breaks = periods.compactMap { period -> ClosedRange<CalendarDay>? in
            guard period.isVacation, let a = period.startDay, let b = period.endDay, a <= b else { return nil }
            return a...b
        }
        while let gap = breaks.first(where: { $0.contains(start) }) {
            start = gap.lowerBound.addingDays(-7)
        }
        while let gap = breaks.first(where: { $0.contains(end) }) {
            end = gap.upperBound.addingDays(7)
        }
        return start...end
    }

    /// A completed response replaces its interval, including removed and moved lessons.
    public static func replacing(_ range: ClosedRange<CalendarDay>, in cached: [HomeworkLessonDTO],
                                 with incoming: [HomeworkLessonDTO]) -> [HomeworkLessonDTO] {
        var results: [String: HomeworkLessonDTO] = [:]
        let retained = cached.filter { lesson in
            guard let day = DiaryDates.schoolDay(lesson.datetimeFrom) else { return false }
            return !range.contains(day)
        }
        for lesson in retained + incoming {
            guard DiaryDates.schoolDay(lesson.datetimeFrom) != nil else { continue }
            let key: String
            if let id = lesson.identity?.id, id > 0 { key = "id:\(id)" }
            else { key = "\(lesson.datetimeFrom ?? "")|\(lesson.subjectId ?? 0)|\(lesson.subjectName ?? "")|\(lesson.number ?? 0)" }
            results[key] = lesson
        }
        return results.values.sorted { ($0.datetimeFrom ?? "", $0.subjectName ?? "") < ($1.datetimeFrom ?? "", $1.subjectName ?? "") }
    }
}
