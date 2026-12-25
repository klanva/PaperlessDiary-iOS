import Foundation

public struct HomeworkDayCard: Identifiable, Hashable, Sendable {
    public var id: String { "\(subjectId ?? 0)|\(normalizedSubject)|\(order)" }
    public let subject: String
    public let subjectId: Int?
    public let normalizedSubject: String
    public let tasks: [HomeworkTaskDTO]
    public let estimates: [LessonEstimateDTO]
    public let lessonTopic: String?
    public let order: Int
    public let issuedDate: CalendarDay?
    /// Index-aligned with tasks, even if several missed lessons contribute to one deadline.
    public let sourceDates: [CalendarDay]
    public let isPlaceholder: Bool

    public init(
        subject: String,
        subjectId: Int? = nil,
        tasks: [HomeworkTaskDTO],
        estimates: [LessonEstimateDTO] = [],
        lessonTopic: String? = nil,
        order: Int,
        issuedDate: CalendarDay?,
        isPlaceholder: Bool = false,
        sourceDates: [CalendarDay] = []
    ) {
        self.subject = subject
        self.subjectId = subjectId
        self.normalizedSubject = HomeworkTransferEngine.normalizeName(subject)
        self.tasks = tasks
        self.estimates = estimates
        self.lessonTopic = lessonTopic
        self.order = order
        self.issuedDate = issuedDate
        self.sourceDates = sourceDates
        self.isPlaceholder = isPlaceholder
    }
}

public struct HomeworkDaySection: Identifiable, Hashable, Sendable {
    public var id: String { date.isoString }
    public let date: CalendarDay
    public var items: [HomeworkDayCard]

    public init(date: CalendarDay, items: [HomeworkDayCard]) {
        self.date = date
        self.items = items
    }
}

public enum HomeworkChangeKind: String, Codable, Hashable, Sendable {
    case added
    case updated
    case removed
}

public struct HomeworkChangeEvent: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let dueDate: CalendarDay
    public let issuedDate: CalendarDay?
    public let subject: String
    public let kind: HomeworkChangeKind
    public let taskText: String
    public let previousTaskText: String?
    public let attachmentCount: Int

    public init(
        id: String,
        dueDate: CalendarDay,
        issuedDate: CalendarDay? = nil,
        subject: String,
        kind: HomeworkChangeKind,
        taskText: String,
        previousTaskText: String? = nil,
        attachmentCount: Int = 0
    ) {
        self.id = id
        self.dueDate = dueDate
        self.issuedDate = issuedDate
        self.subject = subject
        self.kind = kind
        self.taskText = taskText
        self.previousTaskText = previousTaskText
        self.attachmentCount = attachmentCount
    }
}

public struct ScheduleSlot: Hashable, Sendable {
    public let subjectId: Int
    public let subjectName: String
    public let normName: String
    public let number: Int
    public let startMinutes: Int
    public let endMinutes: Int
    public let startTimeLabel: String?
    public let endTimeLabel: String?

    public var effectiveEnd: Int { endMinutes > startMinutes ? endMinutes : startMinutes + 45 }

    public init(
        subjectId: Int,
        subjectName: String,
        number: Int,
        startMinutes: Int,
        endMinutes: Int = 0,
        startTimeLabel: String? = nil,
        endTimeLabel: String? = nil
    ) {
        self.subjectId = subjectId
        self.subjectName = subjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.normName = HomeworkTransferEngine.normalizeName(self.subjectName)
        self.number = number
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
        self.startTimeLabel = startTimeLabel
        self.endTimeLabel = endTimeLabel
    }
}

public struct TargetLessonResolution: Equatable, Sendable {
    public let date: CalendarDay
    public let lessonNumber: Int

    public init(date: CalendarDay, lessonNumber: Int) {
        self.date = date
        self.lessonNumber = lessonNumber
    }
}

