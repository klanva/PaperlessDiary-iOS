import Foundation

public struct WorkWeightOption: Hashable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let weight: Double

    public init(name: String, weight: Double) {
        self.name = name
        self.weight = weight
    }

    public var coefficientText: String {
        let formatted = GradeCalculator.formatCoefficient(weight)
        return "×\(formatted)"
    }

    public var labelText: String {
        "\(name) · \(coefficientText)"
    }
}

public struct EvaluatedMark: Identifiable, Hashable, Sendable {
    public let id: String
    public let numericValue: Int
    public let sourceID: Int?
    public let weight: Double
    public let workTypeName: String
    public let dateText: String
    public let comment: String
    public let isHypothetical: Bool

    public init(
        id: String,
        numericValue: Int,
        weight: Double,
        workTypeName: String,
        dateText: String = "",
        comment: String = "",
        isHypothetical: Bool = false,
        sourceID: Int? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.numericValue = numericValue
        self.weight = weight
        self.workTypeName = workTypeName
        self.dateText = dateText
        self.comment = comment
        self.isHypothetical = isHypothetical
    }
}

public struct SubjectGradesSummary: Identifiable, Hashable, Sendable {
    public var id: String { subjectName }
    public let subjectName: String
    public let subjectId: Int?
    public let marks: [MarkItemDTO]
    public let evaluatedMarks: [EvaluatedMark]
    public let weightedAverage: Double?
    public let unweightedAverage: Double?

    public var latestMark: EvaluatedMark? { evaluatedMarks.first }
    public var latestMarkDay: CalendarDay? { marks.compactMap(\.day).max() }

    public func displayedAverage(useWeights: Bool) -> Double? {
        useWeights ? weightedAverage : unweightedAverage
    }
}

public struct GradeThresholds: Codable, Hashable, Sendable {
    public static let defaultCutoff: Double = 0.60
    public static let choices = (10...16).map { Double($0) / 20 }
    private static let epsilon: Double = 1e-9

    /// Fractional rounding threshold (e.g. `0.60` -> 5 from 4.60, 4 from 3.60, 3 from 2.60).
    public let cutoff: Double

    public init(cutoff: Double = GradeThresholds.defaultCutoff) {
        self.cutoff = min(0.80, max(0.50, (cutoff * 20).rounded() / 20))
    }

    /// Creates thresholds with an arbitrary school cutoff (clamped to `0.01...0.99`),
    /// e.g. `0.55`, `0.65`, or `0.67`, without snapping to 0.05 increments.
    public init(exactCutoff: Double) {
        self.cutoff = min(0.99, max(0.01, exactCutoff))
    }

    public var minForFive: Double { 4.0 + cutoff }
    public var minForFour: Double { 3.0 + cutoff }
    public var minForThree: Double { 2.0 + cutoff }

    public func roundedGrade(for average: Double) -> Int {
        if average + Self.epsilon >= minForFive { return 5 }
        if average + Self.epsilon >= minForFour { return 4 }
        if average + Self.epsilon >= minForThree { return 3 }
        return 2
    }

    /// Keep the usual two digits unless rounding them would imply a higher grade.
    /// The school threshold is checked against the actual average, before display rounding.
    public func averageLabel(_ average: Double?) -> String {
        guard let value = average, value.isFinite else { return "—" }
        let formatted = GradeCalculator.formatAverage(value)
        let actual = roundedGrade(for: value)
        guard actual < 5 else { return formatted }
        let boundary = Double(actual) + cutoff
        guard formatted == GradeCalculator.formatAverage(boundary) else { return formatted }
        if (value * 1_000).rounded() / 1_000 < boundary - Self.epsilon {
            return String(format: "%.3f", value).replacingOccurrences(of: ".", with: ",")
        }
        return "<\(formatted)"
    }

    public func remainingLabel(from average: Double, to target: Double) -> String {
        let missing = max(0, target - average)
        if missing > Self.epsilon && missing < 0.005 { return "<0,01" }
        return "+\(GradeCalculator.formatAverage(missing))"
    }

    public func suggestedTarget(from current: Double?) -> Double {
        guard let current else { return minForFive }
        if current + Self.epsilon < minForThree { return minForThree }
        if current + Self.epsilon < minForFour { return minForFour }
        if current + Self.epsilon < minForFive { return minForFive }
        return min(5.0, ((minForFive + 0.15) * 20).rounded() / 20)
    }

