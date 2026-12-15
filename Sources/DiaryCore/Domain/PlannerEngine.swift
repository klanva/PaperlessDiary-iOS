import Foundation

public enum CompletedTaskBehavior: String, CaseIterable, Codable, Identifiable, Sendable {
    case strike = "strike"
    case bottom = "bottom"
    case hide = "hide"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .strike: return "Зачёркивать на месте"
        case .bottom: return "Переносить вниз дня"
        case .hide: return "Скрывать выполненные"
        }
    }
}

public struct PlannerTaskItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let dueDate: CalendarDay
    public let subject: String
    public let text: String
    public let displayText: String
    /// Display only prose beside link and file controls. Widgets still need the complete short text.
    public var textBesideResources: String {
        if urls.isEmpty { return text == "См. вложения" && !files.isEmpty ? "" : displayText }
        return HomeworkTextFormatter.bodyBesideResources(text)
    }
    public let urls: [URL]
    public let files: [AttachmentFileDTO]
    public let lessonOrder: Int
    public let isCompleted: Bool
    let legacyDueKey: String?

    public init(
        id: String,
        dueDate: CalendarDay,
        subject: String,
        text: String,
        displayText: String,
        urls: [URL],
        files: [AttachmentFileDTO],
        lessonOrder: Int,
        isCompleted: Bool,
        legacyDueKey: String? = nil
    ) {
        self.id = id
        self.dueDate = dueDate
        self.subject = subject
        self.text = text
        self.displayText = displayText
        self.urls = urls
        self.files = files
        self.lessonOrder = lessonOrder
        self.isCompleted = isCompleted
        self.legacyDueKey = legacyDueKey
    }
}

public struct PlannerDaySummary: Identifiable, Hashable, Sendable {
    public var id: String { date.isoString }
    public let date: CalendarDay
    public let tasks: [PlannerTaskItem]
    public let totalCount: Int
    public let remainingCount: Int

    public var completedCount: Int { max(0, totalCount - remainingCount) }

    public func tasks(for card: HomeworkDayCard) -> [PlannerTaskItem] {
        guard !card.isPlaceholder else { return [] }
        return tasks.filter { $0.lessonOrder == card.order && $0.subject == card.subject }
    }

    /// Keep a double lesson together with its own tasks, and preserve timetable order inside each group.
    public func orderedCards(_ cards: [HomeworkDayCard], behavior: CompletedTaskBehavior) -> [HomeworkDayCard] {
        guard behavior == .bottom else { return cards }
        var active: [HomeworkDayCard] = []
        var done: [HomeworkDayCard] = []
        for card in cards {
            let items = tasks(for: card)
            if !items.isEmpty && items.allSatisfy(\.isCompleted) { done.append(card) }
            else { active.append(card) }
        }
        return active + done
    }

    public func displaying(_ behavior: CompletedTaskBehavior) -> Self {
        let visible: [PlannerTaskItem]
        switch behavior {
        case .strike: return self
        case .hide: visible = tasks.filter { !$0.isCompleted }
        case .bottom: visible = tasks.filter { !$0.isCompleted } + tasks.filter(\.isCompleted)
        }
        return Self(date: date, tasks: visible, totalCount: totalCount, remainingCount: remainingCount)
    }

    public func marking(_ completed: Set<String>) -> Self {
        let updated = tasks.map { item in
            PlannerTaskItem(id: item.id, dueDate: date, subject: item.subject, text: item.text,
                            displayText: item.displayText, urls: item.urls, files: item.files,
                            lessonOrder: item.lessonOrder, isCompleted: completed.contains(item.id),
                            legacyDueKey: item.legacyDueKey)
        }
        return Self(date: date, tasks: updated, totalCount: updated.count,
                    remainingCount: updated.lazy.filter { !$0.isCompleted }.count)
    }
}

/// Session-local undo for a week swipe. Never undo checkmarks previously made by hand.
/// If the school changes a day, avoid applying an old swipe to newly assigned homework.
public struct WeekCompletionHistory: Sendable {
    private struct Entry: Sendable {
        let taskIDs: Set<String>
        let newlyChecked: Set<String>
    }
    private var entries: [CalendarDay: Entry] = [:]
    public init() {}

    public mutating func invalidate(taskIDs: Set<String>) {
        entries = entries.filter { $0.value.taskIDs.isDisjoint(with: taskIDs) }
    }

    public mutating func apply(_ day: PlannerDaySummary, to completed: Set<String>) -> Set<String> {
        let ids = Set(day.tasks.map(\.id))
        guard !ids.isEmpty, ids.count == day.totalCount else { return completed }
        let previous = entries.removeValue(forKey: day.date)
        let remaining = ids.subtracting(completed)
        if !remaining.isEmpty {
            entries[day.date] = Entry(taskIDs: ids, newlyChecked: remaining)
            return completed.union(ids)
        }
        if let previous, previous.taskIDs == ids {
            return completed.subtracting(previous.newlyChecked)
        }
        // Already complete on first visit, with no swipe to undo.
        return completed.subtracting(ids)
    }
}

