import Foundation
import XCTest
@testable import DiaryCore

final class FinalReportCardTests: XCTestCase {

    func testFinalPeriodColumnParsingNamesAndPortalCodes() {
        let q1ByName = MarkItemDTO(id: 1, subjectName: "Алгебра", date: "25.10.2026", estimateValueCode: "4", estimateTypeCode: "3002", estimateTypeName: "1 четверть")
        let q2ByName = MarkItemDTO(id: 2, subjectName: "Алгебра", date: "25.12.2026", estimateValueCode: "5", estimateTypeCode: "3003", estimateTypeName: "2 четверть")
        let q3ByRoman = MarkItemDTO(id: 3, subjectName: "Алгебра", date: "25.03.2027", estimateValueCode: "5", estimateTypeName: "III четв.")
        let q4ByCode = MarkItemDTO(id: 4, subjectName: "Алгебра", date: "25.05.2027", estimateValueCode: "5", estimateTypeCode: "3005", estimateTypeName: nil)
        let q1LegacyCode = MarkItemDTO(id: 5, subjectName: "Алгебра", date: "25.10.2026", estimateValueCode: "4", estimateTypeCode: "23", estimateTypeName: nil)
        let q4LegacyCode = MarkItemDTO(id: 6, subjectName: "Алгебра", date: "25.05.2027", estimateValueCode: "5", estimateTypeCode: "26", estimateTypeName: nil)
        let half1 = MarkItemDTO(id: 7, subjectName: "История", date: "25.12.2026", estimateValueCode: "5", estimateTypeCode: "3006", estimateTypeName: "1 полугодие")
        let half2 = MarkItemDTO(id: 8, subjectName: "История", date: "25.05.2027", estimateValueCode: "5", estimateTypeName: "II полугодие")
        let yearMark = MarkItemDTO(id: 9, subjectName: "Алгебра", date: "31.05.2027", estimateValueCode: "5", estimateTypeCode: "3011", estimateTypeName: "Годовая")
        let examMark = MarkItemDTO(id: 10, subjectName: "Алгебра", date: "05.06.2027", estimateValueCode: "5", estimateTypeCode: "3009", estimateTypeName: "Экзамен")
        let finalMark = MarkItemDTO(id: 11, subjectName: "Алгебра", date: "10.06.2027", estimateValueCode: "5", estimateTypeCode: "3010", estimateTypeName: "Итоговая")

        XCTAssertEqual(FinalPeriodColumn.parse(from: q1ByName), .quarter(1))
        XCTAssertEqual(FinalPeriodColumn.parse(from: q2ByName), .quarter(2))
        XCTAssertEqual(FinalPeriodColumn.parse(from: q3ByRoman), .quarter(3))
        XCTAssertEqual(FinalPeriodColumn.parse(from: q4ByCode), .quarter(4))
        XCTAssertEqual(FinalPeriodColumn.parse(from: q1LegacyCode), .quarter(1))
        XCTAssertEqual(FinalPeriodColumn.parse(from: q4LegacyCode), .quarter(4))
        XCTAssertEqual(FinalPeriodColumn.parse(from: half1), .halfYear(1))
        XCTAssertEqual(FinalPeriodColumn.parse(from: half2), .halfYear(2))
        XCTAssertEqual(FinalPeriodColumn.parse(from: yearMark), .year)
        XCTAssertEqual(FinalPeriodColumn.parse(from: examMark), .exam)
        XCTAssertEqual(FinalPeriodColumn.parse(from: finalMark), .final)

        XCTAssertEqual(FinalPeriodColumn.quarter(1).shortTitle, "I")
        XCTAssertEqual(FinalPeriodColumn.quarter(2).fullTitle, "II четверть")
        XCTAssertEqual(FinalPeriodColumn.halfYear(1).shortTitle, "I п/г")
        XCTAssertEqual(FinalPeriodColumn.trimester(2).shortTitle, "II тр.")
        XCTAssertEqual(FinalPeriodColumn.year.shortTitle, "Год")
        XCTAssertEqual(FinalPeriodColumn.exam.shortTitle, "Экз")
        XCTAssertEqual(FinalPeriodColumn.final.shortTitle, "Итог")

        // Strict chronological ordering
        let shuffled: [FinalPeriodColumn] = [.final, .quarter(4), .year, .quarter(1), .exam, .halfYear(2), .trimester(1), .quarter(2), .halfYear(1), .quarter(3)]
        XCTAssertEqual(shuffled.sorted(), [
            .quarter(1), .quarter(2), .quarter(3), .quarter(4),
            .trimester(1),
            .halfYear(1), .halfYear(2),
            .year, .exam, .final
        ])
    }

