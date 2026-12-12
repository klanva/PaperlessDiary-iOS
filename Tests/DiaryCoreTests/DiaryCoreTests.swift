import XCTest
@testable import DiaryCore

final class DiaryCoreTests: XCTestCase {

    func testCurrentSchoolWeekBoundsSundayAdvancesToNextMonday() {
        let saturday = CalendarDay(year: 2026, month: 12, day: 12)
        let satBounds = HomeworkTransferEngine.currentSchoolWeekBounds(today: saturday)
        XCTAssertEqual(satBounds.monday, CalendarDay(year: 2026, month: 12, day: 7))
        XCTAssertEqual(satBounds.sunday, CalendarDay(year: 2026, month: 12, day: 13))

        let sunday = CalendarDay(year: 2026, month: 12, day: 13)
        let sunBounds = HomeworkTransferEngine.currentSchoolWeekBounds(today: sunday)
        XCTAssertEqual(sunBounds.monday, CalendarDay(year: 2026, month: 12, day: 14))
        XCTAssertEqual(sunBounds.sunday, CalendarDay(year: 2026, month: 12, day: 20))
    }

    func testScheduleDeduplicationPrefersMostFrequentGrid() {
        let stale = TimetableItem(
            number: 2,
            datetimeFrom: "01.12.2026 10:00:00",
            datetimeTo: "01.12.2026 10:40:00",
            subjectId: 10,
            subjectName: "История",
            priority: 0
        )
        let current = TimetableItem(
            number: 2,
            datetimeFrom: "01.12.2026 10:00:00",
            datetimeTo: "01.12.2026 10:45:00",
            subjectId: 11,
            subjectName: "Физика",
            priority: 0
        )
        let normalized = HomeworkTransferEngine.normalizeTimetable([stale, current, current])
        let tuesday = normalized[1]
        XCTAssertEqual(tuesday.count, 1)
        XCTAssertEqual(tuesday[0].subjectName, "Физика")
    }

    func testNextLessonTransferAssignsHomeworkToNextRealOrScheduledLesson() {
        let monMath = HomeworkLessonDTO(
            identity: IdentityDTO(id: 1),
            number: 1,
            datetimeFrom: "07.12.2026 09:00:00",
            datetimeTo: "07.12.2026 09:45:00",
            subjectId: 168562,
            subjectName: "Алгебра",
            tasks: [HomeworkTaskDTO(taskCode: 101, taskName: "№ 412, 415")]
        )
        let wedMath = HomeworkLessonDTO(
            identity: IdentityDTO(id: 2),
            number: 3,
            datetimeFrom: "09.12.2026 11:05:00",
            datetimeTo: "09.12.2026 11:50:00",
            subjectId: 168562,
            subjectName: "Алгебра",
            tasks: []
        )
        let attachmentOnlyFri = HomeworkLessonDTO(
            identity: IdentityDTO(id: 3),
            number: 2,
            datetimeFrom: "11.12.2026 10:00:00",
            datetimeTo: "11.12.2026 10:45:00",
            subjectId: 168572,
            subjectName: "Литература",
            tasks: [HomeworkTaskDTO(files: [AttachmentFileDTO(fileName: nil, uuid: "abc-123")], taskName: nil)]
        )
        let timetable = [
            TimetableItem(number: 2, datetimeFrom: "07.12.2026 10:00:00", datetimeTo: "07.12.2026 10:45:00", subjectId: 168572, subjectName: "Литература")
        ]

        let days = HomeworkTransferEngine.buildDiaryDays(
            lessons: [monMath, wedMath, attachmentOnlyFri],
            timetable: timetable,
            startDate: CalendarDay(year: 2026, month: 12, day: 7),
            endDate: CalendarDay(year: 2026, month: 12, day: 14),
            transferToNextLesson: true
        )

        let wed = days.first(where: { $0.date == CalendarDay(year: 2026, month: 12, day: 9) })
        let mathOnWed = wed?.items.first(where: { $0.subject == "Алгебра" })
        XCTAssertNotNil(mathOnWed)
        XCTAssertEqual(mathOnWed?.isPlaceholder, false)
        XCTAssertEqual(mathOnWed?.tasks.first?.taskName, "№ 412, 415")

        let nextMon = days.first(where: { $0.date == CalendarDay(year: 2026, month: 12, day: 14) })
        let litOnMon = nextMon?.items.first(where: { $0.subject == "Литература" })
        XCTAssertNotNil(litOnMon)
        XCTAssertEqual(litOnMon?.isPlaceholder, false)
        XCTAssertEqual(litOnMon?.tasks.first?.files?.first?.displayName, "Вложение")
    }

