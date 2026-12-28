import Foundation

/// Structured chronological columns for quarterly, trimester, half-year, annual, exam, and final grades.
public enum FinalPeriodColumn: Hashable, Comparable, Identifiable, Sendable {
    case quarter(Int)
    case trimester(Int)
    case halfYear(Int)
    case year
    case exam
    case final

    public var id: String {
        switch self {
        case .quarter(let n): return "q_\(n)"
        case .trimester(let n): return "t_\(n)"
        case .halfYear(let n): return "h_\(n)"
        case .year: return "year"
        case .exam: return "exam"
        case .final: return "final"
        }
    }

    public var shortTitle: String {
        switch self {
        case .quarter(let n): return Self.roman(n)
        case .trimester(let n): return "\(Self.roman(n)) тр."
        case .halfYear(let n): return "\(Self.roman(n)) п/г"
        case .year: return "Год"
        case .exam: return "Экз"
        case .final: return "Итог"
        }
    }

    public var fullTitle: String {
        switch self {
        case .quarter(let n): return "\(Self.roman(n)) четверть"
        case .trimester(let n): return "\(Self.roman(n)) триместр"
        case .halfYear(let n): return "\(Self.roman(n)) полугодие"
        case .year: return "Годовая"
        case .exam: return "Экзамен"
        case .final: return "Итоговая"
        }
    }

    /// True for recurring teaching periods (quarters, trimesters, half-years) used for period-to-period trend deltas.
    public var isRegularPeriod: Bool {
        switch self {
        case .quarter, .trimester, .halfYear:
            return true
        case .year, .exam, .final:
            return false
        }
    }

    private var sortRank: (Int, Int) {
        switch self {
        case .quarter(let n): return (0, n)
        case .trimester(let n): return (1, n)
        case .halfYear(let n): return (2, n)
        case .year: return (3, 0)
        case .exam: return (4, 0)
        case .final: return (5, 0)
        }
    }

    public static func < (lhs: FinalPeriodColumn, rhs: FinalPeriodColumn) -> Bool {
        lhs.sortRank < rhs.sortRank
    }

    private static func roman(_ number: Int) -> String {
        switch number {
        case 1: return "I"
        case 2: return "II"
        case 3: return "III"
        case 4: return "IV"
        default: return String(number)
        }
    }

    /// Parses a final-grade column from `MarkItemDTO`, prioritizing explicit Russian period names
    /// before falling back to St. Petersburg portal `estimate_type_code` (`3002...3013`, `23...35`).
    public static func parse(from mark: MarkItemDTO) -> FinalPeriodColumn? {
        if let rawName = mark.estimateTypeName, let parsed = parse(typeName: rawName) {
            return parsed
        }
        if let rawCode = mark.estimateTypeCode?.trimmingCharacters(in: .whitespacesAndNewlines),
           let code = Int(rawCode) {
            return parse(typeCode: code)
        }
        return nil
    }

    public static func parse(typeName raw: String) -> FinalPeriodColumn? {
        let low = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
        guard !low.isEmpty else { return nil }

        let tokens = low.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let ordinal = extractOrdinal(from: tokens)

        if low.contains("четв") {
            if let n = ordinal, (1...4).contains(n) {
                return .quarter(n)
            }
            return nil
        }
        if low.contains("трим") {
            if let n = ordinal, (1...3).contains(n) {
                return .trimester(n)
            }
            return nil
        }
        if low.contains("полуг") || low.contains("п/г") || (tokens.contains("п") && tokens.contains("г")) {
            if let n = ordinal, (1...2).contains(n) {
                return .halfYear(n)
            }
            return nil
        }
        if low.contains("экзамен") || tokens.contains("экз") {
            return .exam
        }
        if low.contains("годов") || low.contains("за год") || low == "год" || tokens.contains("год") {
            return .year
        }
        if low.contains("итогов") || low == "итог" || low.hasPrefix("итог ") || low.contains("аттестац") {
            return .final
        }
        return nil
    }

    public static func parse(typeCode code: Int) -> FinalPeriodColumn? {
        switch code {
        case 3002, 23: return .quarter(1)
        case 3003, 24: return .quarter(2)
        case 3004, 25: return .quarter(3)
        case 3005, 26: return .quarter(4)
        case 3006, 27: return .halfYear(1)
        case 3007, 28: return .halfYear(2)
        case 3008, 3011, 29, 34: return .year
        case 3009, 30, 31: return .exam
        case 3010, 3012, 3013, 32, 33, 35: return .final
        default: return nil
        }
    }

    private static func extractOrdinal(from tokens: [String]) -> Int? {
        for token in tokens {
            switch token {
            case "1", "i", "первая", "первый", "первое", "1я", "1й", "1е": return 1
            case "2", "ii", "вторая", "второй", "второе", "2я", "2й", "2е": return 2
            case "3", "iii", "третья", "третий", "третье", "3я", "3й", "3е": return 3
            case "4", "iv", "четвертая", "четвертый", "четвертое", "4я", "4й", "4е": return 4
            default: continue
            }
        }
        return nil
    }
}

