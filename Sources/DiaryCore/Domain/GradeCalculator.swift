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

/// Five canonical school work-weight tiers (`×1,0`..`×1,5`) with user-customizable coefficients.
public enum WorkWeightTier: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case lesson = "tier_10"
    case independent = "tier_12"
    case quiz = "tier_13"
    case dictation = "tier_14"
    case exam = "tier_15"

    public var id: String { rawValue }

    public var defaultWeight: Double {
        switch self {
        case .lesson: return 1.0
        case .independent: return 1.2
        case .quiz: return 1.3
        case .dictation: return 1.4
        case .exam: return 1.5
        }
    }

    public var title: String {
        switch self {
        case .lesson: return "Урок, ДЗ и тест"
        case .independent: return "Самостоятельная"
        case .quiz: return "Проверочная и лаб."
        case .dictation: return "Диктант и изложение"
        case .exam: return "Контрольная и зачёт"
        }
    }

    public var subtitle: String {
        switch self {
        case .lesson: return "Работа на уроке, ДЗ, тест, чтение, тетрадь"
        case .independent: return "Самостоятельная работа"
        case .quiz: return "Проверочная, лабораторная, практическая, срезовая"
        case .dictation: return "Словарный диктант, домашнее сочинение, аудирование, изложение"
        case .exam: return "Контрольная работа, диктант, классное сочинение, зачёт"
        }
    }

    public var workTypes: [String] {
        switch self {
        case .lesson:
            return [
                "Работа на уроке",
                "Домашнее задание",
                "Тест",
                "Чтение наизусть",
                "Ведение тетради",
                "Дистанционное занятие",
                "Электронное обучение"
            ]
        case .independent:
            return ["Самостоятельная работа"]
        case .quiz:
            return [
                "Практическая работа",
                "Лабораторная работа",
                "Проверочная работа",
                "Срезовая работа"
            ]
        case .dictation:
            return [
                "Словарный диктант",
                "Домашнее сочинение",
                "Аудирование",
                "Изложение"
            ]
        case .exam:
            return [
                "Контрольная работа",
                "Контрольная практическая работа",
                "Административная контрольная работа",
                "Классное сочинение",
                "Контрольный диктант",
                "Зачёт",
                "Зачет"
            ]
        }
    }

    public var primaryWorkName: String {
        workTypes.first ?? title
    }

    public static func tier(for workTypeName: String?) -> WorkWeightTier {
        let w = GradeCalculator.weight(for: workTypeName)
        if w >= 1.45 { return .exam }
        if w >= 1.35 { return .dictation }
        if w >= 1.25 { return .quiz }
        if w >= 1.15 { return .independent }
        return .lesson
    }
}

/// Persistent, backward-compatible customization for the 5 work-weight tiers (`0.50...3.00`).
public struct WorkWeightConfiguration: Codable, Hashable, Sendable {
    public static let standard = WorkWeightConfiguration()
    public static let minWeight: Double = 0.5
    public static let maxWeight: Double = 3.0

    public var weightsByTier: [String: Double]

    public init(weightsByTier: [String: Double] = [:]) {
        var cleaned: [String: Double] = [:]
        for tier in WorkWeightTier.allCases {
            if let raw = weightsByTier[tier.rawValue], raw.isFinite {
                let normalized = Self.clamp(raw)
                if abs(normalized - tier.defaultWeight) >= 0.005 {
                    cleaned[tier.rawValue] = normalized
                }
            }
        }
        self.weightsByTier = cleaned
    }

    public var isCustom: Bool {
        !weightsByTier.isEmpty
    }

    public func weight(for tier: WorkWeightTier) -> Double {
        guard let override = weightsByTier[tier.rawValue], override.isFinite else {
            return tier.defaultWeight
        }
        return Self.clamp(override)
    }

    public mutating func setWeight(_ value: Double, for tier: WorkWeightTier) {
        guard value.isFinite else { return }
        let normalized = Self.clamp(value)
        if abs(normalized - tier.defaultWeight) < 0.005 {
            weightsByTier.removeValue(forKey: tier.rawValue)
        } else {
            weightsByTier[tier.rawValue] = normalized
        }
    }

    public mutating func reset() {
        weightsByTier.removeAll()
    }

    public func weight(for workTypeName: String?) -> Double {
        let tier = WorkWeightTier.tier(for: workTypeName)
        return weight(for: tier)
    }