public struct LessonScheduleIndex: Sendable {
    public var bySubjectId: [Int: [CalendarDay: Int]] = [:]
    public var bySubjectName: [String: [CalendarDay: Int]] = [:]
    public var realDatesWithLessons: Set<CalendarDay> = []
    public var realSlotsByDate: [CalendarDay: [ScheduleSlot]] = [:]
    public var effectiveWeekly: [[ScheduleSlot]] = Array(repeating: [], count: 7)
    public var timetableByDate: [CalendarDay: [ScheduleSlot]] = [:]
    public var holidays: [ClosedRange<CalendarDay>] = []
    public var minRealDate: CalendarDay?
    public var maxRealDate: CalendarDay?

    public init() {}

    /// One-off published lessons can override a break. Do not lose them when
    /// jumping over a holiday that is longer than the ordinary lookup window.
    func skippingVacation(from day: CalendarDay) -> CalendarDay {
        var next = day
        while let vacation = holidays.first(where: { $0.contains(next) }) {
            if let special = realDatesWithLessons.filter({ next <= $0 && $0 <= vacation.upperBound }).min() {
                return special
            }
            next = vacation.upperBound.addingDays(1)
        }
        return next
    }

    /// Use the same fallback in the app, widgets and homework transfer.
    func nextSchoolDay(after day: CalendarDay) -> CalendarDay {
        var candidate = day.addingDays(1)
        var weekday: CalendarDay?
        for _ in 0..<7 {
            candidate = skippingVacation(from: candidate)
            if !slots(on: candidate).isEmpty { return candidate }
            if weekday == nil, candidate.isoWeekday <= 5 { weekday = candidate }
            candidate = candidate.addingDays(1)
        }
        return weekday ?? candidate
    }

    public func slots(on day: CalendarDay) -> [ScheduleSlot] {
        if let actual = realSlotsByDate[day] { return actual }
        if holidays.contains(where: { $0.contains(day) }) { return [] }
        return timetableByDate[day] ?? effectiveWeekly[day.isoWeekday - 1]
    }
}

public struct FormattedHomeworkSegment: Equatable, Sendable {
    public let text: String
    public let url: URL?

    public init(text: String, url: URL? = nil) {
        self.text = text
        self.url = url
    }
}

/// Handles Russian glue-URL quirks ("по ссылкеhttps://...") and keeps full URLs for copy/open.
public enum HomeworkTextFormatter {
    private static let urlRegex = try? NSRegularExpression(pattern: "https?://[^\\s<>\"'\\)\\]]+", options: [.caseInsensitive])
    private static let gluedRegex = try? NSRegularExpression(pattern: "([\\p{L}\\p{N},.:;!?\\)])(https?://)", options: [.caseInsensitive])

    /// Inserts missing spaces before glued `http://`/`https://` links without mangling normal prose.
    public static func fixGluedURLs(_ raw: String) -> String {
        guard let rx = gluedRegex, raw.localizedCaseInsensitiveContains("http") else {
            return raw
        }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        return rx.stringByReplacingMatches(in: raw, options: [], range: range, withTemplate: "$1 $2")
    }

