import XCTest
@testable import DiaryCore

final class LessonHistoryTests: XCTestCase {
    let course = StudiedSubject(id: 5, name: "Физика")
    let now = CalendarDay(year: 2026, month: 12, day: 14)

    func testHistoryFiltersByCourseAndDateAndKeepsBothLessonsInOrder() {
        let earlier = HomeworkLessonDTO(identity: IdentityDTO(id: 11), number: 2, datetimeFrom: "14.12.2026 10:00",
            subjectId: 5, contentName: "Скорость")
        let updated = HomeworkLessonDTO(identity: IdentityDTO(id: 11), number: 2, datetimeFrom: "14.12.2026 10:00",
            subjectId: 5, contentName: "Ускорение")
        let later = HomeworkLessonDTO(number: 3, datetimeFrom: "14.12.2026 11:00",
            subjectName: " ФИЗИКА ", contentName: "Сила")
        let future = HomeworkLessonDTO(number: 1, datetimeFrom: "15.12.2026", subjectId: 5, contentName: "Энергия")
        let unrelated = HomeworkLessonDTO(number: 1, datetimeFrom: "14.12.2026", subjectId: 8,
            subjectName: "Физика", contentName: "Другая группа")
        let blank = HomeworkLessonDTO(number: 1, datetimeFrom: "13.12.2026", subjectId: 5)
        let rows = LessonHistoryEntry.entries(from: [earlier, future, unrelated, later, later, blank, updated],
                                               for: course, through: now)
        XCTAssertEqual(rows.map(\.number), [3, 2])
        XCTAssertEqual(rows.map(\.topic), ["Сила", "Ускорение"])
    }

    func testSearchUsesTopicsDescriptionsAssignmentsAndAttachmentsWithoutDuplicateText() throws {
        let file = AttachmentFileDTO(fileName: "Практикум.pdf", uuid: "fixture")
        let task = HomeworkTaskDTO(files: [file], taskName: "Решить № 72https://example.org/lab")
        let lesson = HomeworkLessonDTO(number: 1, datetimeFrom: now.ruShortString, subjectId: 5,
            contentName: "Полёт тела", contentDescription: "  полет   тела ",
            contentAdditionalMaterial: "Параграф 10", tasks: [task, task])
        let rows = LessonHistoryEntry.entries(from: [lesson], for: course, through: now)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.details, ["Параграф 10"])
        XCTAssertEqual(row.assignments.count, 1)
        XCTAssertEqual(row.assignments.first?.text, "Решить № 72")
        XCTAssertEqual(row.assignments.first?.urls.first?.host, "example.org")
        XCTAssertTrue(row.copyText.contains("№ 72 https://example.org/lab"))
        XCTAssertTrue(row.copyText.contains(file.displayName))
        XCTAssertEqual(LessonHistoryEntry.search("  ПОЛЕТ    практикум 72", in: rows).count, 1)
        XCTAssertEqual(LessonHistoryEntry.search("параграф", in: rows).count, 1)
        XCTAssertEqual(LessonHistoryEntry.search("физика", in: rows).count, 0)
        XCTAssertEqual(LessonHistoryEntry.search("   ", in: rows).count, 1)
    }

    func testResourceTextRetainsProseAndRemovesStandaloneLinksAndPlaceholders() {
        XCTAssertEqual(HomeworkTextFormatter.bodyBesideResources("https://example.org/task"), "")
        XCTAssertEqual(HomeworkTextFormatter.bodyBesideResources("Нет данных"), "")
        XCTAssertEqual(HomeworkTextFormatter.bodyBesideResources("Читатьhttps://example.org/1 и https://example.org/2 повторить"),
                       "Читать и повторить")
        XCTAssertEqual(HomeworkTextFormatter.bodyBesideResources("Задача 4.\nДоказать теорему."), "Задача 4.\nДоказать теорему.")
    }
}
