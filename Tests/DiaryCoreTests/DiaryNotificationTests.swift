import XCTest
@testable import DiaryCore

final class DiaryNotificationTests: XCTestCase {

    func testFirstMarksLoadEstablishesSilentBaselineAndThresholdUpgradeAlerts() {
        let thresholds = GradeThresholds(cutoff: 0.60) // 5 from 4.60
        let initialMarks = [
            MarkItemDTO(id: 1, subjectName: "Алгебра", date: "01.12.2026", estimateValueCode: "4", estimateTypeName: "Работа на уроке"),
            MarkItemDTO(id: 2, subjectName: "Алгебра", date: "03.12.2026", estimateValueCode: "5", estimateTypeName: "Работа на уроке")
        ]

        // 1. Baseline load produces zero notifications
        let first = DiaryNotificationEngine.evaluateNewMarks(
            previousState: DiaryNotificationState(),
            periodKey: "p_2",
            marks: initialMarks,
            useWeights: true,
            thresholds: thresholds
        )
        XCTAssertTrue(first.notifications.isEmpty)
        XCTAssertEqual(first.state.markBaselines["p_2"], [1, 2])

        // 2. Adding a 5 pushes average 4.50 -> 4.67 (crosses 4.60 into "5"!)
        let updated = initialMarks + [
            MarkItemDTO(id: 3, subjectName: "Алгебра", date: "14.12.2026", estimateValueCode: "5", estimateTypeName: "Контрольная работа", estimateComment: "Отлично")
        ]
        let second = DiaryNotificationEngine.evaluateNewMarks(
            previousState: first.state,
            periodKey: "p_2",
            marks: updated,
            useWeights: true,
            thresholds: thresholds
        )
        XCTAssertEqual(second.events.count, 1)
        XCTAssertEqual(second.notifications.count, 1)
        let event = second.events[0]
        XCTAssertEqual(event.kind, .added)
        XCTAssertEqual(event.weightCoefficient, 1.5, accuracy: 0.001)
        XCTAssertEqual(event.coefficientLabel, "×1,5")
        XCTAssertEqual(event.roundedBefore, 4)
        XCTAssertEqual(event.roundedAfter, 5)
        XCTAssertEqual(event.averageDeltaText, "4,50 → 4,71")

        let alert = second.notifications[0]
        XCTAssertTrue(alert.title.contains("Алгебра · 5"))
        XCTAssertTrue(alert.title.contains("×1,5"))
        XCTAssertEqual(alert.subtitle, "Контрольная работа · ×1,5 — Отлично")
        XCTAssertTrue(alert.body.contains("Вышел на «5»!"))
        XCTAssertTrue(alert.body.contains("4,50 → 4,71"))
        XCTAssertEqual(alert.deepLink, "paperlessdiary://grades?period=2&mark=3")
        XCTAssertEqual(URL(string: alert.deepLink).flatMap(DiaryDeepLink.parse), .grade(periodID: 2, markID: 3))

        // 3. Re-running with same marks emits zero duplicates
        let third = DiaryNotificationEngine.evaluateNewMarks(
            previousState: second.state,
            periodKey: "p_2",
            marks: updated,
            useWeights: true,
            thresholds: thresholds
        )
        XCTAssertTrue(third.notifications.isEmpty)
    }