    public var quickPresets: [Double] {
        let high = min(5.0, ((minForFive + 0.15) * 20).rounded() / 20)
        return [minForFour, minForFive, high]
    }
}

public struct GradeSimulationState: Equatable, Sendable {
    /// Overrides for existing marks keyed by `EvaluatedMark.id` -> target grade (1...5).
    public var editedMarks: [String: Int] = [:]
    /// IDs of existing marks excluded from the forecast.
    public var excludedMarkIds: Set<String> = []
    /// Hypothetical added marks (`value`, `workTypeName`, `weight`).
    public var addedWorks: [EvaluatedMark] = []

    public init() {}

    public var isEmpty: Bool {
        editedMarks.isEmpty && excludedMarkIds.isEmpty && addedWorks.isEmpty
    }

    /// A nil value excludes the mark. Restoring its original value removes both kinds of override.
    public mutating func setGrade(_ grade: Int?, for mark: EvaluatedMark) {
        if let grade {
            guard (1...5).contains(grade) else { return }
            excludedMarkIds.remove(mark.id)
            editedMarks[mark.id] = grade == mark.numericValue ? nil : grade
        } else {
            excludedMarkIds.insert(mark.id)
            editedMarks.removeValue(forKey: mark.id)
        }
    }

    public mutating func reset() {
        editedMarks.removeAll()
        excludedMarkIds.removeAll()
        addedWorks.removeAll()
    }
}

/// Exact port of `La5/t0;` (23 official work weights), `GradeInputs` (8 primary picker works),
/// and `CorrectionMath` (multi-correction + exclusion forecast).
public enum GradeCalculator {

    /// Full 23 work-type coefficient table from `La5/t0;`.
    public static let fullWeights: [String: Double] = [
        "Работа на уроке": 1.0,
        "Домашнее задание": 1.0,
        "Тест": 1.0,
        "Чтение наизусть": 1.0,
        "Ведение тетради": 1.0,
        "Дистанционное занятие": 1.0,
        "Электронное обучение": 1.0,
        "Самостоятельная работа": 1.2,
        "Практическая работа": 1.3,
        "Лабораторная работа": 1.3,
        "Проверочная работа": 1.3,
        "Срезовая работа": 1.3,
        "Словарный диктант": 1.4,
        "Домашнее сочинение": 1.4,
        "Аудирование": 1.4,
        "Изложение": 1.4,
        "Контрольная работа": 1.5,
        "Контрольная практическая работа": 1.5,
        "Административная контрольная работа": 1.5,
        "Классное сочинение": 1.5,
        "Контрольный диктант": 1.5,
        "Зачёт": 1.5,
        "Зачет": 1.5
    ]

    /// 8 primary menu works from `GradeInputs.menuWorks()`.
    public static let menuWorks: [WorkWeightOption] = [
        WorkWeightOption(name: "Работа на уроке", weight: 1.0),
        WorkWeightOption(name: "Домашнее задание", weight: 1.0),
        WorkWeightOption(name: "Тест", weight: 1.0),
        WorkWeightOption(name: "Самостоятельная работа", weight: 1.2),
        WorkWeightOption(name: "Проверочная работа", weight: 1.3),
        WorkWeightOption(name: "Лабораторная работа", weight: 1.3),
        WorkWeightOption(name: "Словарный диктант", weight: 1.4),
        WorkWeightOption(name: "Контрольная работа", weight: 1.5)
    ]

    private static let normalizedWeights: [String: Double] = {
        var map: [String: Double] = [:]
        for (key, value) in fullWeights {
            map[normalizeWorkType(key)] = value
        }
        return map
    }()

    private static func normalizeWorkType(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
    }

