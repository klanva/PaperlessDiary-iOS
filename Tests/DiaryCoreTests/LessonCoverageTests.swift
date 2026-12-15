import Foundation
import XCTest
@testable import DiaryCore

final class LessonCoverageTests: XCTestCase {
    let first = CalendarDay(year: 2026, month: 12, day: 28)

    func testMissingAndConfirmedEmptyDaysStayDistinct() {
        let week = first.week
        let calendar = DiaryCalendar(lessons: [], timetable: [], periods: [], range: first...week[6],
                                     educationId: 7, transfer: true)
        var coverage = LessonCoverage()
        XCTAssertEqual(coverage.availability(for: [first], in: calendar), .missing)
        coverage.record(first...first)
        XCTAssertEqual(coverage.availability(for: [first], in: calendar), .complete)
        XCTAssertEqual(coverage.availability(for: [first], in: nil), .missing)
        XCTAssertEqual(coverage.availability(for: week, in: calendar), .missing)
        coverage.record(week[4]...week[6])
        XCTAssertFalse(coverage.contains(week[3]))
        coverage.record(week[1]...week[3])
        XCTAssertEqual(coverage.availability(for: week, in: calendar), .complete)
        coverage.record(week[1]...week[4])
        var whole = LessonCoverage()
        whole.record(first...week[6])
        XCTAssertEqual(coverage, whole)
    }

    func testTimetableCanBeReadWhileHomeworkIsUnavailable() {
        let item = TimetableItem(number: 3, datetimeFrom: "28.12.2026 10:35:00",
                                 datetimeTo: "28.12.2026 11:20:00", subjectId: 4, subjectName: "Алгебра")
        let diary = DiaryCalendar(lessons: [], timetable: [item], periods: [],
                                  range: first...first.addingDays(6), educationId: 7, transfer: true)
        var coverage = LessonCoverage()
        XCTAssertEqual(coverage.availability(for: [first], in: diary), .partial)
        XCTAssertEqual(coverage.availability(for: first.week, in: diary), .partial)
        coverage.record(first...first)
        XCTAssertEqual(coverage.availability(for: first.week, in: diary), .partial)
        XCTAssertEqual(coverage.availability(for: [first], in: diary), .complete)
        XCTAssertEqual(coverage.availability(for: [], in: diary), .missing)
    }

    func testWidgetsAndSiriDistinguishTimetableOnlyFromConfirmedNoHomework() {
        let tuesday = first.addingDays(1)
        let item = TimetableItem(number: 3, datetimeFrom: "29.12.2026 10:35:00",
                                 datetimeTo: "29.12.2026 11:20:00", subjectId: 4, subjectName: "Алгебра")
        func preview(_ coverage: LessonCoverage) -> SharedDayPreview {
            DiaryCalendar(lessons: [], timetable: [item], periods: [], range: first...first.addingDays(6),
                          educationId: 7, transfer: true, coverage: coverage).preview(for: first, completed: [])
        }
        var coverage = LessonCoverage()
        coverage.record(first...first)
        XCTAssertEqual(preview(coverage).due, tuesday)
        XCTAssertEqual(preview(coverage).homeworkAvailable, false)
        coverage.record(tuesday...tuesday)
        XCTAssertEqual(preview(coverage).homeworkAvailable, true)
        XCTAssertTrue(preview(coverage).tasks.isEmpty)
    }

    @MainActor
    func testColdStartPreservesEmptyRepliesGapsAndStudentScope() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LocalCacheStore(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        var coverage = LessonCoverage()
        coverage.record(first...first.addingDays(6))
        coverage.record(first.addingDays(25)...first.addingDays(28))
        await store.saveLessons([], educationId: 7, coverage: coverage)
        let reopened = LocalCacheStore(baseDirectory: directory)
        let saved = await reopened.studentData(educationId: 7)
        XCTAssertTrue(saved.lessons.isEmpty)
        XCTAssertTrue(saved.coverage.contains(first.addingDays(6)))
        XCTAssertFalse(saved.coverage.contains(first.addingDays(12)))
        XCTAssertTrue(saved.coverage.contains(first.addingDays(27)))
        let other = await reopened.studentData(educationId: 8)
        XCTAssertTrue(other.coverage.isEmpty)
        await reopened.clearAll()
        let cleared = await reopened.studentData(educationId: 7)
        XCTAssertTrue(cleared.coverage.isEmpty)
    }

    @MainActor
    func testOlderArrayRemainsReadableWithoutGuessingItsDateRange() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LocalCacheStore(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lesson = HomeworkLessonDTO(number: 1, datetimeFrom: "28.12.2026 09:00", subjectName: "История")
        try JSONEncoder().encode([lesson]).write(to: directory.appendingPathComponent("scope_lessons_7.json"))
        let old = await store.studentData(educationId: 7)
        XCTAssertEqual(old.lessons.first?.subjectName, "История")
        XCTAssertTrue(old.coverage.isEmpty)
        var coverage = old.coverage
        coverage.record(first...first)
        await store.saveLessons(old.lessons, educationId: 7, coverage: coverage)
        let fresh = await store.studentData(educationId: 7)
        XCTAssertEqual(fresh.lessons.first?.subjectName, "История")
        XCTAssertTrue(fresh.coverage.contains(first))
    }
}
