import XCTest
@testable import DiaryCore

final class SchoolDayTests: XCTestCase {
    let monday = CalendarDay(year: 2026, month: 12, day: 7)

    func lesson(_ day: Int, _ subject: String = "Алгебра", order: Int = 1, tasks: [String] = []) -> HomeworkLessonDTO {
        let date = monday.addingDays(day).ruShortString
        return HomeworkLessonDTO(number: order, datetimeFrom: date + " 09:00:00", datetimeTo: date + " 09:35:00",
                                 subjectName: subject, tasks: tasks.map { HomeworkTaskDTO(taskName: $0) })
    }

    func testDateAndWeekBoundaries() {
        XCTAssertNil(CalendarDay.parse("29.02.2026"))
        XCTAssertNil(CalendarDay.parse("2026-02-30T11:00:00"))
        XCTAssertEqual(CalendarDay.parse("29.02.2028 09:00:00")?.isoString, "2028-02-29")
        let week = CalendarDay(year: 2027, month: 1, day: 1).week
        XCTAssertEqual(week.first?.isoString, "2026-12-28")
        XCTAssertEqual(week.last?.isoString, "2027-01-03")
        XCTAssertEqual(DiaryDates.timeString("2026-12-07T06:00:00Z"), "09:00")
    }

    func testScheduledDayBeforeLaterRealLessonAndReplacement() {
        let slot = TimetableItem(number: 3, datetimeFrom: "09.12.2026 10:35:00", datetimeTo: "09.12.2026 11:20:00", subjectId: 4, subjectName: "Алгебра")
        let lessons = [lesson(0, tasks: ["№ 3"]), lesson(7)]
        let initial = HomeworkTransferEngine.buildLessonIndex(lessons: lessons, timetable: [slot])
        let target = HomeworkTransferEngine.resolveTargetLesson(index: initial, subjectId: 4, subjectName: "Алгебра", issuedDate: monday)
        XCTAssertEqual(target, TargetLessonResolution(date: monday.addingDays(2), lessonNumber: 3))
        let revised = HomeworkTransferEngine.buildLessonIndex(lessons: lessons + [lesson(2, "История")], timetable: [slot])
        XCTAssertEqual(HomeworkTransferEngine.resolveTargetLesson(index: revised, subjectId: 4, subjectName: "Алгебра", issuedDate: monday).date, monday.addingDays(7))
        XCTAssertEqual(revised.slots(on: monday.addingDays(9)).first?.subjectName, "Алгебра")
    }

    func testHolidayAndShortLesson() throws {
        let holiday = PeriodItemDTO(identity: IdentityDTO(id: 12), name: "Каникулы", dateFrom: "08.12.2026", dateTo: "13.12.2026")
        let slot = TimetableItem(number: 3, datetimeFrom: "09.12.2026 10:35:00", datetimeTo: "09.12.2026 11:20:00", subjectId: 4, subjectName: "Алгебра")
        let projection = DiaryCalendar(lessons: [lesson(0, tasks: ["№ 3"])], timetable: [slot], periods: [holiday], range: monday...monday.addingDays(10), educationId: 1, transfer: true)
        XCTAssertTrue(projection.schedule.slots(on: monday.addingDays(2)).isEmpty)
        let first = try XCTUnwrap(projection.schedule.slots(on: monday).first)
        XCTAssertEqual(first.effectiveEnd - first.startMinutes, 35)
        XCTAssertEqual(projection.preview(for: monday, completed: []).due, monday.addingDays(7))
        XCTAssertEqual(projection.plan[monday.addingDays(7)]?.totalCount, 1)
    }

    func testEmptyNextSchoolDayDoesNotBorrowHomework() throws {
        let lessons = [lesson(4, tasks: ["Сегодня"]), lesson(7, "История"), lesson(8, tasks: ["Позже"])]
        let projection = DiaryCalendar(lessons: lessons, timetable: [], periods: [], range: monday...monday.addingDays(9), educationId: 1, transfer: false)
        let next = projection.preview(for: monday.addingDays(4), completed: [])
        XCTAssertEqual(next.due, monday.addingDays(7))
        XCTAssertTrue(next.tasks.isEmpty)
        let snapshot = SharedDiarySnapshot(educationId: 1, studentName: "Тест", groupName: "9", todayIsoDate: next.day.isoString,
            todayLessons: next.lessons, tomorrowTitle: next.due.ruShortDateTitle, tomorrowIsoDate: next.due.isoString,
            tomorrowRemainingCount: 0, tomorrowTotalCount: 0, tomorrowTasks: [], overallAverageText: nil,
            overallAverageValue: nil, topSubjectAverages: [:], upcoming: [projection.preview(for: next.due, completed: [])])
        let rollover = try XCTUnwrap(snapshot.forDay(next.due))
        XCTAssertEqual(rollover.todayLessons.first?.subjectName, "История")
        XCTAssertEqual(rollover.tomorrowTasks.first?.text, "Позже")
        XCTAssertNil(snapshot.forDay(monday.addingDays(10)))
    }