    func testCorrectionOfAnExistingGradeUsesOriginalAverageOnlyOnce() throws {
        func evaluate(_ state: DiaryNotificationState, _ score: String) -> GradeEvaluationResult {
            let marks = [
                MarkItemDTO(id: 1, subjectName: "Физика", date: "11.12.2026", estimateValueCode: "5"),
                MarkItemDTO(id: 2, subjectName: "Физика", date: "12.12.2026", estimateValueCode: score)
            ]
            return DiaryNotificationEngine.evaluateNewMarks(previousState: state, periodKey: "p", marks: marks,
                                                            useWeights: true, thresholds: GradeThresholds())
        }
        let legacy = Data(#"{"markBaselines":{"p":[1,2]},"hasGatewayBaseline":false,"seenGatewayIDs":[]}"#.utf8)
        let first = evaluate(try JSONDecoder().decode(DiaryNotificationState.self, from: legacy), "3")
        XCTAssertTrue(first.notifications.isEmpty)
        let corrected = evaluate(first.state, "5")
        XCTAssertEqual(corrected.events.count, 1)
        XCTAssertEqual(corrected.events.first?.kind, .corrected)
        XCTAssertEqual(corrected.events.first?.previousMarkValue, "3")
        XCTAssertEqual(corrected.events.first?.markValue, "5")
        XCTAssertEqual(corrected.events.first?.averageDeltaText, "4,00 → 5,00")
        XCTAssertEqual(corrected.notifications.count, 1)
        XCTAssertEqual(corrected.notifications.first?.title, "Физика · 3 → 5")
        XCTAssertTrue(corrected.notifications.first?.body.contains("4,00 → 5,00") == true)
        let restored = try JSONDecoder().decode(DiaryNotificationState.self, from: JSONEncoder().encode(corrected.state))
        XCTAssertTrue(evaluate(restored, "5").notifications.isEmpty)
    }

    func testTwoMarksInSameSubjectGenerateTwoSeparateNotificationsAndEmptyFetchPreservesBaseline() {
        let marks = (1...3).map { MarkItemDTO(id: $0, subjectName: "История", date: "14.12.2026", estimateValueCode: "5") }
        let pair = DiaryNotificationEngine.evaluateNewMarks(previousState: DiaryNotificationState(markBaselines: ["p_2": [1]]),
            periodKey: "p_2", marks: marks, useWeights: false, thresholds: GradeThresholds())
        XCTAssertEqual(pair.events.count, 2)
        XCTAssertEqual(pair.notifications.count, 2)
        XCTAssertEqual(pair.notifications.map(\.title), ["История · 5", "История · 5"])
        XCTAssertEqual(pair.notifications.map(\.deepLink), [
            "paperlessdiary://grades?period=2&mark=2",
            "paperlessdiary://grades?period=2&mark=3"
        ])
        XCTAssertTrue(pair.notifications.allSatisfy { $0.body.contains("Средний балл остался 5,00") })

        let empty = DiaryNotificationEngine.evaluateNewMarks(previousState: pair.state,
            periodKey: "p_2", marks: [], useWeights: false, thresholds: GradeThresholds())
        XCTAssertTrue(empty.events.isEmpty)
        XCTAssertTrue(empty.notifications.isEmpty)
        XCTAssertTrue(DiaryNotificationEngine.evaluateNewMarks(previousState: empty.state, periodKey: "p_2", marks: marks,
            useWeights: false, thresholds: GradeThresholds()).notifications.isEmpty)
    }

    func testGatewayTimeFormatAndSpellingCannotReplayAnEntry() {
        let today = CalendarDay(year: 2026, month: 12, day: 14)
        let a = GatewayItemDTO(datetime: "2026-12-14T05:42:00Z", direction: "entry")
        let b = GatewayItemDTO(datetime: "14.12.2026 08:42:00", direction: " ВХОД ")
        let exit = GatewayItemDTO(datetime: "14.12.2026 08:42:00", direction: "out")
        XCTAssertEqual(DiaryNotificationEngine.gatewayTimeline([a, b, exit]).count, 2)
        let state = DiaryNotificationState(hasGatewayBaseline: true, seenGatewayIDs: [a.id])
        let update = DiaryNotificationEngine.evaluateNewGatewayEvents(previousState: state, events: [b, exit], today: today,
            schoolName: "", todayLessons: [], tomorrowRemainingCount: 0, tomorrowTitle: "15 декабря")
        XCTAssertEqual(update.notifications.count, 1)
        XCTAssertTrue(update.notifications.first?.body.contains("всё готово") == true)
    }

    func testGradeRoutesFallbackWithoutAValidPeriodAndMark() {
        for address in ["paperlessdiary://grades", "paperlessdiary://grades?mark=5",
                        "paperlessdiary://grades?period=2&mark=0", "paperlessdiary://grades?period=x&mark=3"] {
            XCTAssertEqual(URL(string: address).flatMap(DiaryDeepLink.parse), .grades)
        }
        XCTAssertEqual(DiaryDeepLink.grade(periodKey: "final", markID: 3), "paperlessdiary://grades")
    }

    func testPublishedMarkIDsSurviveRefreshWithoutDoubleCounting() throws {
        let older = MarkItemDTO(id: 5, subjectName: "Химия", date: "11.12.2026", estimateValueCode: "4")
        let newer = MarkItemDTO(id: 10, subjectName: "Химия", date: "12.12.2026", estimateValueCode: "5")
        let original = try XCTUnwrap(GradeCalculator.groupBySubject([older]).first?.evaluatedMarks.first)
        let updated = try XCTUnwrap(GradeCalculator.groupBySubject([newer, older, older]).first)
        XCTAssertEqual(updated.evaluatedMarks.map(\.sourceID), [10, 5])
        XCTAssertEqual(updated.evaluatedMarks.last?.id, original.id)
        XCTAssertEqual(updated.weightedAverage, 4.5)
        var simulation = GradeSimulationState()
        simulation.setGrade(3, for: original)
        let modified = GradeCalculator.projectedMarks(baseMarks: updated.evaluatedMarks, state: simulation)
        XCTAssertEqual(modified.map(\.numericValue), [5, 3])
        XCTAssertEqual(modified.last?.sourceID, 5)
    }

    func testSaturdayWithLessonsGetsARefreshWindow() {
        let friday = CalendarDay(year: 2026, month: 12, day: 18)
        let saturday = friday.addingDays(1)
        let night = friday.toDate(hour: 23, minute: 0)
        let schoolHour = saturday.toDate(hour: 9, minute: 0)
        XCTAssertEqual(DiaryNotificationEngine.nextBackgroundRefreshDate(from: night, extraSchoolDays: [saturday]),
                       saturday.toDate(hour: 7, minute: 30))
        XCTAssertEqual(DiaryNotificationEngine.nextBackgroundRefreshDate(from: schoolHour, extraSchoolDays: [saturday]),
                       schoolHour.addingTimeInterval(900))
    }

    func testThreeOrMoreNewMarksEmitOneSeparateNotificationPerGrade() {
        let baseline = DiaryNotificationState(markBaselines: ["p_2": [1]])
        let batch = [
            MarkItemDTO(id: 1, subjectName: "Алгебра", date: "10.12.2026", estimateValueCode: "5", estimateTypeName: "Работа на уроке"),
            MarkItemDTO(id: 2, subjectName: "Физика", date: "14.12.2026", estimateValueCode: "4", estimateTypeName: "Самостоятельная работа"),
            MarkItemDTO(id: 3, subjectName: "Русский язык", date: "14.12.2026", estimateValueCode: "5", estimateTypeName: "Словарный диктант"),
            MarkItemDTO(id: 4, subjectName: "История", date: "14.12.2026", estimateValueCode: "5", estimateTypeName: "Контрольная работа")
        ]

        let result = DiaryNotificationEngine.evaluateNewMarks(
            previousState: baseline,
            periodKey: "p_2",
            marks: batch,
            useWeights: true,
            thresholds: GradeThresholds(cutoff: 0.60)
        )
        XCTAssertEqual(result.events.count, 3)
        XCTAssertEqual(result.notifications.count, 3)
        XCTAssertEqual(result.notifications[0].title, "Физика · 4 (×1,2)")
        XCTAssertEqual(result.notifications[0].deepLink, "paperlessdiary://grades?period=2&mark=2")
        XCTAssertEqual(result.notifications[1].title, "Русский язык · 5 (×1,4)")
        XCTAssertEqual(result.notifications[1].deepLink, "paperlessdiary://grades?period=2&mark=3")
        XCTAssertEqual(result.notifications[2].title, "История · 5 (×1,5)")
        XCTAssertEqual(result.notifications[2].deepLink, "paperlessdiary://grades?period=2&mark=4")
    }

    func testGatewayAlertsOnlyFireForTodayAndIncludeContextualHints() {
        let today = CalendarDay(year: 2026, month: 12, day: 14)
        let lessons = [
            SharedLessonSlot(number: 1, subjectName: "Алгебра", startMinutes: 540, endMinutes: 585, startTimeLabel: "09:00", endTimeLabel: "09:45")
        ]

        let initial = DiaryNotificationEngine.evaluateNewGatewayEvents(
            previousState: DiaryNotificationState(),
            events: [GatewayItemDTO(datetime: "13.12.2026 08:40:00", direction: "in")],
            today: today,
            schoolName: "Школа № 1",
            todayLessons: lessons,
            tomorrowRemainingCount: 4,
            tomorrowTitle: "15 декабря"
        )
        XCTAssertTrue(initial.notifications.isEmpty)

        // Add one yesterday event (must be ignored!) + today entry + today exit
        let next = DiaryNotificationEngine.evaluateNewGatewayEvents(
            previousState: initial.state,
            events: [
                GatewayItemDTO(datetime: "13.12.2026 14:10:00", direction: "out"),
                GatewayItemDTO(datetime: "14.12.2026 08:42:00", direction: "in"),
                GatewayItemDTO(datetime: "14.12.2026 14:32:00", direction: "out")
            ],
            today: today,
            schoolName: "Школа № 1",
            todayLessons: lessons,
            tomorrowRemainingCount: 4,
            tomorrowTitle: "15 декабря"
        )
        XCTAssertEqual(next.notifications.count, 2)
        XCTAssertEqual(next.notifications[0].title, "Вошёл в школу · 08:42")
        XCTAssertTrue(next.notifications[0].body.contains("1 урок · Алгебра в 09:00"))
        XCTAssertEqual(next.notifications[1].title, "Вышел из школы · 14:32")
        XCTAssertTrue(next.notifications[1].body.contains("4 задания"))
    }

    func testHomeworkDigestCancelsWhenAllTasksCompleted() {
        let today = CalendarDay(year: 2026, month: 12, day: 14)
        let tomorrow = CalendarDay(year: 2026, month: 12, day: 15)
        let morning = today.toDate(hour: 10, minute: 0)

        let pendingSummary = PlannerDaySummary(
            date: tomorrow,
            tasks: [
                PlannerTaskItem(id: "t1", dueDate: tomorrow, subject: "Алгебра", text: "№ 415", displayText: "№ 415", urls: [], files: [], lessonOrder: 1, isCompleted: false),
                PlannerTaskItem(id: "t2", dueDate: tomorrow, subject: "Русский язык", text: "Упр. 164", displayText: "Упр. 164", urls: [], files: [], lessonOrder: 2, isCompleted: true)
            ],
            totalCount: 2,
            remainingCount: 1
        )
        let reminder = DiaryNotificationEngine.buildHomeworkReminder(
            summary: pendingSummary,
            preparationDay: tomorrow,
            today: today,
            reminderMinutes: 19 * 60 + 30,
            now: morning
        )
        XCTAssertNotNil(reminder)
        XCTAssertEqual(reminder?.payload.deepLink, "paperlessdiary://diary?date=2026-12-15")
        XCTAssertNil(DiaryNotificationEngine.buildHomeworkReminder(summary: pendingSummary, preparationDay: today,
            today: today, reminderMinutes: 1170, now: morning))
        XCTAssertEqual(reminder?.payload.title, "ДЗ на завтра · осталось 1")
        XCTAssertEqual(reminder?.payload.body, "Алгебра")

        let doneSummary = PlannerDaySummary(
            date: tomorrow,
            tasks: [
                PlannerTaskItem(id: "t1", dueDate: tomorrow, subject: "Алгебра", text: "№ 415", displayText: "№ 415", urls: [], files: [], lessonOrder: 1, isCompleted: true)
            ],
            totalCount: 1,
            remainingCount: 0
        )
        let cancelled = DiaryNotificationEngine.buildHomeworkReminder(
            summary: doneSummary,
            preparationDay: tomorrow,
            today: today,
            reminderMinutes: 19 * 60 + 30,
            now: morning
        )
        XCTAssertNil(cancelled)
    }

    func testGatewayUsesMoscowMidnightDeduplicatesAndSkipsUnknownDirections() {
        let today = CalendarDay(year: 2026, month: 12, day: 14)
        let entry = GatewayItemDTO(datetime: "2026-12-13T21:15:00Z", direction: "ВХОД")
        let exit = GatewayItemDTO(datetime: "14.12.2026 15:30:00", direction: "out")
        let events = [exit, entry, entry, GatewayItemDTO(datetime: "14.12.2026 08:40:00", direction: "unknown")]
        let result = DiaryNotificationEngine.evaluateNewGatewayEvents(previousState: DiaryNotificationState(hasGatewayBaseline: true),
            events: events, today: today, schoolName: "", todayLessons: [], tomorrowRemainingCount: nil, tomorrowTitle: "")
        XCTAssertEqual(result.notifications.map(\.title), ["Вошёл в школу · 00:15", "Вышел из школы · 15:30"])
        XCTAssertFalse(result.notifications.last?.body.contains("заданий нет") == true)
        XCTAssertEqual(DiaryDeepLink.parse(URL(string: "paperlessdiary://gateway")!), .gateway)
        let repeated = DiaryNotificationEngine.evaluateNewGatewayEvents(previousState: result.state,
            events: events, today: today, schoolName: "", todayLessons: [], tomorrowRemainingCount: nil, tomorrowTitle: "")
        XCTAssertTrue(repeated.notifications.isEmpty)
    }

    func testDuplicateAndSummaryMarksDoNotTriggerExtraBanners() {
        let mark = MarkItemDTO(id: 12, subjectName: "История", date: "14.12.2026", estimateValueCode: "5")
        let final = MarkItemDTO(id: 13, subjectName: "История", date: "14.12.2026", estimateValueCode: "4", estimateTypeName: "Итоговая")
        let alerts = DiaryNotificationEngine.evaluateNewMarks(previousState: DiaryNotificationState(markBaselines: ["p": []]),
            periodKey: "p", marks: [mark, mark, final], useWeights: true, thresholds: GradeThresholds(cutoff: 0.6))
        XCTAssertEqual(alerts.notifications.count, 1)
    }

    func testLowBalanceDeduplicatesPerDayAndAdaptiveRefreshCadence() {
        let today = CalendarDay(year: 2026, month: 12, day: 14) // Monday
        let accounts = [
            FoodAccountDTO(id: "1", accountTypeId: "1", accountTypeName: "Обеды", customerName: "Саша", balanceText: "120"),
            FoodAccountDTO(id: "2", accountTypeId: "2", accountTypeName: "Буфет", customerName: "Саша", balanceText: "25,50")
        ]

        let first = DiaryNotificationEngine.evaluateLowBalance(
            previousState: DiaryNotificationState(),
            accounts: accounts,
            thresholdRub: 200,
            today: today
        )
        XCTAssertNotNil(first.notification)
        XCTAssertTrue(first.notification?.body.contains("145,50 ₽") == true)

        let repeatSameDay = DiaryNotificationEngine.evaluateLowBalance(
            previousState: first.state,
            accounts: accounts,
            thresholdRub: 200,
            today: today
        )
        XCTAssertNil(repeatSameDay.notification)

        // Monday 11:00 MSK -> +15 min
        let schoolHour = today.toDate(hour: 11, minute: 0)
        XCTAssertEqual(
            DiaryNotificationEngine.nextBackgroundRefreshDate(from: schoolHour).timeIntervalSince(schoolHour),
            15 * 60,
            accuracy: 1
        )

        // Friday 23:00 MSK -> jumps to Monday 07:30 MSK
        let fridayNight = CalendarDay(year: 2026, month: 12, day: 18).toDate(hour: 23, minute: 0)
        let nextWake = DiaryNotificationEngine.nextBackgroundRefreshDate(from: fridayNight)
        XCTAssertEqual(CalendarDay(date: nextWake), CalendarDay(year: 2026, month: 12, day: 21))
    }
}