    /// Flat `[workTypeName: weight]` map ready for `GradeCalculator.groupBySubject(_:customWeights:)`.
    public var customWeightsDictionary: [String: Double] {
        guard isCustom else { return [:] }
        var map: [String: Double] = [:]
        for tier in WorkWeightTier.allCases {
            let value = weight(for: tier)
            for name in tier.workTypes {
                map[name] = value
            }
        }
        return map
    }

    private static func clamp(_ value: Double) -> Double {
        let bounded = min(maxWeight, max(minWeight, value))
        return (bounded * 20.0).rounded() / 20.0
    }
}

public struct PeriodGradeSample: Equatable, Sendable {
    public let periodAverage: Double
    public let finalGrade: Int
    public let markCount: Int

    public init(periodAverage: Double, finalGrade: Int, markCount: Int = 3) {
        self.periodAverage = periodAverage
        self.finalGrade = finalGrade
        self.markCount = markCount
    }
}

public struct CutoffInferenceResult: Equatable, Sendable {
    /// Inferred fractional cutoff in `0.50...0.75` (e.g. `0.60` -> 5 from `4.60`).
    public let cutoff: Double
    /// Number of informative `(periodAverage, finalGrade)` pairs used in voting.
    public let matchedPairs: Int

    public var thresholds: GradeThresholds {
        GradeThresholds(cutoff: cutoff)
    }

    public var minForFive: Double { 4.0 + cutoff }

    public init(cutoff: Double, matchedPairs: Int) {
        self.cutoff = cutoff
        self.matchedPairs = matchedPairs
    }
}

public struct TargetGradePlan: Equatable, Sendable {
    public let targetAverage: Double
    public let targetGrade: Int
    public let fivesNeeded: Int?
    public let foursNeeded: Int?

    public init(
        targetAverage: Double,
        targetGrade: Int,
        fivesNeeded: Int?,
        foursNeeded: Int?
    ) {
        self.targetAverage = targetAverage
        self.targetGrade = targetGrade
        self.fivesNeeded = fivesNeeded
        self.foursNeeded = foursNeeded
    }