    func testTaskTotalsAndHiddenTasks() throws {
        let lessons = [lesson(0, order: 3, tasks: (1...8).map { "№ \($0)" }), lesson(0, "Физика")]
        let projection = DiaryCalendar(lessons: lessons, timetable: [], periods: [], range: monday...monday, educationId: 1, transfer: false)
        XCTAssertEqual(projection.days[monday]?.items.map(\.order), [1, 3])
        let all = try XCTUnwrap(projection.plan[monday])
        XCTAssertEqual(all.totalCount, 8)
        let completed = Set(all.tasks.prefix(7).map(\.id))
        let filtered = all.marking(completed).displaying(.hide)
        XCTAssertEqual(filtered.completedCount, 7)
        XCTAssertEqual(filtered.tasks.count, 1)
        let preview = projection.preview(for: monday.addingDays(-1), completed: completed)
        XCTAssertEqual(preview.remaining, 1)
        XCTAssertEqual(preview.tasks.first { !$0.isCompleted }?.id, filtered.tasks.first?.id)
        XCTAssertEqual(projection.summary(on: monday, completed: [])?.remainingCount, 8)
    }

    func testRefreshDropsRemovedLessonsAndKeepsOutsideRange() {
        let interval = monday...monday.addingDays(2)
        let result = DiaryCalendar.replacing(interval, in: [lesson(-1), lesson(0), lesson(1), lesson(4)], with: [lesson(1, "Физика")])
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.filter { CalendarDay.parse($0.datetimeFrom) == monday.addingDays(1) }.first?.subjectName, "Физика")
        XCTAssertFalse(result.contains { CalendarDay.parse($0.datetimeFrom) == monday })
    }

    func testThresholdsAndForecast() {
        XCTAssertEqual(GradeThresholds().minForFive, 4.60)
        let high = GradeThresholds(cutoff: 0.80)
        XCTAssertEqual(high.roundedGrade(for: 4.799), 4)
        XCTAssertEqual(high.roundedGrade(for: 4.80), 5)
        let marks = [EvaluatedMark(id: "a", numericValue: 4, weight: 1.0, workTypeName: "Тест")]
        XCTAssertNil(GradeCalculator.countNeeded(currentMarks: marks, addingGrade: 4, workWeight: 1, targetAverage: 4.6, useWeights: false))
        XCTAssertEqual(GradeCalculator.countNeeded(currentMarks: marks, addingGrade: 5, workWeight: 1.5, targetAverage: 4.6, useWeights: true), 1)
    }

    func testMoneyAndConflictingServerResponses() throws {
        let accounts = ["A", "B"].map { FoodAccountDTO(id: $0, accountTypeId: "1", accountTypeName: $0, customerName: "", balanceText: "25,50") }
        let amount = try XCTUnwrap(FoodTransfer.parseAmount("25,50"))
        try FoodTransfer.validate(from: "A", to: "B", amount: amount, accounts: accounts)
        for invalid in ["0", "-2", "5,456", "3.1.2", "12 ₽", "1e5", "1000000.01"] { XCTAssertNil(FoodTransfer.parseAmount(invalid)) }
        XCTAssertThrowsError(try FoodTransfer.validate(from: "A", to: "B", amount: 26, accounts: accounts))
        XCTAssertThrowsError(try FoodTransfer.validate(from: "A", to: "A", amount: amount, accounts: accounts))
        XCTAssertThrowsError(try FoodTransfer.validate(from: "A", to: "C", amount: amount, accounts: accounts))
        for response in [#"{"errorCode":2,"data":{"success":true}}"#, #"{"success":true,"data":{"success":false}}"#, #"{"transactionId":null}"#, "{}"] {
            XCTAssertThrowsError(try FoodTransfer.checkResponse(Data(response.utf8)))
        }
        try FoodTransfer.checkResponse(Data(#"{"data":{"errorCode":0,"transactionId":"421"}}"#.utf8))
    }
}