/// Pure-Swift SHA-256 + Planner scheduling/completion engine matching `PlannerModel`.
public enum PlannerEngine {

    public static func preparationDay(
        today: CalendarDay = .today,
        sections: [HomeworkDaySection]
    ) -> CalendarDay {
        let tomorrow = today.addingDays(1)
        let preferred = tomorrow.isoWeekday == 7 ? tomorrow.addingDays(1) : tomorrow
        // A day with lessons but no assignments is still a school day.
        return sections.lazy.filter { $0.date > today && !$0.items.isEmpty }.map(\.date).min() ?? preferred
    }

    public static func buildPlannerDays(
        sections: [HomeworkDaySection],
        educationId: Int,
        completedKeys: Set<String>,
        behavior: CompletedTaskBehavior
    ) -> [PlannerDaySummary] {
        var out: [PlannerDaySummary] = []
        for section in sections {
            var dayTasks: [PlannerTaskItem] = []
            var seen: Set<String> = []
            for card in section.items where !card.isPlaceholder {
                for (offset, task) in card.tasks.enumerated() {
                    let raw = HomeworkTextFormatter.fixGluedURLs(
                        task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    )
                    let files = task.files ?? []
                    let hasText = !raw.isEmpty && raw != HomeworkTransferEngine.noDataText
                    guard hasText || !files.isEmpty else { continue }

                    let effectiveText = hasText ? raw : "См. вложения"
                    let urls = HomeworkTextFormatter.extractURLs(from: raw)
                    // Due dates can change with the timetable and with the user's view preference.
                    // Keep the original day in a distinct namespace to avoid matching last week's repeated exercise.
                    let issued = card.sourceDates.indices.contains(offset) ? card.sourceDates[offset] : card.issuedDate
                    let oldKey = taskKey(educationId: educationId, date: section.date, subject: card.subject,
                                         text: effectiveText, files: files)
                    let key = issued.map { source in
                        let orderedFiles = files.sorted { ($0.uuid ?? $0.fileName ?? "") < ($1.uuid ?? $1.fileName ?? "") }
                        return "issued-" + taskKey(educationId: educationId, date: source, subject: card.subject,
                                                  text: effectiveText, files: orderedFiles)
                    } ?? oldKey
                    guard seen.insert(key).inserted else { continue }
                    let completed = completedKeys.contains(key) || completedKeys.contains(oldKey)
                    dayTasks.append(PlannerTaskItem(
                        id: key,
                        dueDate: section.date,
                        subject: card.subject,
                        text: effectiveText,
                        displayText: hasText ? HomeworkTextFormatter.displayText(from: raw) : "См. вложения",
                        urls: urls,
                        files: files,
                        lessonOrder: card.order,
                        isCompleted: completed,
                        legacyDueKey: issued == nil ? nil : oldKey
                    ))
                }
            }

            let total = dayTasks.count
            let remaining = dayTasks.filter { !$0.isCompleted }.count
            if total > 0 {
                let ordered = dayTasks.sorted { ($0.lessonOrder, $0.subject) < ($1.lessonOrder, $1.subject) }
                out.append(PlannerDaySummary(date: section.date, tasks: ordered, totalCount: total, remainingCount: remaining).displaying(behavior))
            }
        }
        return out
    }

    public static func taskKey(
        educationId: Int,
        date: CalendarDay,
        subject: String,
        text: String,
        files: [AttachmentFileDTO]
    ) -> String {
        let filesPart = files.map { $0.uuid ?? $0.fileName ?? "" }.joined(separator: ",")
        let raw = "\(educationId)|\(date.isoString)|\(HomeworkTransferEngine.normalizeName(subject))|\(text)|\(filesPart)"
        return sha256Hex(raw)
    }

    /// Dependency-free SHA-256 implementation returning lowercase hex.
    public static func sha256Hex(_ input: String) -> String {
        let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
        ]
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        ]
        var bytes = Array(input.utf8)
        let bitLen = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 {
            bytes.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitLen >> shift) & 0xff))
        }

        func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 64)
            for i in 0..<16 {
                let b = chunkStart + i * 4
                w[i] = (UInt32(bytes[b]) << 24) | (UInt32(bytes[b + 1]) << 16) | (UInt32(bytes[b + 2]) << 8) | UInt32(bytes[b + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ S1 &+ ch &+ k[i] &+ w[i]
                let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = S0 &+ maj
                hh = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
            h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }
        return h.map { String(format: "%08x", $0) }.joined()
    }
}