    func testQuarterReportCardChronologicalOrderTrendDeltasAndSummaryStats() throws {
        // 17 subjects in II quarter: 9 fives + 8 fours => exact mean 77/17 = 4.5294... ("Хорошист"), 4 improved from I quarter.
        let subjects: [(name: String, q1: Int, q2: Int)] = [
            ("Алгебра", 4, 5),          // +1
            ("Английский язык", 5, 5),
            ("Биология", 4, 4),
            ("Вероятность и статистика", 4, 5), // +1
            ("География", 5, 5),
            ("Геометрия", 4, 4),
            ("Информатика", 5, 5),
            ("История", 4, 5),          // +1
            ("Литература", 4, 4),
            ("ОБЗР", 5, 5),
            ("Обществознание", 4, 4),
            ("Русский язык", 4, 4),
            ("Технология", 5, 5),
            ("Физика", 4, 5),           // +1
            ("Физическая культура", 5, 5),
            ("Химия", 4, 4),
            ("Черчение", 4, 4)
        ]

        // Intentionally feed marks in REVERSED quarter order (Q2 before Q1) to verify strict left-to-right I -> II -> III -> IV sorting.
        var marks: [MarkItemDTO] = []
        var nextID = 1
        for item in subjects.reversed() {
            marks.append(MarkItemDTO(id: nextID, subjectName: item.name, date: "25.12.2026", estimateValueCode: String(item.q2), estimateTypeCode: "3003", estimateTypeName: "2 четверть"))
            nextID += 1
            marks.append(MarkItemDTO(id: nextID, subjectName: item.name, date: "25.10.2026", estimateValueCode: String(item.q1), estimateTypeCode: "3002", estimateTypeName: "1 четверть"))
            nextID += 1
        }

        let card = FinalReportCard.build(from: marks)

        // Always includes all 4 quarters in left-to-right order, without Year/Exam/Final when absent.
        XCTAssertEqual(card.columns, [.quarter(1), .quarter(2), .quarter(3), .quarter(4)])
        XCTAssertEqual(card.rows.count, 17)
        XCTAssertEqual(card.activeSummaryColumn, .quarter(2))

        // Verify left-to-right cell order and growth delta on Algebra (4 -> 5 => +1)
        let algebra = try XCTUnwrap(card.rows.first(where: { $0.subjectName == "Алгебра" }))
        XCTAssertEqual(algebra.orderedCells.map(\.column), [.quarter(1), .quarter(2)])
        XCTAssertEqual(algebra.orderedCells.map(\.displayText), ["4", "5"])
        XCTAssertEqual(algebra.cell(for: .quarter(1))?.numericValue, 4)
        XCTAssertEqual(algebra.cell(for: .quarter(2))?.numericValue, 5)
        XCTAssertNil(algebra.cell(for: .quarter(3)))
        XCTAssertNil(algebra.cell(for: .quarter(4)))
        XCTAssertEqual(algebra.latestColumn, .quarter(2))
        XCTAssertEqual(algebra.latestNumericGrade, 5)
        XCTAssertEqual(algebra.trendDelta, 1)

        // Verify summary for Q2: 9 fives, 8 fours, 0 threes, 0 twos, avg 77/17 = 4.5294, "Хорошист", 4 improved, 0 declined
        let q2Summary = try XCTUnwrap(card.activeSummary)
        XCTAssertEqual(q2Summary.column, .quarter(2))
        XCTAssertEqual(q2Summary.previousColumn, .quarter(1))
        XCTAssertEqual(q2Summary.count5, 9)
        XCTAssertEqual(q2Summary.count4, 8)
        XCTAssertEqual(q2Summary.count3, 0)
        XCTAssertEqual(q2Summary.count2, 0)
        XCTAssertEqual(q2Summary.totalGraded, 17)
        XCTAssertEqual(q2Summary.average ?? 0, 77.0 / 17.0, accuracy: 1e-6)
        XCTAssertEqual(GradeCalculator.formatAverage(q2Summary.average), "4,53")
        XCTAssertEqual(q2Summary.improvedCount, 4)
        XCTAssertEqual(q2Summary.declinedCount, 0)
        XCTAssertEqual(q2Summary.statusBadge, "Хорошист")

        // Empty future quarters III and IV produce zeroed summaries cleanly
        let q3Summary = card.summary(for: .quarter(3))
        XCTAssertEqual(q3Summary.totalGraded, 0)
        XCTAssertNil(q3Summary.average)
        XCTAssertNil(q3Summary.statusBadge)
    }

    func testOtlichnikDeclineAndHalfYearWithYearColumn() throws {
        let marks = [
            MarkItemDTO(id: 1, subjectName: "Физика", date: "25.12.2026", estimateValueCode: "5", estimateTypeName: "1 полугодие"),
            MarkItemDTO(id: 2, subjectName: "Физика", date: "25.05.2027", estimateValueCode: "5", estimateTypeName: "2 полугодие"),
            MarkItemDTO(id: 3, subjectName: "Физика", date: "31.05.2027", estimateValueCode: "5", estimateTypeName: "Годовая"),
            MarkItemDTO(id: 4, subjectName: "Химия", date: "25.12.2026", estimateValueCode: "5", estimateTypeName: "1 полугодие"),
            MarkItemDTO(id: 5, subjectName: "Химия", date: "25.05.2027", estimateValueCode: "4", estimateTypeName: "2 полугодие"),
            MarkItemDTO(id: 6, subjectName: "ОБЗР", date: "25.12.2026", estimateValueCode: "Зачёт", estimateValueName: "Зачёт", estimateTypeName: "1 полугодие")
        ]

        let card = FinalReportCard.build(from: marks)
        XCTAssertEqual(card.columns, [.halfYear(1), .halfYear(2), .year])
        XCTAssertEqual(card.activeSummaryColumn, .year)
        XCTAssertEqual(card.activeSummary?.statusBadge, "Отличник")

        let h2Summary = card.summary(for: .halfYear(2))
        XCTAssertEqual(h2Summary.count5, 1)
        XCTAssertEqual(h2Summary.count4, 1)
        XCTAssertEqual(h2Summary.declinedCount, 1)
        XCTAssertEqual(h2Summary.statusBadge, "Хорошист")

        let chem = try XCTUnwrap(card.rows.first(where: { $0.subjectName == "Химия" }))
        XCTAssertEqual(chem.trendDelta, -1)

        let obzr = try XCTUnwrap(card.rows.first(where: { $0.subjectName == "ОБЗР" }))
        XCTAssertEqual(obzr.cell(for: .halfYear(1))?.displayText, "Зачёт")
        XCTAssertNil(obzr.cell(for: .halfYear(1))?.numericValue)
    }
}