    func testGluedURLFormattingPreservesFullURLForOpenAndStripsSchemeInDisplay() {
        let raw = "Выполнить тест по ссылкеhttps://resh.edu.ru/subject/lesson/12?mode=test."
        let fixed = HomeworkTextFormatter.fixGluedURLs(raw)
        XCTAssertTrue(fixed.contains("по ссылке https://resh.edu.ru"))
        let urls = HomeworkTextFormatter.extractURLs(from: raw)
        XCTAssertEqual(urls.first?.absoluteString, "https://resh.edu.ru/subject/lesson/12?mode=test")
        let display = HomeworkTextFormatter.displayText(from: raw)
        XCTAssertFalse(display.contains("https://"))
    }

    func testGradeWeightsAndMultiCorrectionSimulator() {
        XCTAssertEqual(GradeCalculator.weight(for: "Контрольная работа"), 1.5)
        XCTAssertEqual(GradeCalculator.weight(for: "Словарный диктант"), 1.4)
        XCTAssertEqual(GradeCalculator.weight(for: "Лабораторная работа"), 1.3)
        XCTAssertEqual(GradeCalculator.weight(for: "Самостоятельная работа"), 1.2)
        XCTAssertEqual(GradeCalculator.weight(for: "Работа на уроке"), 1.0)
        XCTAssertEqual(GradeCalculator.menuWorks.count, 8)
        XCTAssertEqual(GradeCalculator.fullWeights.count, 23)

        let marks = [
            EvaluatedMark(id: "m1", numericValue: 3, weight: 1.5, workTypeName: "Контрольная работа"),
            EvaluatedMark(id: "m2", numericValue: 4, weight: 1.0, workTypeName: "Работа на уроке")
        ]
        var sim = GradeSimulationState()
        sim.editedMarks["m1"] = 5
        let projected = GradeCalculator.simulate(baseMarks: marks, state: sim, useWeights: true)
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!, (5.0 * 1.5 + 4.0 * 1.0) / 2.5, accuracy: 0.0001)

        sim.excludedMarkIds.insert("m2")
        let onlyControl = GradeCalculator.simulate(baseMarks: marks, state: sim, useWeights: true)
        XCTAssertEqual(onlyControl!, 5.0, accuracy: 0.0001)
    }

    func testPlannerSha256AndPreparationDay() {
        XCTAssertEqual(
            PlannerEngine.sha256Hex("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        let sec = HomeworkDaySection(
            date: CalendarDay(year: 2026, month: 12, day: 14),
            items: [HomeworkDayCard(subject: "Физика", tasks: [HomeworkTaskDTO(taskName: "§12")], order: 1, issuedDate: nil)]
        )
        let sunday = CalendarDay(year: 2026, month: 12, day: 13)
        XCTAssertEqual(
            PlannerEngine.preparationDay(today: sunday, sections: [sec]),
            CalendarDay(year: 2026, month: 12, day: 14)
        )
    }

    func testDecodesRealBackendMarkAndHomeworkPayloads() throws {
        let json = """
        {
          "data": {
            "items": [
              {
                "id": 3591027223,
                "education_id": 617101,
                "lesson_id": "242203610",
                "subject_id": 168572,
                "subject_name": "Литература",
                "date": "17.10.2026",
                "estimate_value_code": "5",
                "estimate_value_name": "5",
                "estimate_type_code": 32,
                "estimate_type_name": "Работа на уроке",
                "estimate_comment": "Устный ответ"
              }
            ],
            "current": 1,
            "total_items": 1
          }
        }
        """
        let decoded = try JSONDecoder().decode(MainResponse<MarkItemDTO>.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.data.items.count, 1)
        XCTAssertEqual(decoded.data.items[0].numericValue, 5)
        XCTAssertEqual(decoded.data.items[0].lessonId, 242203610)
        XCTAssertEqual(decoded.data.items[0].estimateTypeCode, "32")
    }
}