    public var alternativeFoursLabel: String? {
        guard let foursNeeded, foursNeeded > 0 else { return nil }
        return "или \(GradeCalculator.russianFoursCount(foursNeeded))"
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

    public static func weight(
        for workTypeName: String?,
        weightConfig: WorkWeightConfiguration
    ) -> Double {
        weightConfig.weight(for: workTypeName)
    }

    public static func groupBySubject(
        _ marks: [MarkItemDTO],
        excludePeriodSummaries: Bool = true,
        weightConfig: WorkWeightConfiguration
    ) -> [SubjectGradesSummary] {
        groupBySubject(
            marks,
            excludePeriodSummaries: excludePeriodSummaries,
            weightResolver: { weightConfig.weight(for: $0) }
        )
    }

    public static func groupBySubject(
        _ marks: [MarkItemDTO],
        excludePeriodSummaries: Bool = true,
        customWeights: [String: Double] = [:]
    ) -> [SubjectGradesSummary] {
        groupBySubject(
            marks,
            excludePeriodSummaries: excludePeriodSummaries,
            weightResolver: { weight(for: $0, customWeights: customWeights) }
        )
    }

    private static func groupBySubject(
        _ marks: [MarkItemDTO],
        excludePeriodSummaries: Bool,
        weightResolver: (String?) -> Double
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
                    weight: weightResolver(typeName),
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

    /// Returns how many grades of `3` (with `workWeight`) a subject at or above `thresholds.minForFive`
    /// can absorb without dropping below the `5` threshold. Returns `0` when below `minForFive` or unable to absorb one.
    public static func safeThreesCount(
        currentMarks: [EvaluatedMark],
        thresholds: GradeThresholds,
        useWeights: Bool,
        workWeight: Double = 1.0,
        maxCount: Int = 25
    ) -> Int {
        guard !currentMarks.isEmpty, maxCount > 0 else { return 0 }
        var sumVal = 0.0
        var sumW = 0.0
        for m in currentMarks {
            let w = useWeights ? max(0.01, m.weight) : 1.0
            sumVal += Double(m.numericValue) * w
            sumW += w
        }
        guard sumW > 0, (sumVal / sumW) + 1e-9 >= thresholds.minForFive else { return 0 }
        let addW = useWeights ? max(0.01, workWeight) : 1.0
        var safe = 0
        for count in 1...maxCount {
            let cand = (sumVal + Double(count * 3) * addW) / (sumW + Double(count) * addW)
            if cand + 1e-9 >= thresholds.minForFive {
                safe = count
            } else {
                break
            }
        }
        return safe
    }

    public static func safeThreesLabel(count: Int) -> String? {
        guard count > 0 else { return nil }
        if count == 1 { return "Выдержит одну «3»" }
        let mod100 = count % 100
        let mod10 = count % 10
        let noun: String
        if (11...14).contains(mod100) {
            noun = "троек"
        } else {
            switch mod10 {
            case 1: noun = "тройку"
            case 2, 3, 4: noun = "тройки"
            default: noun = "троек"
            }
        }
        return "Выдержит \(count) \(noun)"
    }

    /// Computes needed `5`s and (when current average is below `targetAverage` and `targetAverage < 4.0`)
    /// also alternative `4`s needed to reach `targetAverage`.
    public static func targetPlan(
        currentMarks: [EvaluatedMark],
        targetAverage: Double,
        thresholds: GradeThresholds,
        useWeights: Bool,
        workWeight: Double = 1.0,
        maxCount: Int = 25
    ) -> TargetGradePlan {
        let targetGrade = thresholds.roundedGrade(for: targetAverage)
        let fives = countNeeded(
            currentMarks: currentMarks,
            addingGrade: 5,
            workWeight: workWeight,
            targetAverage: targetAverage,
            useWeights: useWeights,
            maxCount: maxCount
        )
        let currentAvg = computeAverage(currentMarks, useWeights: useWeights)
        let fours: Int?
        if let currentAvg, currentAvg + 1e-9 < 4.0, targetAverage < 4.0 - 1e-9, fives != 0 {
            fours = countNeeded(
                currentMarks: currentMarks,
                addingGrade: 4,
                workWeight: workWeight,
                targetAverage: targetAverage,
                useWeights: useWeights,
                maxCount: maxCount
            )
        } else {
            fours = nil
        }
        return TargetGradePlan(
            targetAverage: targetAverage,
            targetGrade: targetGrade,
            fivesNeeded: fives,
            foursNeeded: fours
        )
    }

    public static func russianFoursCount(_ count: Int) -> String {
        let mod100 = count % 100
        let mod10 = count % 10
        if (11...14).contains(mod100) { return "\(count) четвёрок" }
        switch mod10 {
        case 1: return "\(count) четвёрку"
        case 2, 3, 4: return "\(count) четвёрки"
        default: return "\(count) четвёрок"
        }
    }

    /// Infers the school's rounding cutoff (`0.50...0.75`, i.e. `4.50...4.75`) by voting over
    /// `(periodAverage, finalGrade)` pairs for subjects with `>= 3` marks and fractional average in `0.45...0.82`.
    /// Returns `nil` when there are no informative pairs (`frac` in `0.48...0.76`).
    public static func inferCutoff(from samples: [PeriodGradeSample]) -> CutoffInferenceResult? {
        let candidates: [Double] = [0.50, 0.55, 0.60, 0.65, 0.70, 0.75]
        var scores = Array(repeating: 0, count: candidates.count)
        var informativeCount = 0

        for sample in samples {
            guard sample.markCount >= 3,
                  (3...5).contains(sample.finalGrade),
                  sample.periodAverage.isFinite,
                  abs(sample.periodAverage - Double(sample.finalGrade)) <= 0.85 else {
                continue
            }
            let base = floor(sample.periodAverage)
            let frac = sample.periodAverage - base
            guard frac >= 0.45 && frac <= 0.82 else { continue }

            let isInformative = frac >= 0.48 && frac <= 0.76
            if isInformative { informativeCount += 1 }
            let voteWeight = isInformative ? 35 : 10

            for (idx, cut) in candidates.enumerated() {
                let predicted = (frac + 1e-7 >= cut) ? (Int(base) + 1) : Int(base)
                if predicted == sample.finalGrade {
                    scores[idx] += voteWeight
                }
            }
        }

        guard informativeCount > 0 else { return nil }

        var bestIndex = 2 // 0.60 default tie-breaker
        var bestScore = -1
        for (idx, score) in scores.enumerated() {
            if score > bestScore || (score == bestScore && abs(candidates[idx] - 0.60) < abs(candidates[bestIndex] - 0.60)) {
                bestScore = score
                bestIndex = idx
            }
        }
        return CutoffInferenceResult(cutoff: candidates[bestIndex], matchedPairs: informativeCount)
    }

    /// Builds `(periodAverage, finalGrade)` samples from period mark arrays and final marks, then infers the school cutoff.
    public static func inferCutoff(
        periodMarksByPeriod: [(periodName: String, marks: [MarkItemDTO])],
        finalMarks: [MarkItemDTO],
        useWeights: Bool = true,
        weightConfig: WorkWeightConfiguration
    ) -> CutoffInferenceResult? {
        inferCutoff(
            periodMarksByPeriod: periodMarksByPeriod,
            finalMarks: finalMarks,
            useWeights: useWeights,
            summariesBuilder: { groupBySubject($0, excludePeriodSummaries: true, weightConfig: weightConfig) }
        )
    }

    /// Builds `(periodAverage, finalGrade)` samples from period mark arrays and final marks, then infers the school cutoff.
    public static func inferCutoff(
        periodMarksByPeriod: [(periodName: String, marks: [MarkItemDTO])],
        finalMarks: [MarkItemDTO],
        useWeights: Bool = true,
        customWeights: [String: Double] = [:]
    ) -> CutoffInferenceResult? {
        inferCutoff(
            periodMarksByPeriod: periodMarksByPeriod,
            finalMarks: finalMarks,
            useWeights: useWeights,
            summariesBuilder: { groupBySubject($0, excludePeriodSummaries: true, customWeights: customWeights) }
        )
    }

    private static func canonicalPeriodTokens(_ raw: String?) -> [String] {
        let normalized = HomeworkTransferEngine.normalizeName(raw)
        guard !normalized.isEmpty else { return [] }
        let rawTokens = normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return rawTokens.map { token in
            switch token {
            case "i": return "1"
            case "ii": return "2"
            case "iii": return "3"
            case "iv": return "4"
            case "v": return "5"
            default:
                if token.hasPrefix("четв") { return "четверть" }
                if token.hasPrefix("полуг") { return "полугодие" }
                if token.hasPrefix("трим") { return "триместр" }
                if token == "год" || token.hasPrefix("годов") { return "год" }
                return token
            }
        }
    }

    private static func inferCutoff(
        periodMarksByPeriod: [(periodName: String, marks: [MarkItemDTO])],
        finalMarks: [MarkItemDTO],
        useWeights: Bool,
        summariesBuilder: ([MarkItemDTO]) -> [SubjectGradesSummary]
    ) -> CutoffInferenceResult? {
        var samples: [PeriodGradeSample] = []

        func matchesPeriod(_ markType: String?, periodTokens: [String]) -> Bool {
            guard !periodTokens.isEmpty else { return false }
            let markTokens = canonicalPeriodTokens(markType)
            guard markTokens.count >= periodTokens.count else { return false }
            if markTokens == periodTokens { return true }
            return Array(markTokens.suffix(periodTokens.count)) == periodTokens
        }

        for entry in periodMarksByPeriod {
            let periodTokens = canonicalPeriodTokens(entry.periodName)
            guard !periodTokens.isEmpty else { continue }

            let summaries = summariesBuilder(entry.marks)
            let bySubject = Dictionary(uniqueKeysWithValues: summaries.map {
                (HomeworkTransferEngine.normalizeName($0.subjectName), $0)
            })

            var finalsBySubject: [String: Int] = [:]
            for mark in entry.marks where mark.isPeriodSummaryGrade {
                guard let val = mark.numericValue, matchesPeriod(mark.estimateTypeName, periodTokens: periodTokens) else {
                    continue
                }
                let key = HomeworkTransferEngine.normalizeName(mark.subjectName)
                if !key.isEmpty { finalsBySubject[key] = val }
            }
            for mark in finalMarks {
                guard let val = mark.numericValue, matchesPeriod(mark.estimateTypeName, periodTokens: periodTokens) else {
                    continue
                }
                let key = HomeworkTransferEngine.normalizeName(mark.subjectName)
                if !key.isEmpty, finalsBySubject[key] == nil {
                    finalsBySubject[key] = val
                }
            }

            for (subjectKey, finalGrade) in finalsBySubject {
                guard let summary = bySubject[subjectKey],
                      summary.evaluatedMarks.count >= 3,
                      let avg = summary.displayedAverage(useWeights: useWeights) else {
                    continue
                }
                samples.append(PeriodGradeSample(
                    periodAverage: avg,
                    finalGrade: finalGrade,
                    markCount: summary.evaluatedMarks.count
                ))
            }
        }

        return inferCutoff(from: samples)
    }
}