    public static func extractURLs(from raw: String) -> [URL] {
        let fixed = fixGluedURLs(raw)
        guard let rx = urlRegex else { return [] }
        let range = NSRange(fixed.startIndex..<fixed.endIndex, in: fixed)
        var seen = Set<URL>()
        return rx.matches(in: fixed, options: [], range: range).compactMap { m in
            guard let r = Range(m.range, in: fixed) else { return nil }
            let trimmed = String(fixed[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
            guard let url = URL(string: trimmed), seen.insert(url).inserted else { return nil }
            return url
        }
    }

    /// Links already have separate, tappable controls. Only remove links that can
    /// actually be opened. Keep the unmodified text for copy, sharing and task IDs.
    public static func bodyBesideResources(_ raw: String) -> String {
        let fixed = fixGluedURLs(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard fixed != HomeworkTransferEngine.noDataText else { return "" }
        guard let rx = urlRegex, fixed.localizedCaseInsensitiveContains("http") else { return fixed }
        let matches = rx.matches(in: fixed, range: NSRange(fixed.startIndex..., in: fixed))
        var result = fixed
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result),
                  !extractURLs(from: String(result[range])).isEmpty else { continue }
            result.removeSubrange(range)
        }
        let lines = result.components(separatedBy: .newlines).map {
            $0.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        let body = lines.filter { !$0.isEmpty }.joined(separator: "\n")
        return body.allSatisfy { $0.isPunctuation || $0.isWhitespace } ? "" : body
    }

    /// Produces readable UI string with `https://`/`http://` stripped visually while keeping full URLs via `extractURLs`.
    public static func displayText(from raw: String) -> String {
        let fixed = fixGluedURLs(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let rx = urlRegex else { return fixed }
        let range = NSRange(fixed.startIndex..<fixed.endIndex, in: fixed)
        let matches = rx.matches(in: fixed, options: [], range: range)
        guard !matches.isEmpty else { return fixed }

        var result = fixed
        for match in matches.reversed() {
            guard let swiftRange = Range(match.range, in: result) else { continue }
            var link = String(result[swiftRange])
            if link.lowercased().hasPrefix("https://") {
                link.removeFirst("https://".count)
            } else if link.lowercased().hasPrefix("http://") {
                link.removeFirst("http://".count)
            }
            result.replaceSubrange(swiftRange, with: link)
        }
        return result
    }

    public static func copyableText(for card: HomeworkDayCard) -> String {
        var lines: [String] = ["\(card.subject)"]
        for task in card.tasks {
            let text = fixGluedURLs(task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            if !text.isEmpty && text != HomeworkTransferEngine.noDataText {
                lines.append("• \(text)")
            }
            if let files = task.files, !files.isEmpty {
                let names = files.map(\.displayName).joined(separator: ", ")
                lines.append("  Вложения: \(names)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Clean Swift port of `HomeworkTransferFix`:
/// deduplicates timetable grids, transfers homework to next real or scheduled lesson, and fills empty days cleanly.
public enum HomeworkTransferEngine {
    public static let noDataText = "Нет данных"
    public static let maxFallbackDays = 42 // Includes the winter break and the first school week.

    private struct ScheduleCandidate {
        let representative: TimetableItem
        let subjectId: Int
        let normName: String
        let number: Int
        let priority: Int
        let startMinutes: Int
        let durationMinutes: Int
        var count: Int
    }

    private struct LessonKey: Hashable {
        let subject: String
        let order: Int

        init(_ name: String, _ id: Int, _ number: Int) {
            let normalized = normalizeName(name)
            subject = normalized.isEmpty ? "#\(id)" : normalized
            order = number > 0 ? number : 99
        }
    }

    private struct CardAccumulator {
        let displaySubject: String
        let subjectId: Int?
        var tasks: [(task: HomeworkTaskDTO, issued: CalendarDay)] = []

        init(_ name: String, _ id: Int) {
            displaySubject = name.isEmpty ? "#\(id)" : name
            subjectId = id > 0 ? id : nil
        }
    }

    public static func currentSchoolWeekBounds(today: CalendarDay = .today) -> (monday: CalendarDay, sunday: CalendarDay) {
        let iso = today.isoWeekday // 1=Mon ... 7=Sun
        let monday = iso == 7 ? today.addingDays(1) : today.addingDays(-(iso - 1))
        let sunday = monday.addingDays(6)
        return (monday, sunday)
    }

    public static func normalizeTimetable(_ rawItems: [TimetableItem]) -> [[TimetableItem]] {
        var byDow: [[TimetableItem]] = Array(repeating: [], count: 7)
        for item in rawItems where !item.isCancelled {
            guard let day = DiaryDates.schoolDay(item.datetimeFrom) else { continue }
            let dowIdx = day.isoWeekday - 1
            if (0..<7).contains(dowIdx) {
                byDow[dowIdx].append(item)
            }
        }
        return byDow.map { deduplicateDaySchedule($0) }
    }

    private static func deduplicateDaySchedule(_ dayItems: [TimetableItem]) -> [TimetableItem] {
        guard !dayItems.isEmpty else { return [] }
        var bySlot: [Int: [String: ScheduleCandidate]] = [:]

        for item in dayItems {
            let subj = item.subjectName.trimmingCharacters(in: .whitespacesAndNewlines)
            if subj.isEmpty && item.subjectId <= 0 { continue }

            let startMin = DiaryDates.minutesOfDay(item.datetimeFrom) ?? 0
            let endMin = DiaryDates.minutesOfDay(item.datetimeTo) ?? startMin
            let dur = max(0, endMin - startMin)
            let slotKey = item.number > 0 ? item.number : (100_000 + startMin)
            let norm = normalizeName(subj)
            let sig = "\(item.subjectId > 0 ? "id:\(item.subjectId)" : "n:\(norm)")|\(startMin)|\(endMin)"

            var bucket = bySlot[slotKey] ?? [:]
            if var existing = bucket[sig] {
                existing.count += 1
                bucket[sig] = existing
            } else {
                bucket[sig] = ScheduleCandidate(
                    representative: item,
                    subjectId: item.subjectId,
                    normName: norm,
                    number: item.number,
                    priority: item.priority,
                    startMinutes: startMin,
                    durationMinutes: dur,
                    count: 1
                )
            }
            bySlot[slotKey] = bucket
        }

        var result: [TimetableItem] = []
        for slotKey in bySlot.keys.sorted() {
            guard let bucket = bySlot[slotKey] else { continue }
            var best: ScheduleCandidate?
            for cand in bucket.values {
                if let current = best {
                    if isBetterCandidate(cand, than: current) {
                        best = cand
                    }
                } else {
                    best = cand
                }
            }
            if let rep = best?.representative {
                result.append(rep)
            }
        }

        return result.sorted { lhs, rhs in
            if lhs.number != rhs.number { return lhs.number < rhs.number }
            let lm = DiaryDates.minutesOfDay(lhs.datetimeFrom) ?? 0
            let rm = DiaryDates.minutesOfDay(rhs.datetimeFrom) ?? 0
            return lm < rm
        }
    }

    private static func isBetterCandidate(_ a: ScheduleCandidate, than b: ScheduleCandidate) -> Bool {
        if a.count != b.count { return a.count > b.count }
        if a.priority != b.priority { return a.priority > b.priority }
        if a.startMinutes != b.startMinutes { return a.startMinutes > b.startMinutes }
        if a.durationMinutes != b.durationMinutes { return a.durationMinutes > b.durationMinutes }
        return a.subjectId > b.subjectId
    }

    public static func buildLessonIndex(
        lessons: [HomeworkLessonDTO],
        timetable: [TimetableItem],
        periods: [PeriodItemDTO] = []
    ) -> LessonScheduleIndex {
        var idx = LessonScheduleIndex()
        idx.holidays = periods.compactMap { period in
            guard period.isVacation, let start = period.startDay, let end = period.endDay, start <= end else { return nil }
            return start...end
        }

        let activeTimetable = timetable.filter { !$0.isCancelled }
        let dated = Dictionary(grouping: activeTimetable, by: { DiaryDates.schoolDay($0.datetimeFrom) })
        for (date, items) in dated {
            guard let date else { continue }
            let slots = deduplicateDaySchedule(items).map { item in
                let start = DiaryDates.minutesOfDay(item.datetimeFrom)
                let end = DiaryDates.minutesOfDay(item.datetimeTo)
                return ScheduleSlot(subjectId: item.subjectId, subjectName: item.subjectName, number: item.number,
                                    startMinutes: start ?? 0, endMinutes: end ?? 0,
                                    startTimeLabel: start.map(DiaryDates.timeLabel), endTimeLabel: end.map(DiaryDates.timeLabel))
            }
            if !slots.isEmpty { idx.timetableByDate[date] = slots }
        }

        for lesson in lessons where !lesson.isCancelled {
            guard let day = DiaryDates.schoolDay(lesson.datetimeFrom) else { continue }
            let subjectId = lesson.subjectId ?? 0
            let subjectName = (lesson.subjectName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !subjectName.isEmpty || subjectId > 0 else { continue }
            let number = lesson.number ?? 0
            let startMin = DiaryDates.minutesOfDay(lesson.datetimeFrom) ?? 0
            let endMin = DiaryDates.minutesOfDay(lesson.datetimeTo) ?? startMin

            idx.realDatesWithLessons.insert(day)
            if idx.minRealDate == nil || day < idx.minRealDate! { idx.minRealDate = day }
            if idx.maxRealDate == nil || day > idx.maxRealDate! { idx.maxRealDate = day }

            if subjectId > 0 {
                var map = idx.bySubjectId[subjectId] ?? [:]
                map[day] = minPositive(map[day], number)
                idx.bySubjectId[subjectId] = map
            }
            let norm = normalizeName(subjectName)
            if !norm.isEmpty {
                var map = idx.bySubjectName[norm] ?? [:]
                map[day] = minPositive(map[day], number)
                idx.bySubjectName[norm] = map
            }

            idx.realSlotsByDate[day, default: []].append(
                ScheduleSlot(
                    subjectId: subjectId,
                    subjectName: subjectName,
                    number: number,
                    startMinutes: startMin,
                    endMinutes: endMin,
                    startTimeLabel: startMin > 0 ? DiaryDates.timeLabel(startMin) : nil,
                    endTimeLabel: endMin > startMin ? DiaryDates.timeLabel(endMin) : nil
                )
            )
        }

        for (day, slots) in idx.realSlotsByDate {
            idx.realSlotsByDate[day] = sortAndDedupeSlots(slots)
        }

        // Build consensus weekly template from frequency-weighted timetable first,
        // falling back to real lessons only for weekdays with no published timetable.
        // This ensures a one-off shortened exam/holiday day never overwrites the normal week.
        let consensusTimetable = normalizeTimetable(activeTimetable)
        for dowIdx in 0..<7 {
            let slots = consensusTimetable[dowIdx].map { item in
                let start = DiaryDates.minutesOfDay(item.datetimeFrom)
                let end = DiaryDates.minutesOfDay(item.datetimeTo)
                return ScheduleSlot(
                    subjectId: item.subjectId,
                    subjectName: item.subjectName,
                    number: item.number,
                    startMinutes: start ?? 0,
                    endMinutes: end ?? 0,
                    startTimeLabel: start.map(DiaryDates.timeLabel),
                    endTimeLabel: end.map(DiaryDates.timeLabel)
                )
            }
            if !slots.isEmpty {
                idx.effectiveWeekly[dowIdx] = sortAndDedupeSlots(slots)
            }
        }
        for dowIdx in 0..<7 where idx.effectiveWeekly[dowIdx].isEmpty {
            let realForDow = idx.realDatesWithLessons.filter { $0.isoWeekday - 1 == dowIdx }.sorted()
            if let latest = realForDow.last, let slots = idx.realSlotsByDate[latest], !slots.isEmpty {
                idx.effectiveWeekly[dowIdx] = slots
            }
        }
        return idx
    }

    public static func resolveTargetLesson(
        index: LessonScheduleIndex,
        subjectId: Int,
        subjectName: String,
        issuedDate: CalendarDay
    ) -> TargetLessonResolution {
        let norm = normalizeName(subjectName)

        // Compare actual dates alongside unpublished gap weeks before jumping to a later real lesson.
        // An explicit real-lesson day (replacement/cancellation) supersedes that day's timetable.
        let actual = (index.bySubjectId[subjectId] ?? [:]).merging(index.bySubjectName[norm] ?? [:]) { id, _ in id }
        let nextActual = actual.keys.filter { $0 > issuedDate }.min()
        var probe = issuedDate.addingDays(1)
        var firstSchoolDay: CalendarDay?

        // The lookahead counts dates outside published vacations. A long break
        // does not turn a Tuesday assignment into generic homework on Monday.
        for _ in 0..<maxFallbackDays {
            probe = index.skippingVacation(from: probe)
            if let nextActual, probe >= nextActual {
                return TargetLessonResolution(date: nextActual, lessonNumber: actual[nextActual] ?? 0)
            }
            let slots = index.slots(on: probe)
            if !slots.isEmpty {
                if firstSchoolDay == nil { firstSchoolDay = probe }
                if !index.realDatesWithLessons.contains(probe),
                   let slot = slots.first(where: {
                       (subjectId > 0 && $0.subjectId == subjectId) || (!norm.isEmpty && $0.normName == norm)
                   }) {
                    return TargetLessonResolution(date: probe, lessonNumber: slot.number)
                }
            }
            probe = probe.addingDays(1)
        }
        if let nextActual {
            return TargetLessonResolution(date: nextActual, lessonNumber: actual[nextActual] ?? 0)
        }
        return TargetLessonResolution(date: firstSchoolDay ?? index.nextSchoolDay(after: issuedDate), lessonNumber: 99)
    }

    /// Builds diary day sections either transferred to the next lesson (`transferToNextLesson = true`)
    /// or grouped strictly by the lesson's issue date (`transferToNextLesson = false`).
    public static func buildDiaryDays(
        lessons: [HomeworkLessonDTO],
        timetable: [TimetableItem],
        startDate: CalendarDay,
        endDate: CalendarDay,
        transferToNextLesson: Bool
    ) -> [HomeworkDaySection] {
        let index = buildLessonIndex(lessons: lessons, timetable: timetable)
        return buildDiaryDays(lessons: lessons, index: index, startDate: startDate, endDate: endDate, transferToNextLesson: transferToNextLesson)
    }

    public static func buildDiaryDays(
        lessons: [HomeworkLessonDTO], index: LessonScheduleIndex,
        startDate: CalendarDay, endDate: CalendarDay, transferToNextLesson: Bool,
        previewDate: CalendarDay? = nil
    ) -> [HomeworkDaySection] {
        let extra = previewDate.flatMap { $0 > endDate ? $0 : nil }
        var estimates: [CalendarDay: [LessonKey: [LessonEstimateDTO]]] = [:]
        var topics: [CalendarDay: [LessonKey: String]] = [:]
        var byTargetDate: [CalendarDay: [LessonKey: CardAccumulator]] = [:]

        for lesson in lessons where !lesson.isCancelled {
            guard let issuedDate = DiaryDates.schoolDay(lesson.datetimeFrom) else { continue }
            let subjectId = lesson.subjectId ?? 0
            let subjectName = (lesson.subjectName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if subjectName.isEmpty && subjectId <= 0 { continue }

            let source = LessonKey(subjectName, subjectId, lesson.number ?? 0)
            if let values = lesson.estimates, !values.isEmpty {
                estimates[issuedDate, default: [:]][source, default: []].append(contentsOf: values)
            }
            if let topic = lesson.contentName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !topic.isEmpty,
               topic != noDataText {
                topics[issuedDate, default: [:]][source] = topic
            }
            let meaningful = extractMeaningfulTasks(lesson.tasks)
            if meaningful.isEmpty || issuedDate > (extra ?? endDate) { continue }

            let target: TargetLessonResolution
            if transferToNextLesson {
                target = resolveTargetLesson(index: index, subjectId: subjectId, subjectName: subjectName, issuedDate: issuedDate)
            } else {
                target = TargetLessonResolution(date: issuedDate, lessonNumber: lesson.number ?? 99)
            }

            guard (target.date >= startDate && target.date <= endDate) || target.date == extra else { continue }

            let slot = index.slots(on: target.date).first {
                $0.number == target.lessonNumber && ($0.normName == source.subject || (subjectId > 0 && $0.subjectId == subjectId))
            }
            let name = slot?.subjectName ?? subjectName
            let id = slot?.subjectId ?? subjectId
            let key = LessonKey(name, id, target.lessonNumber)
            var acc = byTargetDate[target.date]?[key] ?? CardAccumulator(name, id)
            acc.tasks.append(contentsOf: meaningful.map { ($0, issuedDate) })
            byTargetDate[target.date, default: [:]][key] = acc
        }

        var sections: [HomeworkDaySection] = []
        var cur = startDate
        while cur <= endDate || cur == extra {
            var dayAccs = byTargetDate[cur] ?? [:]
            for slot in index.slots(on: cur) {
                let key = LessonKey(slot.subjectName, slot.subjectId, slot.number)
                if dayAccs[key] == nil { dayAccs[key] = CardAccumulator(slot.subjectName, slot.subjectId) }
            }
            // The portal can repeat the same homework on both periods of a double lesson.
            var seen: [String: Set<String>] = [:]
            let ordered = dayAccs.sorted { ($0.key.order, $0.key.subject) < ($1.key.order, $1.key.subject) }
            let cards = ordered.map { key, acc in
                let chronologicallyOrdered = acc.tasks.enumerated().sorted { lhs, rhs in
                    if lhs.element.issued != rhs.element.issued {
                        return lhs.element.issued < rhs.element.issued
                    }
                    return lhs.offset < rhs.offset
                }.map(\.element)
                let sources = chronologicallyOrdered.filter { seen[key.subject, default: []].insert(taskSignature($0.task)).inserted }
                let dates = sources.map { $0.issued }
                return HomeworkDayCard(subject: acc.displaySubject, subjectId: acc.subjectId, tasks: sources.map { $0.task },
                    estimates: estimates[cur]?[key] ?? [], lessonTopic: topics[cur]?[key], order: key.order,
                    issuedDate: dates.max(), isPlaceholder: sources.isEmpty, sourceDates: dates)
            }
            sections.append(HomeworkDaySection(date: cur, items: cards))
            cur = cur == endDate ? (extra ?? cur.addingDays(1)) : cur.addingDays(1)
        }
        return sections
    }

    public static func extractMeaningfulTasks(_ rawTasks: [HomeworkTaskDTO]?) -> [HomeworkTaskDTO] {
        guard let rawTasks, !rawTasks.isEmpty else { return [] }
        return rawTasks.filter { task in
            let text = task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasText = !text.isEmpty && text != noDataText
            let hasFiles = !(task.files?.isEmpty ?? true)
            return hasText || hasFiles
        }
    }

    public static func sortDayCards(_ cards: [HomeworkDayCard]) -> [HomeworkDayCard] {
        cards.sorted { a, b in
            let ao = a.order > 0 ? a.order : Int.max
            let bo = b.order > 0 ? b.order : Int.max
            if ao != bo { return ao < bo }
            return a.normalizedSubject < b.normalizedSubject
        }
    }

    public static func normalizeName(_ name: String?) -> String {
        guard let name else { return "" }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
    }

    private static func sortAndDedupeSlots(_ slots: [ScheduleSlot]) -> [ScheduleSlot] {
        let sorted = slots.sorted { a, b in
            if a.number != b.number { return a.number < b.number }
            if a.startMinutes != b.startMinutes { return a.startMinutes < b.startMinutes }
            return a.normName < b.normName
        }
        var out: [ScheduleSlot] = []
        var seen: Set<String> = []
        for s in sorted {
            let key = "\(s.number)|\(s.normName)"
            if seen.insert(key).inserted {
                out.append(s)
            }
        }
        return out
    }

    private static func minPositive(_ existing: Int?, _ candidate: Int) -> Int {
        guard let existing, existing > 0 else { return candidate }
        guard candidate > 0 else { return existing }
        return min(existing, candidate)
    }

    /// Detects newly added, updated, and removed homework assignments across overlapping diary sections.
    public static func detectChanges(
        previous: [HomeworkDaySection],
        current: [HomeworkDaySection]
    ) -> [HomeworkChangeEvent] {
        guard !previous.isEmpty, !current.isEmpty else { return [] }

        struct SubjectSnapshot {
            let subject: String
            let issuedDate: CalendarDay?
            let signatures: [String]
            let displayText: String
            let attachmentCount: Int
        }

        func indexSections(_ sections: [HomeworkDaySection]) -> [CalendarDay: [String: SubjectSnapshot]] {
            var map: [CalendarDay: [String: SubjectSnapshot]] = [:]
            for section in sections {
                var bySubject: [String: (subject: String, issued: CalendarDay?, tasks: [HomeworkTaskDTO])] = [:]
                for card in section.items where !card.isPlaceholder {
                    let norm = card.normalizedSubject
                    guard !norm.isEmpty else { continue }
                    var entry = bySubject[norm] ?? (card.subject, card.issuedDate, [])
                    entry.tasks.append(contentsOf: card.tasks)
                    if let d = card.issuedDate, entry.issued == nil || d > entry.issued! {
                        entry.issued = d
                    }
                    bySubject[norm] = entry
                }
                var dayMap: [String: SubjectSnapshot] = [:]
                for (norm, entry) in bySubject {
                    var seen = Set<String>()
                    let unique = entry.tasks.filter { seen.insert(taskSignature($0)).inserted }
                    guard !unique.isEmpty else { continue }
                    let sigs = unique.map(taskSignature).sorted()
                    let text = unique.map { task -> String in
                        let raw = HomeworkTextFormatter.fixGluedURLs(
                            task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        )
                        if !raw.isEmpty && raw != noDataText { return raw }
                        let files = task.files?.map(\.displayName).joined(separator: ", ") ?? ""
                        return files.isEmpty ? "См. вложения" : "Вложения: \(files)"
                    }.joined(separator: "\n")
                    let attachCount = unique.reduce(0) { $0 + ($1.files?.count ?? 0) }
                    dayMap[norm] = SubjectSnapshot(
                        subject: entry.subject,
                        issuedDate: entry.issued,
                        signatures: sigs,
                        displayText: text,
                        attachmentCount: attachCount
                    )
                }
                map[section.date] = dayMap
            }
            return map
        }

        let prevByDay = indexSections(previous)
        let currByDay = indexSections(current)
        let overlappingDays = Set(prevByDay.keys).intersection(currByDay.keys).sorted()

        var events: [HomeworkChangeEvent] = []
        for day in overlappingDays {
            let oldDay = prevByDay[day] ?? [:]
            let newDay = currByDay[day] ?? [:]
            let allSubjects = Set(oldDay.keys).union(newDay.keys).sorted()
            for norm in allSubjects {
                switch (oldDay[norm], newDay[norm]) {
                case (nil, let curr?):
                    events.append(HomeworkChangeEvent(
                        id: "hw-add-\(day.isoString)-\(norm)",
                        dueDate: day,
                        issuedDate: curr.issuedDate,
                        subject: curr.subject,
                        kind: .added,
                        taskText: curr.displayText,
                        previousTaskText: nil,
                        attachmentCount: curr.attachmentCount
                    ))
                case (let prev?, let curr?) where prev.signatures != curr.signatures:
                    events.append(HomeworkChangeEvent(
                        id: "hw-upd-\(day.isoString)-\(norm)",
                        dueDate: day,
                        issuedDate: curr.issuedDate,
                        subject: curr.subject,
                        kind: .updated,
                        taskText: curr.displayText,
                        previousTaskText: prev.displayText,
                        attachmentCount: curr.attachmentCount
                    ))
                case (let prev?, nil):
                    events.append(HomeworkChangeEvent(
                        id: "hw-del-\(day.isoString)-\(norm)",
                        dueDate: day,
                        issuedDate: prev.issuedDate,
                        subject: prev.subject,
                        kind: .removed,
                        taskText: prev.displayText,
                        previousTaskText: prev.displayText,
                        attachmentCount: prev.attachmentCount
                    ))
                default:
                    break
                }
            }
        }
        return events
    }

    private static func taskSignature(_ task: HomeworkTaskDTO) -> String {
        let raw = HomeworkTextFormatter.fixGluedURLs(
            task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        )
        let text = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let filesSig = (task.files ?? []).map { $0.uuid ?? $0.fileName ?? "" }.sorted().joined(separator: "|")
        return "\(text)|\(filesSig)"
    }
}
