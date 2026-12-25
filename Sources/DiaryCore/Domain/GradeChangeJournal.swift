import Foundation

public enum GradeChangeKind: String, Codable, Hashable, CaseIterable, Sendable {
    case added
    case corrected
    case removed

    public var title: String {
        switch self {
        case .added: return "Новая оценка"
        case .corrected: return "Оценка изменена"
        case .removed: return "Оценка удалена"
        }
    }

    public var shortBadge: String {
        switch self {
        case .added: return "+"
        case .corrected: return "↻"
        case .removed: return "−"
        }
    }
}

public struct GradeChangeEvent: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let timestamp: Date
    public let periodKey: String
    public let subjectName: String
    public let kind: GradeChangeKind
    public let markID: String
    public let markValue: String
    public let previousMarkValue: String?
    public let workType: String?
    public let weightCoefficient: Double
    public let lessonDate: String?
    public let averageBefore: Double?
    public let averageAfter: Double?
    public let roundedBefore: Int?
    public let roundedAfter: Int?

    public init(
        id: String,
        timestamp: Date = Date(),
        periodKey: String,
        subjectName: String,
        kind: GradeChangeKind,
        markID: String,
        markValue: String,
        previousMarkValue: String? = nil,
        workType: String? = nil,
        weightCoefficient: Double = 1.0,
        lessonDate: String? = nil,
        averageBefore: Double? = nil,
        averageAfter: Double? = nil,
        roundedBefore: Int? = nil,
        roundedAfter: Int? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.periodKey = periodKey
        self.subjectName = subjectName
        self.kind = kind
        self.markID = markID
        self.markValue = markValue
        self.previousMarkValue = previousMarkValue
        self.workType = workType
        self.weightCoefficient = weightCoefficient
        self.lessonDate = lessonDate
        self.averageBefore = averageBefore
        self.averageAfter = averageAfter
        self.roundedBefore = roundedBefore
        self.roundedAfter = roundedAfter
    }

    /// Always renders Russian decimal comma with `×`, e.g. `×1,0`, `×1,2`, `×1,5`, `×1,25`.
    public var coefficientLabel: String {
        "×\(GradeCalculator.formatCoefficient(weightCoefficient, alwaysShowDecimal: true))"
    }

    public var workTypeLabel: String {
        let cleaned = workType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return cleaned.isEmpty ? "Оценка" : cleaned
    }

    public var workTypeWithCoefficient: String {
        "\(workTypeLabel) (\(coefficientLabel))"
    }

    public var markChangeLabel: String {
        switch kind {
        case .added:
            return markValue
        case .corrected:
            if let prev = previousMarkValue, !prev.isEmpty {
                return "\(prev) → \(markValue)"
            }
            return markValue
        case .removed:
            return "удалена \(markValue)"
        }
    }

    public var averageDeltaText: String? {
        switch (averageBefore, averageAfter) {
        case (let before?, let after?):
            return "\(GradeCalculator.formatAverage(before)) → \(GradeCalculator.formatAverage(after))"
        case (nil, let after?):
            return "→ \(GradeCalculator.formatAverage(after))"
        case (let before?, nil):
            return "\(GradeCalculator.formatAverage(before)) → —"
        case (nil, nil):
            return nil
        }
    }

    public func averageDeltaLabel(thresholds: GradeThresholds) -> String? {
        switch (averageBefore, averageAfter) {
        case (let before?, let after?):
            return "\(thresholds.averageLabel(before)) → \(thresholds.averageLabel(after))"
        case (nil, let after?):
            return "→ \(thresholds.averageLabel(after))"
        case (let before?, nil):
            return "\(thresholds.averageLabel(before)) → —"
        case (nil, nil):
            return nil
        }
    }

    public var averageDifference: Double? {
        guard let before = averageBefore, let after = averageAfter, before.isFinite, after.isFinite else {
            return nil
        }
        return after - before
    }

    public var averageDifferenceText: String? {
        guard let diff = averageDifference else { return nil }
        if abs(diff) < 0.005 {
            return "0,00"
        }
        let sign = diff > 0 ? "+" : "−"
        return "\(sign)\(GradeCalculator.formatAverage(abs(diff)))"
    }

    public var thresholdImpactText: String? {
        switch (roundedBefore, roundedAfter) {
        case (let before?, let after?):
            if after > before {
                return "Вышел на «\(after)»!"
            }
            if after < before {
                return "Ниже порога «\(before)» (идёт на «\(after)»)"
            }
            return nil
        case (nil, let after?):
            return "Первая оценка · прогноз «\(after)»"
        case (let before?, nil):
            return "Оценок не осталось (было «\(before)»)"
        case (nil, nil):
            return nil
        }
    }

    public var numericMarkID: Int? {
        Int(markID)
    }

    /// Logical deduplication signature shared across local diffing and remote Sync Hub events.
    public var logicalSignature: String {
        let subject = HomeworkTransferEngine.normalizeName(subjectName)
        let cleanedPeriod = periodKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanedMarkID = markID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedVal = markValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedPrev = previousMarkValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanedDate = lessonDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "\(cleanedPeriod)|\(kind.rawValue)|\(subject)|\(cleanedMarkID)|\(cleanedVal)|\(cleanedPrev)|\(cleanedDate)"
    }

    public var deepLink: String {
        if kind != .removed, let id = numericMarkID, id > 0 {
            let link = DiaryDeepLink.grade(periodKey: periodKey, markID: id)
            if link != "paperlessdiary://grades" {
                return link
            }
        }
        return DiaryDeepLink.gradeSubject(subjectName)
    }
}

