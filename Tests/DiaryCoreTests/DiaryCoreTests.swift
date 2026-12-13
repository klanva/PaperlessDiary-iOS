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

    func testSharedSnapshotRoundTripAndLiveLessonComputation() throws {
        let suiteName = "group.com.andrewbpc.paperlessdiary.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let slots = [
            SharedLessonSlot(number: 1, subjectName: "Алгебра", startMinutes: 540, endMinutes: 585, startTimeLabel: "09:00", endTimeLabel: "09:45"),
            SharedLessonSlot(number: 2, subjectName: "Физика", startMinutes: 595, endMinutes: 640, startTimeLabel: "09:55", endTimeLabel: "10:40")
        ]
        let snap = SharedDiarySnapshot(
            studentName: "Иван И.",
            groupName: "9А",
            todayIsoDate: "2026-10-19",
            todayLessons: slots,
            tomorrowTitle: "20 октября",
            tomorrowIsoDate: "2026-10-20",
            tomorrowRemainingCount: 1,
            tomorrowTotalCount: 2,
            tomorrowTasks: [
                SharedHomeworkPreview(id: "t1", subject: "Алгебра", text: "№ 10", isCompleted: false),
                SharedHomeworkPreview(id: "t2", subject: "История", text: "§ 5", isCompleted: true)
            ],
            overallAverageText: "4,75",
            overallAverageValue: 4.75,
            topSubjectAverages: ["Алгебра": 4.8]
        )

        SharedDiarySnapshotStore.save(snap, defaults: defaults)
        let loaded = SharedDiarySnapshotStore.load(defaults: defaults)
        XCTAssertEqual(loaded?.studentName, "Иван И.")
        XCTAssertEqual(loaded?.tomorrowTasks.count, 2)
        XCTAssertEqual(loaded?.overallAverageText, "4,75")

        let day = CalendarDay(year: 2026, month: 10, day: 19)
        let duringFirst = day.toDate(hour: 9, minute: 15, calendar: DiaryDates.moscowCalendar)
        let liveDuring = SharedDiarySnapshotStore.computeLiveLesson(from: slots, now: duringFirst, calendar: DiaryDates.moscowCalendar)
        XCTAssertEqual(liveDuring.phase, .inProgress)
        XCTAssertEqual(liveDuring.lesson?.subjectName, "Алгебра")
        XCTAssertEqual(liveDuring.nextLesson?.subjectName, "Физика")

        let duringBreak = day.toDate(hour: 9, minute: 50, calendar: DiaryDates.moscowCalendar)
        let liveBreak = SharedDiarySnapshotStore.computeLiveLesson(from: slots, now: duringBreak, calendar: DiaryDates.moscowCalendar)
        XCTAssertEqual(liveBreak.phase, .upcoming)
        XCTAssertEqual(liveBreak.lesson?.subjectName, "Физика")

        let afterSchool = day.toDate(hour: 15, minute: 0, calendar: DiaryDates.moscowCalendar)
        let liveDone = SharedDiarySnapshotStore.computeLiveLesson(from: slots, now: afterSchool, calendar: DiaryDates.moscowCalendar)
        XCTAssertEqual(liveDone.phase, .finished)
        XCTAssertNil(liveDone.lesson)
    }

    func testDeepLinkParsing() {
        XCTAssertEqual(DiaryDeepLink.parse(URL(string: "paperlessdiary://planner")!), .planner)
        XCTAssertEqual(DiaryDeepLink.parse(URL(string: "paperlessdiary://grades")!), .grades)
        XCTAssertEqual(DiaryDeepLink.parse(URL(string: "paperlessdiary://schedule")!), .schedule)
        XCTAssertEqual(DiaryDeepLink.parse(URL(string: "paperlessdiary://food")!), .food)
        XCTAssertEqual(DiaryDeepLink.parse(URL(string: "paperlessdiary://live-activity/toggle")!), .toggleLiveActivity)
        XCTAssertEqual(
            DiaryDeepLink.parse(URL(string: "paperlessdiary://diary?date=2026-10-20")!),
            .diary(CalendarDay(year: 2026, month: 10, day: 20))
        )
        XCTAssertNil(DiaryDeepLink.parse(URL(string: "https://example.com/diary")!))
    }

    func testGradeThresholdsSupportsSchool460And450() {
        let school460 = GradeThresholds(cutoff: 0.60)
        XCTAssertEqual(school460.minForFive, 4.60, accuracy: 0.001)
        XCTAssertEqual(school460.roundedGrade(for: 4.59), 4)
        XCTAssertEqual(school460.roundedGrade(for: 4.60), 5)
        XCTAssertEqual(school460.roundedGrade(for: 3.59), 3)
        XCTAssertEqual(school460.roundedGrade(for: 3.60), 4)
        XCTAssertEqual(school460.suggestedTarget(from: 4.20), 4.60, accuracy: 0.001)

        let classic450 = GradeThresholds(cutoff: 0.50)
        XCTAssertEqual(classic450.roundedGrade(for: 4.50), 5)
        XCTAssertEqual(classic450.roundedGrade(for: 4.49), 4)
    }

    func testHomeworkTransferGapDayFallbackWhenFutureLessonExists() {
        // Real lessons exist on Mon (2026-10-19) and next Mon (2026-10-26),
        // while Wednesday (2026-10-21) is in the weekly schedule but not yet populated in real lessons.
        let mon = HomeworkLessonDTO(
            identity: IdentityDTO(id: 1),
            number: 1,
            datetimeFrom: "19.10.2026 09:00:00",
            datetimeTo: "19.10.2026 09:45:00",
            subjectId: 10,
            subjectName: "Алгебра",
            tasks: [HomeworkTaskDTO(taskName: "№ 501")]
        )
        let nextMonOther = HomeworkLessonDTO(
            identity: IdentityDTO(id: 2),
            number: 1,
            datetimeFrom: "26.10.2026 09:00:00",
            datetimeTo: "26.10.2026 09:45:00",
            subjectId: 99,
            subjectName: "История",
            tasks: []
        )
        let wedSchedule = TimetableItem(
            number: 2,
            datetimeFrom: "21.10.2026 09:55:00",
            datetimeTo: "21.10.2026 10:40:00",
            subjectId: 10,
            subjectName: "Алгебра"
        )
        let index = HomeworkTransferEngine.buildLessonIndex(lessons: [mon, nextMonOther], timetable: [wedSchedule])
        let target = HomeworkTransferEngine.resolveTargetLesson(
            index: index,
            subjectId: 10,
            subjectName: "Алгебра",
            issuedDate: CalendarDay(year: 2026, month: 10, day: 19)
        )
        XCTAssertEqual(target.date, CalendarDay(year: 2026, month: 10, day: 21))
        XCTAssertEqual(target.lessonNumber, 2)
    }

    func testNetrikaIntegerErrorCodeAndPeriodSummaryExclusion() throws {
        let foodJSON = """
        {
          "errorCode": 0,
          "errorMessage": "",
          "accounts": [
            { "account_id": 12345, "accounttypeid": 1, "accounttypename": "Горячее питание", "sum": 520.5 }
          ]
        }
        """
        let env = try JSONDecoder().decode(FoodAccountsEnvelope.self, from: Data(foodJSON.utf8))
        XCTAssertEqual(env.errorCode?.value, "0")
        XCTAssertEqual(env.resolvedAccounts.count, 1)
        XCTAssertEqual(env.resolvedAccounts[0].id, "12345")
        XCTAssertEqual(DiaryAPIClient.formatTransferAmount(Decimal(string: "150.50")!), "150.5")

        let dailyMark = MarkItemDTO(id: 1, subjectName: "Физика", date: "10.10.2026", estimateValueCode: "4", estimateTypeCode: "32", estimateTypeName: "Работа на уроке")
        let annualMark = MarkItemDTO(id: 2, subjectName: "Физика", date: "31.05.2026", estimateValueCode: "5/5", estimateValueName: "5", estimateTypeCode: "3011", estimateTypeName: "Годовая")
        XCTAssertTrue(annualMark.isPeriodSummaryGrade)
        XCTAssertFalse(dailyMark.isPeriodSummaryGrade)

        let groupedPeriod = GradeCalculator.groupBySubject([dailyMark, annualMark], excludePeriodSummaries: true)
        XCTAssertEqual(groupedPeriod.first?.evaluatedMarks.count, 1)
        let groupedFinal = GradeCalculator.groupBySubject([dailyMark, annualMark], excludePeriodSummaries: false)
        XCTAssertEqual(groupedFinal.first?.evaluatedMarks.count, 2)

        XCTAssertEqual(SessionTokenManager.safeCookieValue("abc%2Bdef%3D%3D"), "abc%2Bdef%3D%3D")
    }

    func testInteractiveWidgetTaskToggleAndBellBoundaryDates() throws {
        let suiteName = "group.com.andrewbpc.paperlessdiary.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let slots = [
            SharedLessonSlot(number: 1, subjectName: "Алгебра", startMinutes: 540, endMinutes: 585, startTimeLabel: "09:00", endTimeLabel: "09:45"),
            SharedLessonSlot(number: 2, subjectName: "Физика", startMinutes: 595, endMinutes: 640, startTimeLabel: "09:55", endTimeLabel: "10:40")
        ]
        let snap = SharedDiarySnapshot(
            educationId: 617101,
            studentName: "Андрей К.",
            groupName: "9м",
            todayIsoDate: "2026-10-19",
            todayLessons: slots,
            tomorrowTitle: "20 октября",
            tomorrowIsoDate: "2026-10-20",
            tomorrowRemainingCount: 2,
            tomorrowTotalCount: 2,
            tomorrowTasks: [
                SharedHomeworkPreview(id: "task-a", subject: "Алгебра", text: "№ 12", isCompleted: false),
                SharedHomeworkPreview(id: "task-b", subject: "Физика", text: "§ 8", isCompleted: false)
            ],
            overallAverageText: "4,68",
            overallAverageValue: 4.68,
            topSubjectAverages: [:]
        )
        SharedDiarySnapshotStore.save(snap, defaults: defaults)

        let day = CalendarDay(year: 2026, month: 10, day: 19)
        let afterToggle = SharedDiarySnapshotStore.toggleTaskCompletion(taskId: "task-a", day: day, defaults: defaults)
        XCTAssertEqual(afterToggle?.tomorrowRemainingCount, 1)
        XCTAssertEqual(afterToggle?.tomorrowTasks.first(where: { $0.id == "task-a" })?.isCompleted, true)

        let overrides = SharedDiarySnapshotStore.consumePendingWidgetOverrides(defaults: defaults)
        XCTAssertEqual(overrides[617101]?["task-a"], true)
        XCTAssertTrue(SharedDiarySnapshotStore.consumePendingWidgetOverrides(defaults: defaults).isEmpty)

        let morning = day.toDate(hour: 9, minute: 10, calendar: DiaryDates.moscowCalendar)
        let boundaries = SharedDiarySnapshotStore.bellBoundaryDates(from: slots, now: morning, calendar: DiaryDates.moscowCalendar)
        // Expected: 09:10 (now), 09:45 (end 1), 09:55 (start 2), 10:40 (end 2), next midnight.
        XCTAssertEqual(boundaries.count, 5)
        XCTAssertEqual(boundaries.first, morning)
    }
}