public struct FinalReportCell: Hashable, Sendable {
    public let column: FinalPeriodColumn
    public let mark: MarkItemDTO

    public init(column: FinalPeriodColumn, mark: MarkItemDTO) {
        self.column = column
        self.mark = mark
    }

    public var numericValue: Int? {
        mark.numericValue
    }

    public var displayText: String {
        if let num = numericValue {
            return String(num)
        }
        let name = mark.estimateValueName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        let code = mark.estimateValueCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let slash = code.firstIndex(of: "/") {
            let head = String(code[..<slash]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty { return head }
        }
        return code.isEmpty ? "—" : code
    }
}

public struct FinalReportRow: Identifiable, Hashable, Sendable {
    public var id: String { subjectName }
    public let subjectName: String
    public let cellsByColumn: [FinalPeriodColumn: FinalReportCell]
    public let orderedCells: [FinalReportCell]

    public init(subjectName: String, cellsByColumn: [FinalPeriodColumn: FinalReportCell]) {
        self.subjectName = subjectName
        self.cellsByColumn = cellsByColumn
        self.orderedCells = cellsByColumn.values.sorted { $0.column < $1.column }
    }

    public func cell(for column: FinalPeriodColumn) -> FinalReportCell? {
        cellsByColumn[column]
    }

    public var latestColumn: FinalPeriodColumn? {
        orderedCells.last?.column
    }

    public var latestNumericGrade: Int? {
        orderedCells.last?.numericValue
    }

    /// Numeric delta between the latest closed regular period and the immediately preceding regular period
    /// for this subject (`+1` for `4 -> 5`, `-1` for `5 -> 4`, `0` if unchanged, `nil` if fewer than 2 regular periods).
    public var trendDelta: Int? {
        let regularNumeric = orderedCells.filter { $0.column.isRegularPeriod && $0.numericValue != nil }
        guard regularNumeric.count >= 2,
              let current = regularNumeric[regularNumeric.count - 1].numericValue,
              let previous = regularNumeric[regularNumeric.count - 2].numericValue else {
            return nil
        }
        return current - previous
    }
}

public struct FinalPeriodSummary: Equatable, Sendable {
    public let column: FinalPeriodColumn
    public let previousColumn: FinalPeriodColumn?
    public let count5: Int
    public let count4: Int
    public let count3: Int
    public let count2: Int
    public let totalGraded: Int
    public let average: Double?
    public let improvedCount: Int
    public let declinedCount: Int

    public init(
        column: FinalPeriodColumn,
        previousColumn: FinalPeriodColumn?,
        count5: Int,
        count4: Int,
        count3: Int,
        count2: Int,
        totalGraded: Int,
        average: Double?,
        improvedCount: Int,
        declinedCount: Int
    ) {
        self.column = column
        self.previousColumn = previousColumn
        self.count5 = count5
        self.count4 = count4
        self.count3 = count3
        self.count2 = count2
        self.totalGraded = totalGraded
        self.average = average
        self.improvedCount = improvedCount
        self.declinedCount = declinedCount
    }

    public var statusBadge: String? {
        guard totalGraded > 0 else { return nil }
        if count5 == totalGraded { return "Отличник" }
        if count3 == 0 && count2 == 0 && count4 > 0 { return "Хорошист" }
        return nil
    }
}

/// Complete, share-ready report card grid ordered left-to-right (`I -> II -> III -> IV` + optional `Год/Экз/Итог`).
public struct FinalReportCard: Equatable, Sendable {
    public let columns: [FinalPeriodColumn]
    public let rows: [FinalReportRow]
    public let activeSummaryColumn: FinalPeriodColumn?
    public let activeSummary: FinalPeriodSummary?

    public init(
        columns: [FinalPeriodColumn],
        rows: [FinalReportRow],
        activeSummaryColumn: FinalPeriodColumn?,
        activeSummary: FinalPeriodSummary?
    ) {
        self.columns = columns
        self.rows = rows
        self.activeSummaryColumn = activeSummaryColumn
        self.activeSummary = activeSummary
    }

    public var isEmpty: Bool { rows.isEmpty }

    public func summary(for column: FinalPeriodColumn) -> FinalPeriodSummary {
        let regularColumns = columns.filter(\.isRegularPeriod)
        let prevColumn: FinalPeriodColumn?
        if let idx = regularColumns.firstIndex(of: column), idx > 0 {
            prevColumn = regularColumns[idx - 1]
        } else if !column.isRegularPeriod, let idx = columns.firstIndex(of: column), idx > 0 {
            prevColumn = columns[..<idx].last(where: { col in
                rows.contains(where: { $0.cell(for: col)?.numericValue != nil })
            })
        } else {
            prevColumn = nil
        }

        var count5 = 0
        var count4 = 0
        var count3 = 0
        var count2 = 0
        var total = 0
        var sum = 0
        var improved = 0
        var declined = 0

        for row in rows {
            guard let val = row.cell(for: column)?.numericValue else { continue }
            total += 1
            sum += val
            switch val {
            case 5: count5 += 1
            case 4: count4 += 1
            case 3: count3 += 1
            case 2, 1: count2 += 1
            default: break
            }
            if let prevColumn, let prevVal = row.cell(for: prevColumn)?.numericValue {
                if val > prevVal { improved += 1 }
                else if val < prevVal { declined += 1 }
            }
        }

        let avg = total > 0 ? Double(sum) / Double(total) : nil
        return FinalPeriodSummary(
            column: column,
            previousColumn: prevColumn,
            count5: count5,
            count4: count4,
            count3: count3,
            count2: count2,
            totalGraded: total,
            average: avg,
            improvedCount: improved,
            declinedCount: declined
        )
    }