/// Persistent, deduplicated, newest-first journal of grade additions, corrections, and removals.
public struct GradeChangeJournal: Codable, Equatable, Sendable {
    public static let defaultMaxEvents = 200

    public private(set) var events: [GradeChangeEvent]

    public var isEmpty: Bool { events.isEmpty }
    public var count: Int { events.count }

    public init(events: [GradeChangeEvent] = [], maxEvents: Int = GradeChangeJournal.defaultMaxEvents) {
        self.events = Self.normalize(events, maxEvents: maxEvents)
    }

    public mutating func append(_ newEvents: [GradeChangeEvent], maxEvents: Int = GradeChangeJournal.defaultMaxEvents) {
        guard !newEvents.isEmpty else { return }
        events = Self.normalize(events + newEvents, maxEvents: maxEvents)
    }

    public func appending(_ newEvents: [GradeChangeEvent], maxEvents: Int = GradeChangeJournal.defaultMaxEvents) -> GradeChangeJournal {
        var copy = self
        copy.append(newEvents, maxEvents: maxEvents)
        return copy
    }

    /// Merges remote Sync Hub grade-change events into the local journal.
    /// Deduplicates by both exact `id` and logical signature (`periodKey + kind + subject + markID + markValue + lessonDate`),
    /// preferring the richer/newer entry while preserving server-caught changes from when the iPhone was offline.
    public mutating func mergeRemote(_ remoteEvents: [GradeChangeEvent], maxEvents: Int = GradeChangeJournal.defaultMaxEvents) {
        guard !remoteEvents.isEmpty else { return }
        events = Self.normalizeMerging(local: events, remote: remoteEvents, maxEvents: maxEvents)
    }

    public func mergingRemote(_ remoteEvents: [GradeChangeEvent], maxEvents: Int = GradeChangeJournal.defaultMaxEvents) -> GradeChangeJournal {
        var copy = self
        copy.mergeRemote(remoteEvents, maxEvents: maxEvents)
        return copy
    }

    public func events(forPeriod periodKey: String) -> [GradeChangeEvent] {
        events.filter { $0.periodKey == periodKey }
    }

    public func events(forSubject subjectName: String, periodKey: String? = nil) -> [GradeChangeEvent] {
        let target = HomeworkTransferEngine.normalizeName(subjectName)
        guard !target.isEmpty else { return [] }
        return events.filter { event in
            if let periodKey, event.periodKey != periodKey {
                return false
            }
            return HomeworkTransferEngine.normalizeName(event.subjectName) == target
        }
    }

    public mutating func clear(periodKey: String? = nil) {
        if let periodKey {
            events.removeAll { $0.periodKey == periodKey }
        } else {
            events.removeAll()
        }
    }

    private static func richnessScore(_ event: GradeChangeEvent) -> Int {
        var score = 0
        if event.averageBefore != nil { score += 2 }
        if event.averageAfter != nil { score += 2 }
        if event.roundedBefore != nil { score += 1 }
        if event.roundedAfter != nil { score += 1 }
        if let work = event.workType, !work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 1 }
        if let date = event.lessonDate, !date.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 1 }
        return score
    }

    private static func prefer(_ candidate: GradeChangeEvent, over existing: GradeChangeEvent) -> GradeChangeEvent {
        let candScore = richnessScore(candidate)
        let existScore = richnessScore(existing)
        if candScore != existScore {
            return candScore > existScore ? candidate : existing
        }
        return candidate.timestamp >= existing.timestamp ? candidate : existing
    }

    private static func normalizeMerging(
        local: [GradeChangeEvent],
        remote: [GradeChangeEvent],
        maxEvents: Int
    ) -> [GradeChangeEvent] {
        var byID: [String: GradeChangeEvent] = [:]
        var sigToID: [String: String] = [:]

        func ingest(_ event: GradeChangeEvent) {
            let sig = event.logicalSignature
            if let existingByID = byID[event.id] {
                let chosen = prefer(event, over: existingByID)
                byID[chosen.id] = chosen
                sigToID[sig] = chosen.id
                return
            }
            if let existingID = sigToID[sig], let existingBySig = byID[existingID] {
                let chosen = prefer(event, over: existingBySig)
                byID.removeValue(forKey: existingID)
                byID[chosen.id] = chosen
                sigToID[sig] = chosen.id
                return
            }
            byID[event.id] = event
            sigToID[sig] = event.id
        }

        for event in local { ingest(event) }
        for event in remote { ingest(event) }

        let sorted = byID.values.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp > rhs.timestamp
            }
            return lhs.id > rhs.id
        }
        let limit = max(1, maxEvents)
        if sorted.count > limit {
            return Array(sorted.prefix(limit))
        }
        return sorted
    }

    private static func normalize(_ raw: [GradeChangeEvent], maxEvents: Int) -> [GradeChangeEvent] {
        var byID: [String: GradeChangeEvent] = [:]
        for event in raw {
            if let existing = byID[event.id] {
                if event.timestamp >= existing.timestamp {
                    byID[event.id] = event
                }
            } else {
                byID[event.id] = event
            }
        }
        let sorted = byID.values.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp > rhs.timestamp
            }
            return lhs.id > rhs.id
        }
        let limit = max(1, maxEvents)
        if sorted.count > limit {
            return Array(sorted.prefix(limit))
        }
        return sorted
    }
}
