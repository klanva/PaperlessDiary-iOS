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
    public let isPlaceholder: Bool

    public init(
        subject: String,
        subjectId: Int? = nil,
        tasks: [HomeworkTaskDTO],
        estimates: [LessonEstimateDTO] = [],
        lessonTopic: String? = nil,
        order: Int,
        issuedDate: CalendarDay?,
        isPlaceholder: Bool = false
    ) {
        self.subject = subject
        self.subjectId = subjectId
        self.normalizedSubject = HomeworkTransferEngine.normalizeName(subject)
        self.tasks = tasks
        self.estimates = estimates
        self.lessonTopic = lessonTopic
        self.order = order
        self.issuedDate = issuedDate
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
    private static let maxFallbackDays = 42 // Includes the winter break and the first school week.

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

    private struct CardAccumulator {
        let key: String
        let displaySubject: String
        let subjectId: Int?
        var tasks: [HomeworkTaskDTO] = []
        var seenTaskKeys: Set<String> = []
        var minOrder: Int = Int.max
        var latestIssuedDate: CalendarDay?

        mutating func add(order: Int, issuedDate: CalendarDay?, tasks newTasks: [HomeworkTaskDTO]) {
            if order > 0 && order < minOrder {
                minOrder = order
            }
            if let issuedDate, latestIssuedDate == nil || issuedDate > latestIssuedDate! {
                latestIssuedDate = issuedDate
            }
            for task in newTasks {
                let sig = HomeworkTransferEngine.taskSignature(task)
                if seenTaskKeys.insert(sig).inserted {
                    tasks.append(task)
                }
            }
        }

        func toCard() -> HomeworkDayCard {
            HomeworkDayCard(
                subject: displaySubject,
                subjectId: subjectId,
                tasks: tasks,
                order: minOrder == Int.max ? 99 : minOrder,
                issuedDate: latestIssuedDate,
                isPlaceholder: false
            )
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
        for item in rawItems {
            guard let day = CalendarDay.parse(item.datetimeFrom) else { continue }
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

        let dated = Dictionary(grouping: timetable, by: { CalendarDay.parse($0.datetimeFrom) })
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

        for lesson in lessons {
            guard let day = CalendarDay.parse(lesson.datetimeFrom) else { continue }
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

        // Never copy a one-off substitution over a published weekly timetable.
        for date in idx.realDatesWithLessons.sorted() {
            idx.effectiveWeekly[date.isoWeekday - 1] = idx.realSlotsByDate[date] ?? []
        }
        for date in idx.timetableByDate.keys.sorted() {
            idx.effectiveWeekly[date.isoWeekday - 1] = idx.timetableByDate[date] ?? []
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

        // Compare actual dates before using the weekly template. An explicit replacement
        // supersedes that day's timetable, including when the original subject is absent.
        let actual = (index.bySubjectId[subjectId] ?? [:]).merging(index.bySubjectName[norm] ?? [:]) { id, _ in id }
        let nextActual = actual.keys.filter { $0 > issuedDate }.min()
        for cand in index.timetableByDate.keys.sorted() where cand > issuedDate && !index.realDatesWithLessons.contains(cand) {
            if let nextActual, cand >= nextActual { break }
            if let slot = index.slots(on: cand).first(where: { (subjectId > 0 && $0.subjectId == subjectId) || (!norm.isEmpty && $0.normName == norm) }) {
                return TargetLessonResolution(date: cand, lessonNumber: slot.number)
            }
        }
        if let nextActual {
            return TargetLessonResolution(date: nextActual, lessonNumber: actual[nextActual] ?? 0)
        }

        var firstSchoolDay: CalendarDay?
        for offset in 1...maxFallbackDays {
            let cand = issuedDate.addingDays(offset)
            let slots = index.slots(on: cand)
            if slots.isEmpty { continue }
            if firstSchoolDay == nil { firstSchoolDay = cand }
            for slot in slots {
                let idMatch = subjectId > 0 && slot.subjectId > 0 && subjectId == slot.subjectId
                let nameMatch = !norm.isEmpty && norm == slot.normName
                if idMatch || nameMatch {
                    return TargetLessonResolution(date: cand, lessonNumber: slot.number)
                }
            }
        }

        if let firstSchoolDay {
            return TargetLessonResolution(date: firstSchoolDay, lessonNumber: 99)
        }

        var fallback = issuedDate.addingDays(1)
        while fallback.isoWeekday == 7 || index.holidays.contains(where: { $0.contains(fallback) }) {
            if let holiday = index.holidays.first(where: { $0.contains(fallback) }) { fallback = holiday.upperBound }
            fallback = fallback.addingDays(1)
        }
        return TargetLessonResolution(date: fallback, lessonNumber: 99)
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
        startDate: CalendarDay, endDate: CalendarDay, transferToNextLesson: Bool
    ) -> [HomeworkDaySection] {
        var estimatesByDateAndSubject: [CalendarDay: [String: [LessonEstimateDTO]]] = [:]
        var topicByDateAndSubject: [CalendarDay: [String: String]] = [:]

        for lesson in lessons {
            guard let day = CalendarDay.parse(lesson.datetimeFrom) else { continue }
            let subjId = lesson.subjectId ?? 0
            let subjName = (lesson.subjectName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = canonicalCardKey(subjectId: subjId, subjectName: subjName)
            if let est = lesson.estimates, !est.isEmpty {
                estimatesByDateAndSubject[day, default: [:]][key, default: []].append(contentsOf: est)
            }
            if let topic = lesson.contentName?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty {
                topicByDateAndSubject[day, default: [:]][key] = topic
            }
        }

        var byTargetDate: [CalendarDay: [String: CardAccumulator]] = [:]

        for lesson in lessons {
            guard let issuedDate = CalendarDay.parse(lesson.datetimeFrom) else { continue }
            let meaningful = extractMeaningfulTasks(lesson.tasks)
            if meaningful.isEmpty { continue }

            let subjectId = lesson.subjectId ?? 0
            let subjectName = (lesson.subjectName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if subjectName.isEmpty && subjectId <= 0 { continue }

            let target: TargetLessonResolution
            if transferToNextLesson {
                target = resolveTargetLesson(index: index, subjectId: subjectId, subjectName: subjectName, issuedDate: issuedDate)
            } else {
                target = TargetLessonResolution(date: issuedDate, lessonNumber: lesson.number ?? 99)
            }

            guard target.date >= startDate && target.date <= endDate else { continue }

            let cardKey = canonicalCardKey(subjectId: subjectId, subjectName: subjectName)
            var dayCards = byTargetDate[target.date] ?? [:]
            var acc = dayCards[cardKey] ?? CardAccumulator(
                key: cardKey,
                displaySubject: subjectName.isEmpty ? "#\(subjectId)" : subjectName,
                subjectId: subjectId > 0 ? subjectId : nil
            )
            acc.add(order: target.lessonNumber, issuedDate: issuedDate, tasks: meaningful)
            dayCards[cardKey] = acc
            byTargetDate[target.date] = dayCards
        }

        var sections: [HomeworkDaySection] = []
        var cur = startDate
        while cur <= endDate {
            let dayAccs = byTargetDate[cur] ?? [:]
            var cards = dayAccs.values.map { $0.toCard() }

            let schedule = index.slots(on: cur)

            var minOrderBySubject: [String: Int] = [:]
            var displayBySubject: [String: (name: String, id: Int?)] = [:]
            for s in schedule where !s.normName.isEmpty {
                let ord = s.number > 0 ? s.number : 99
                minOrderBySubject[s.normName] = min(minOrderBySubject[s.normName] ?? Int.max, ord)
                if displayBySubject[s.normName] == nil {
                    displayBySubject[s.normName] = (s.subjectName, s.subjectId > 0 ? s.subjectId : nil)
                }
            }

            var updatedCards: [HomeworkDayCard] = []
            var seenNorms: Set<String> = []
            for c in cards {
                seenNorms.insert(c.normalizedSubject)
                let ord = minOrderBySubject[c.normalizedSubject] ?? c.order
                let key = canonicalCardKey(subjectId: c.subjectId ?? 0, subjectName: c.subject)
                let est = estimatesByDateAndSubject[cur]?[key] ?? []
                let topic = topicByDateAndSubject[cur]?[key]
                updatedCards.append(HomeworkDayCard(
                    subject: c.subject,
                    subjectId: c.subjectId,
                    tasks: c.tasks,
                    estimates: est,
                    lessonTopic: topic,
                    order: ord,
                    issuedDate: c.issuedDate,
                    isPlaceholder: false
                ))
            }

            for (norm, ord) in minOrderBySubject where !seenNorms.contains(norm) {
                guard let info = displayBySubject[norm] else { continue }
                let key = canonicalCardKey(subjectId: info.id ?? 0, subjectName: info.name)
                let est = estimatesByDateAndSubject[cur]?[key] ?? []
                let topic = topicByDateAndSubject[cur]?[key]
                let placeholderTask = HomeworkTaskDTO(taskCode: 0, taskName: noDataText)
                updatedCards.append(HomeworkDayCard(
                    subject: info.name,
                    subjectId: info.id,
                    tasks: [placeholderTask],
                    estimates: est,
                    lessonTopic: topic,
                    order: ord,
                    issuedDate: nil,
                    isPlaceholder: true
                ))
            }

            cards = sortDayCards(updatedCards)
            sections.append(HomeworkDaySection(date: cur, items: cards))
            cur = cur.addingDays(1)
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

    private static func canonicalCardKey(subjectId: Int, subjectName: String) -> String {
        let norm = normalizeName(subjectName)
        return norm.isEmpty ? "id:\(subjectId)" : "name:\(norm)"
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

    private static func taskSignature(_ task: HomeworkTaskDTO) -> String {
        let text = task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let filesSig = (task.files ?? []).map { "\($0.uuid ?? ""):\($0.fileName ?? "")" }.joined(separator: "|")
        return "\(text)|\(filesSig)"
    }
}