    public static func build(from marks: [MarkItemDTO], periods: [PeriodItemDTO] = []) -> FinalReportCard {
        var displayNames: [String: String] = [:]
        var cellsBySubject: [String: [FinalPeriodColumn: FinalReportCell]] = [:]
        var presentColumns = Set<FinalPeriodColumn>()

        for mark in marks {
            let cleanedSubject = mark.subjectName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            guard !cleanedSubject.isEmpty else { continue }
            guard let column = FinalPeriodColumn.parse(from: mark) else { continue }
            let hasValue = mark.numericValue != nil
                || !(mark.estimateValueName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                || !(mark.estimateValueCode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            guard hasValue else { continue }

            let subjectKey = HomeworkTransferEngine.normalizeName(cleanedSubject)
            if displayNames[subjectKey] == nil {
                displayNames[subjectKey] = cleanedSubject
            }
            presentColumns.insert(column)

            let candidate = FinalReportCell(column: column, mark: mark)
            if let existing = cellsBySubject[subjectKey]?[column] {
                if isNewerMark(candidate.mark, than: existing.mark) {
                    cellsBySubject[subjectKey, default: [:]][column] = candidate
                }
            } else {
                cellsBySubject[subjectKey, default: [:]][column] = candidate
            }
        }

        // Also inspect period list metadata if present to recognize standard quarter/trimester/half-year cadence.
        let periodColumns = Set(periods.compactMap { period -> FinalPeriodColumn? in
            guard !period.isVacation else { return nil }
            return FinalPeriodColumn.parse(typeName: period.name)
        })

        let hasQuarter = presentColumns.contains { if case .quarter = $0 { return true }; return false }
            || (presentColumns.isEmpty && periodColumns.contains { if case .quarter = $0 { return true }; return false })
        let hasTrimester = presentColumns.contains { if case .trimester = $0 { return true }; return false }
            || (!hasQuarter && presentColumns.isEmpty && periodColumns.contains { if case .trimester = $0 { return true }; return false })
        let hasHalfYear = presentColumns.contains { if case .halfYear = $0 { return true }; return false }
            || (!hasQuarter && !hasTrimester && presentColumns.isEmpty && periodColumns.contains { if case .halfYear = $0 { return true }; return false })

        var columnsSet = presentColumns
        if hasQuarter {
            for q in 1...4 { columnsSet.insert(.quarter(q)) }
        }
        if hasTrimester {
            for t in 1...3 { columnsSet.insert(.trimester(t)) }
        }
        if hasHalfYear {
            for h in 1...2 { columnsSet.insert(.halfYear(h)) }
        }
        let sortedColumns = columnsSet.sorted()

        let ruLocale = Locale(identifier: "ru_RU")
        let sortedKeys = cellsBySubject.keys.sorted { lhs, rhs in
            let lName = displayNames[lhs] ?? lhs
            let rName = displayNames[rhs] ?? rhs
            return lName.compare(rName, options: [.caseInsensitive, .diacriticInsensitive], locale: ruLocale) == .orderedAscending
        }

        let rows = sortedKeys.map { key in
            FinalReportRow(
                subjectName: displayNames[key] ?? key,
                cellsByColumn: cellsBySubject[key] ?? [:]
            )
        }

        // Active summary column: latest column that actually has at least 1 grade.
        let activeColumn = sortedColumns.last { col in
            rows.contains { $0.cell(for: col)?.numericValue != nil }
        } ?? sortedColumns.last { col in
            rows.contains { $0.cell(for: col) != nil }
        }

        let preliminary = FinalReportCard(
            columns: sortedColumns,
            rows: rows,
            activeSummaryColumn: activeColumn,
            activeSummary: nil
        )
        let activeSummary = activeColumn.map { preliminary.summary(for: $0) }
        return FinalReportCard(
            columns: sortedColumns,
            rows: rows,
            activeSummaryColumn: activeColumn,
            activeSummary: activeSummary
        )
    }

    private static func isNewerMark(_ candidate: MarkItemDTO, than existing: MarkItemDTO) -> Bool {
        let dc = candidate.day ?? CalendarDay(year: 1970, month: 1, day: 1)
        let de = existing.day ?? CalendarDay(year: 1970, month: 1, day: 1)
        if dc != de { return dc > de }
        return candidate.id >= existing.id
    }
}
