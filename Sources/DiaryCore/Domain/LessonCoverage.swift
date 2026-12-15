import Foundation

/// A successful empty answer is meaningful. Neither extrapolated timetable rows nor
/// an unrelated cached lesson prove that the portal returned a specific day.
public struct LessonCoverage: Codable, Equatable, Sendable {
    private var ranges: [ClosedRange<CalendarDay>] = []

    public init() {}

    public var isEmpty: Bool { ranges.isEmpty }

    public func contains(_ day: CalendarDay) -> Bool {
        ranges.contains { $0.contains(day) }
    }

    /// Keep disjoint intervals separate. A background refresh after the holidays
    /// should not turn an unsynced month into a month of days off.
    public mutating func record(_ range: ClosedRange<CalendarDay>) {
        var merged: [ClosedRange<CalendarDay>] = []
        for candidate in (ranges + [range]).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, candidate.lowerBound <= last.upperBound.addingDays(1) {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, candidate.upperBound)
            } else {
                merged.append(candidate)
            }
        }
        ranges = merged
    }

    public enum Availability: Equatable, Sendable {
        case missing, partial, complete
    }

    /// Allow a timetable to be read even when the homework request failed. Show
    /// a genuine empty state only when the entire displayed interval was loaded.
    public func availability(for dates: [CalendarDay], in calendar: DiaryCalendar?) -> Availability {
        guard let calendar, !dates.isEmpty else { return .missing }
        if dates.allSatisfy({ calendar.days[$0] != nil && contains($0) }) { return .complete }
        return dates.contains(where: { calendar.days[$0]?.items.isEmpty == false }) ? .partial : .missing
    }
}