    public static func weight(
        for workTypeName: String?,
        customWeights: [String: Double] = [:]
    ) -> Double {
        guard let raw = workTypeName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 1.0
        }
        if !customWeights.isEmpty {
            if let direct = customWeights[raw], direct.isFinite, direct > 0 {
                return direct
            }
            let normalizedInput = normalizeWorkType(raw)
            for (k, v) in customWeights where normalizeWorkType(k) == normalizedInput && v.isFinite && v > 0 {
                return v
            }
        }
        if let exact = fullWeights[raw] {
            return exact
        }
        let low = normalizeWorkType(raw)
        if let normalized = normalizedWeights[low] {
            return normalized
        }
        if low.contains("контрольн") || low.contains("зачет") || low.contains("классное сочинен") {
            return 1.5
        }
        if low.contains("домашн") && low.contains("сочинен") {
            return 1.4
        }
        if low.contains("сочинен") {
            return 1.5
        }
        if low.contains("диктант") || low.contains("изложен") || low.contains("аудирован") {
            return 1.4
        }
        if low.contains("проверочн") || low.contains("лабораторн") || low.contains("практическ") || low.contains("срезов") {
            return 1.3
        }
        if low.contains("самостоятельн") {
            return 1.2
        }
        return 1.0
    }

    public static func formatCoefficient(_ weight: Double, alwaysShowDecimal: Bool = false) -> String {
        let clamped = weight.isFinite && weight > 0 ? weight : 1.0
        if !alwaysShowDecimal && abs(clamped - clamped.rounded()) < 0.001 {
            return String(Int(clamped.rounded()))
        }
        let tenths = clamped * 10.0
        if abs(tenths - tenths.rounded()) < 0.01 {
            return String(format: "%.1f", clamped).replacingOccurrences(of: ".", with: ",")
        }
        return String(format: "%.2f", clamped).replacingOccurrences(of: ".", with: ",")
    }

    public static func formatAverage(_ avg: Double?) -> String {
        guard let avg, avg.isFinite else { return "—" }
        return String(format: "%.2f", avg).replacingOccurrences(of: ".", with: ",")
    }

    public static func latestMarks(
        from marks: [MarkItemDTO],
        excludePeriodSummaries: Bool = true,
        limit: Int? = nil
    ) -> [MarkItemDTO] {
        var seenIDs = Set<Int>()
        let filtered = marks.filter { mark in
            if excludePeriodSummaries && mark.isPeriodSummaryGrade { return false }
            guard mark.numericValue != nil else { return false }
            let subject = mark.subjectName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !subject.isEmpty else { return false }
            if mark.id > 0 {
                return seenIDs.insert(mark.id).inserted
            }
            return true
        }
        let sorted = filtered.sorted { a, b in
            let da = a.day ?? CalendarDay(year: 1970, month: 1, day: 1)
            let db = b.day ?? CalendarDay(year: 1970, month: 1, day: 1)
            if da != db { return da > db }
            if a.id != b.id { return a.id > b.id }
            return a.subjectName < b.subjectName
        }
        if let limit, limit >= 0 {
            return Array(sorted.prefix(limit))
        }
        return sorted
    }

    public static func groupBySubject(
        _ marks: [MarkItemDTO],
        excludePeriodSummaries: Bool = true,
        customWeights: [String: Double] = [:]
    ) -> [SubjectGradesSummary] {
        var grouped: [String: [MarkItemDTO]] = [:]
        var displayNames: [String: String] = [:]
        var seenBySubject: [String: Set<Int>] = [:]
        for mark in marks {
            if excludePeriodSummaries && mark.isPeriodSummaryGrade {
                continue
            }
            let cleaned = mark.subjectName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            guard !cleaned.isEmpty else { continue }
            let key = HomeworkTransferEngine.normalizeName(cleaned)
            if displayNames[key] == nil {
                displayNames[key] = cleaned
            }
            if mark.id > 0, !seenBySubject[key, default: []].insert(mark.id).inserted { continue }
            grouped[key, default: []].append(mark)
        }

        let orderedKeys = grouped.keys.sorted { (displayNames[$0] ?? $0) < (displayNames[$1] ?? $1) }
        return orderedKeys.map { key in
            let subject = displayNames[key] ?? key
            let sortedMarks = (grouped[key] ?? []).sorted { a, b in
                let da = a.day ?? CalendarDay(year: 1970, month: 1, day: 1)
                let db = b.day ?? CalendarDay(year: 1970, month: 1, day: 1)
                if da != db { return da > db }
                if a.id != b.id { return a.id > b.id }
                if a.date != b.date { return a.date > b.date }
                return (a.estimateValueCode ?? "") > (b.estimateValueCode ?? "")
            }
            let evaluated: [EvaluatedMark] = sortedMarks.enumerated().compactMap { offset, m in
                guard let val = m.numericValue else { return nil }
                let typeName = (m.estimateTypeName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let stableId = m.id > 0 ? "m_\(m.id)" : "idx_\(offset)|\(m.date)|\(typeName)|\(val)"
                return EvaluatedMark(
                    id: stableId,
                    numericValue: val,
                    weight: weight(for: typeName, customWeights: customWeights),
                    workTypeName: typeName.isEmpty ? "Оценка" : typeName,
                    dateText: m.date,
                    comment: (m.estimateComment ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    isHypothetical: false,
                    sourceID: m.id > 0 ? m.id : nil
                )
            }
            let wAvg = computeAverage(evaluated, useWeights: true)
            let uAvg = computeAverage(evaluated, useWeights: false)
            return SubjectGradesSummary(
                subjectName: subject,
                subjectId: sortedMarks.first?.subjectId,
                marks: sortedMarks,
                evaluatedMarks: evaluated,
                weightedAverage: wAvg,
                unweightedAverage: uAvg
            )
        }
    }

    /// Each subject contributes one average. Subjects without numerical marks do not count as zero.
    public static func overallAverage(_ subjects: [SubjectGradesSummary], useWeights: Bool) -> Double? {
        let values = subjects.compactMap { $0.displayedAverage(useWeights: useWeights) }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    public static func computeAverage(_ items: [EvaluatedMark], useWeights: Bool) -> Double? {
        guard !items.isEmpty else { return nil }
        var totalWeighted: Double = 0
        var totalWeight: Double = 0
        for item in items {
            let w = useWeights ? max(0.01, item.weight) : 1.0
            totalWeighted += Double(item.numericValue) * w
            totalWeight += w
        }
        guard totalWeight > 0 else { return nil }
        return totalWeighted / totalWeight
    }

    /// Keep the average and the number of works needed for the target on the same set of marks.
    public static func projectedMarks(
        baseMarks: [EvaluatedMark],
        state: GradeSimulationState
    ) -> [EvaluatedMark] {
        var effective: [EvaluatedMark] = []
        for mark in baseMarks {
            if state.excludedMarkIds.contains(mark.id) {
                continue
            }
            if let overridden = state.editedMarks[mark.id] {
                effective.append(EvaluatedMark(
                    id: mark.id,
                    numericValue: overridden,
                    weight: mark.weight,
                    workTypeName: mark.workTypeName,
                    dateText: mark.dateText,
                    comment: mark.comment,
                    isHypothetical: true,
                    sourceID: mark.sourceID
                ))
            } else {
                effective.append(mark)
            }
        }
        effective.append(contentsOf: state.addedWorks)
        return effective
    }

    public static func simulate(
        baseMarks: [EvaluatedMark],
        state: GradeSimulationState,
        useWeights: Bool
    ) -> Double? {
        computeAverage(projectedMarks(baseMarks: baseMarks, state: state), useWeights: useWeights)
    }

    /// Computes minimum count of grade `targetGrade` (with given `workWeight`) needed to reach `targetAverage`.
    public static func countNeeded(
        currentMarks: [EvaluatedMark],
        addingGrade: Int,
        workWeight: Double,
        targetAverage: Double,
        useWeights: Bool,
        maxCount: Int = 25
    ) -> Int? {
        guard !currentMarks.isEmpty else { return nil }
        if let cur = computeAverage(currentMarks, useWeights: useWeights), cur + 1e-9 >= targetAverage {
            return 0
        }
        guard maxCount > 0, Double(addingGrade) > targetAverage else { return nil }
        var sumVal = 0.0
        var sumW = 0.0
        for m in currentMarks {
            let w = useWeights ? max(0.01, m.weight) : 1.0
            sumVal += Double(m.numericValue) * w
            sumW += w
        }
        let addW = useWeights ? max(0.01, workWeight) : 1.0
        for count in 1...maxCount {
            let cand = (sumVal + Double(count * addingGrade) * addW) / (sumW + Double(count) * addW)
            if cand >= targetAverage - 1e-9 {
                return count
            }
        }
        return nil
    }
}
