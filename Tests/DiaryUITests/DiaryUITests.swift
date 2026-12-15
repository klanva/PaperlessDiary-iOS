import XCTest

@MainActor
final class DiaryUITests: XCTestCase {
    private let app = XCUIApplication()
    private let longAssignment = "Упр. 164. Расставить знаки препинания, подчеркнуть грамматические основы."

    private func launch(_ screen: String, large: Bool = false, accessible: Bool = false, maximum: Bool = false) {
        continueAfterFailure = false
        app.launchEnvironment["DIARY_PREVIEW"] = screen
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"] }
        if accessible { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] }
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDayAndWeekAccessibility() throws {
        launch("diary")
        // Keep both audits running if one detects an issue.
        continueAfterFailure = true
        XCTAssertTrue(app.staticTexts["diary.progress"].waitForExistence(timeout: 12))
        let assignment = longAssignment
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription]) { issue in
            // Apple's default-size estimate flags this multiline fixture even
            // when the entire assignment remains scrollable at maximum size.
            // The test below verifies its geometry and records both ends.
            issue.auditType == .textClipped && issue.element?.label == assignment
        }
        app.segmentedControls.buttons["Неделя"].firstMatch.tap()
        XCTAssertTrue(app.buttons["week.day.1"].firstMatch.waitForExistence(timeout: 6))
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .hitRegion])
    }

    func testLargestTypeKeepsTheEntireAssignmentAndNextLessonSeparate() {
        launch("diary", maximum: true)
        let first = app.buttons["lesson.1"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        XCTAssertTrue(first.label.contains("Алгебра"))
        XCTAssertTrue(first.label.contains("09:45"))
        XCTAssertTrue(first.label.contains("Оценка 5"))
        XCTAssertGreaterThan(first.frame.height, 120)
        capture("46-largest-day")
        let paragraph = app.staticTexts[longAssignment].firstMatch
        let russian = app.buttons["lesson.2"].firstMatch
        let physics = app.buttons["lesson.3"].firstMatch
        for _ in 0..<7 {
            if paragraph.exists && paragraph.frame.minY < app.frame.height * 0.6 && paragraph.frame.minY > 160 { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.79))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.49))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        XCTAssertTrue(russian.waitForExistence(timeout: 5))
        XCTAssertTrue(physics.waitForExistence(timeout: 5))
        XCTAssertEqual(paragraph.label, longAssignment)
        XCTAssertGreaterThan(paragraph.frame.height, 200)
        XCTAssertGreaterThanOrEqual(paragraph.frame.minY, russian.frame.maxY)
        XCTAssertGreaterThanOrEqual(physics.frame.minY, paragraph.frame.maxY)
        capture("47-largest-assignment")
        for _ in 0..<7 {
            if paragraph.frame.maxY < app.frame.height * 0.84 && paragraph.frame.maxY > 235 { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.76))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.52))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertGreaterThan(paragraph.frame.maxY, 235)
        XCTAssertLessThan(paragraph.frame.maxY, app.frame.height * 0.84)
        XCTAssertGreaterThanOrEqual(physics.frame.minY, paragraph.frame.maxY)
        capture("48-largest-assignment-end")
    }

    func testAccessibleTextInGradesFoodAndDay() {
        launch("grades", accessible: true)
        let menu = app.buttons["grades.periodMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        XCTAssertEqual(menu.value as? String, "II четверть")
        capture("36-accessible-grades")
        app.tabBars.buttons["Питание"].firstMatch.tap()
        let transfer = app.buttons["Перевести"].firstMatch
        XCTAssertTrue(transfer.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(transfer.frame.height, 44)
        capture("37-accessible-food")
        app.tabBars.buttons["Дневник"].firstMatch.tap()
        XCTAssertTrue(app.buttons["lesson.1"].firstMatch.waitForExistence(timeout: 6))
        capture("38-accessible-day")
    }

    func testStudentSwitchResetsInactiveDetailStack() {
        launch("family")
        let grades = app.tabBars.buttons["Оценки"].firstMatch
        XCTAssertTrue(grades.waitForExistence(timeout: 12))
        grades.tap()
        let algebra = app.buttons["grades.subject.Алгебра"].firstMatch
        XCTAssertTrue(algebra.waitForExistence(timeout: 6))
        algebra.tap()
        let calculator = app.buttons["Калькулятор"].firstMatch
        XCTAssertTrue(calculator.waitForExistence(timeout: 6))
        app.tabBars.buttons["Дневник"].firstMatch.tap()
        app.buttons["Профиль и настройки"].firstMatch.tap()
        let change = app.buttons["settings.switch.43"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 6))
        change.tap()
        XCTAssertTrue(change.waitForNonExistence(timeout: 6))
        XCTAssertTrue(grades.waitForExistence(timeout: 6))
        grades.tap()
        XCTAssertTrue(app.buttons["grades.subject.Биология"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(calculator.exists)
        XCTAssertFalse(algebra.exists)
        capture("39-second-student")
    }

    func testGradeNotificationOpensTheExactWorkAndPeriod() {
        launch("grade-link")
        let row = app.descendants(matching: .any)["grade.focused"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        XCTAssertTrue(app.navigationBars["Физика"].exists)
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(row.label.contains("Контрольная работа"))
        capture("40-grade-notification")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["grades.subject.Алгебра"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls.buttons.element(boundBy: 1).isSelected)
    }

    func testOfflineMissingDataIsNotADayOff() {
        launch("offline")
        let retry = app.buttons["diary.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 12))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.retry").count, 1)
        XCTAssertFalse(app.staticTexts["Уроков нет"].exists)
        XCTAssertFalse(app.buttons["diary.prepare"].exists)
        capture("41-offline")
        app.tabBars.buttons["Уроки"].firstMatch.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Уроков нет"].exists)
        app.terminate()
        launch("no-lessons")
        XCTAssertTrue(app.staticTexts["Уроков нет"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["diary.nextSchoolDay"].exists)
        XCTAssertFalse(retry.exists)
        capture("42-empty")
    }

    func testProfileRecoveryAndCachedSchedule() {
        launch("no-profile")
        let exit = app.buttons["Выйти из аккаунта"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: 12))
        exit.tap()
        let cancel = app.alerts.buttons["Отмена"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(app.buttons["Повторить"].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        launch("profile-only")
        let close = app.buttons["Закрыть"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["diary.retry"].exists)
        close.tap()
        XCTAssertTrue(app.buttons["diary.retry"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Уроков нет"].exists)
        app.terminate()
        launch("schedule-only")
        let lesson = app.buttons["lesson.1"].firstMatch
        XCTAssertTrue(lesson.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["diary.retry"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "diary.retry").count, 1)
        XCTAssertFalse(app.staticTexts["Уроков нет"].exists)
        capture("43-partial")
        lesson.tap()
        XCTAssertTrue(app.staticTexts["Данные о ДЗ недоступны"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Заданий нет"].exists)
    }

    func testNativeEntryAndCancellation() {
        launch("login")
        let login = app.buttons["Войти через Госуслуги"]
        XCTAssertTrue(login.waitForExistence(timeout: 12))
        capture("01-login")
        login.tap()
        XCTAssertTrue(app.buttons["Продолжить"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("02-esia")
        app.buttons["Отмена"].tap()
        XCTAssertTrue(app.buttons["Продолжить"].waitForNonExistence(timeout: 5))
    }

    func testDaySelectionAndCompletion() {
        launch("diary")
        let progress = app.staticTexts["diary.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        capture("03-diary")
        let first = app.buttons["schoolDay.1"]
        let second = app.buttons["schoolDay.2"]
        first.tap()
        XCTAssertTrue(first.isSelected)
        first.press(forDuration: 0.12, thenDragTo: second)
        XCTAssertTrue(second.isSelected)
        let task = app.buttons["Готово, Алгебра"].firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 6))
        XCTAssertTrue(second.isSelected)
        capture("04-planner")
        task.tap()
        XCTAssertTrue(app.buttons["Вернуть, Алгебра"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(second.isSelected)
        app.segmentedControls.buttons["Неделя"].firstMatch.tap()
        XCTAssertTrue(app.segmentedControls.buttons["Неделя"].firstMatch.isSelected)
        let tuesday = app.buttons["week.day.2"].firstMatch
        XCTAssertTrue(tuesday.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["schoolDay.1"].exists)
        XCTAssertFalse(app.staticTexts["На эту неделю"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "week.day.2").count, 1)
        XCTAssertFalse(app.buttons["lesson.accessory"].exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "week.progress").count, 1)
        capture("05-week")
        tuesday.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(second.isSelected)
        XCTAssertEqual(progress.value as? String, "Выполнено 1 из 6")
    }

    func testDragAcrossNativeControls() {
        launch("diary")
        let monday = app.buttons["schoolDay.1"]
        let friday = app.buttons["schoolDay.5"]
        let progress = app.staticTexts["diary.progress"]
        XCTAssertTrue(monday.waitForExistence(timeout: 12))
        let firstMonday = progress.label
        XCTAssertEqual(progress.value as? String, "Выполнено 1 из 6")
        capture("18-gesture-start")
        // Cross several dates slowly enough to capture the lens between adjacent cells on CI.
        let scrub = XCUIGestureVelocity(72)
        monday.press(forDuration: 0.18, thenDragTo: friday, withVelocity: scrub, thenHoldForDuration: 0.15)
        XCTAssertTrue(friday.isSelected)
        XCTAssertEqual(progress.value as? String, "Выполнено 0 из 6")
        let tabs = app.tabBars.buttons
        tabs["Дневник"].firstMatch.press(forDuration: 0.18, thenDragTo: tabs["Оценки"].firstMatch,
                                        withVelocity: XCUIGestureVelocity(110), thenHoldForDuration: 0.15)
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(tabs["Оценки"].firstMatch.isSelected)
        tabs["Дневник"].firstMatch.tap()
        XCTAssertTrue(friday.waitForExistence(timeout: 5))
        XCTAssertTrue(friday.isSelected)
        app.buttons["lesson.1"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForExistence(timeout: 5))
        capture("19-lesson-actions")
        app.buttons["Готово"].firstMatch.tap()
        XCTAssertTrue(friday.waitForExistence(timeout: 5))
        XCTAssertTrue(friday.isSelected)
        capture("20-gesture-end")

        let saturday = app.buttons["schoolDay.6"]
        saturday.tap()
        XCTAssertTrue(saturday.isSelected)
        XCTAssertTrue(progress.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["lesson.1"].firstMatch.exists)
        capture("23-weekend")
        saturday.press(forDuration: 0.18, thenDragTo: monday, withVelocity: scrub, thenHoldForDuration: 0.15)
        XCTAssertTrue(monday.isSelected)
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.value as? String, "Выполнено 1 из 6")
        XCTAssertTrue(app.buttons["lesson.1"].firstMatch.exists)

        saturday.tap()
        let nextSchoolDay = app.buttons["diary.nextSchoolDay"].firstMatch
        XCTAssertTrue(nextSchoolDay.waitForExistence(timeout: 5))
        nextSchoolDay.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(monday.isSelected)
        XCTAssertNotEqual(progress.label, firstMonday)
        XCTAssertEqual(progress.value as? String, "Выполнено 0 из 6")
    }

    func testLessonSheetAndLargeText() {
        launch("diary", large: true)
        let lesson = app.buttons["lesson.1"]
        XCTAssertTrue(lesson.waitForExistence(timeout: 12))
        capture("06-large-text")
        lesson.tap()
        XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForExistence(timeout: 5))
        capture("07-lesson")
        let outstanding = app.buttons["Отметить выполненным"].firstMatch
        XCTAssertTrue(outstanding.waitForExistence(timeout: 5))
        outstanding.tap()
        XCTAssertTrue(app.buttons["Снять все отметки"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Готово"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Вернуть, Алгебра"].firstMatch.waitForExistence(timeout: 5))
    }

    func testSwitchFromGradesToScheduleAndBack() {
        launch("grades")
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(app.buttons.matching(identifier: "grades.subject.Физика").count, 1)
        XCTAssertFalse(app.staticTexts["Рядом с порогом"].exists)
        capture("08-grades")
        app.tabBars.buttons["Уроки"].firstMatch.tap()
        XCTAssertTrue(app.buttons["schoolDay.1"].firstMatch.waitForExistence(timeout: 6))
        capture("09-schedule")
        app.tabBars.buttons["Оценки"].firstMatch.tap()
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 6))
    }

    func testActiveLessonInDarkMode() throws {
        let time = Calendar.current.dateComponents(in: TimeZone(identifier: "Europe/Moscow")!, from: Date())
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        try XCTSkipIf(minute < 2 || minute > 1437, "A lesson crossing midnight is outside the school day")
        launch("live")
        let accessory = app.buttons["lesson.accessory"].firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: 12))
        capture("16-live-diary")
        for tab in ["Оценки", "Питание"] {
            app.tabBars.buttons[tab].firstMatch.tap()
            XCTAssertTrue(accessory.waitForNonExistence(timeout: 5))
        }
        app.tabBars.buttons["Дневник"].firstMatch.tap()
        XCTAssertTrue(accessory.waitForExistence(timeout: 5))
        accessory.tap()
        XCTAssertTrue(app.buttons["Вывести на экран блокировки"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["lesson.accessory"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "schedule.lesson.1").count, 1)
        XCTAssertEqual(app.staticTexts.matching(identifier: "schedule.countdown").count, 1)
        capture("17-live-schedule")
        app.tabBars.buttons["Дневник"].firstMatch.tap()
        let prepare = app.buttons["diary.prepare"].firstMatch
        XCTAssertTrue(prepare.waitForExistence(timeout: 5))
        prepare.tap()
        XCTAssertTrue(prepare.waitForNonExistence(timeout: 5))
        XCTAssertTrue(accessory.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Сегодня"].firstMatch.waitForExistence(timeout: 5))
        capture("30-next-school-day")
    }

    func testGatewayAndAlertSettings() {
        launch("diary")
        let food = app.tabBars.buttons["Питание"].firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 12))
        food.tap()
        let gateway = app.buttons["food.gateway"].firstMatch
        XCTAssertTrue(gateway.waitForExistence(timeout: 6))
        gateway.tap()
        XCTAssertTrue(app.navigationBars["Проходная"].waitForExistence(timeout: 6))
        capture("25-gateway")
        app.buttons["Готово"].firstMatch.tap()
        let profile = app.buttons["Профиль и настройки"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 6))
        profile.tap()
        let alerts = app.descendants(matching: .any)["settings.notifications"].firstMatch
        XCTAssertTrue(alerts.waitForExistence(timeout: 6))
        alerts.tap()
        XCTAssertTrue(app.navigationBars["Уведомления"].waitForExistence(timeout: 6))
        capture("26-notifications")
    }

    func testSearchHomeworkInsideOneSubject() {
        launch("history")
        let history = app.descendants(matching: .any)["settings.history"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 12))
        history.tap()
        let physics = app.descendants(matching: .any)["history.subject.3"].firstMatch
        XCTAssertTrue(physics.waitForExistence(timeout: 6))
        capture("33-subjects")
        physics.tap()
        let topic = app.staticTexts["history.topic"].firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 6))
        XCTAssertTrue(app.navigationBars["Физика"].exists)
        capture("34-history")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("375")
        XCTAssertTrue(app.staticTexts["§ 24, задача 375"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "history.topic").count, 1)
        capture("35-history-search")
        search.typeText("999")
        XCTAssertTrue(topic.waitForNonExistence(timeout: 5))
    }

    func testWeekWithLargeText() {
        launch("diary", large: true)
        let week = app.segmentedControls.buttons["Неделя"].firstMatch
        XCTAssertTrue(week.waitForExistence(timeout: 12))
        week.tap()
        XCTAssertTrue(app.buttons["week.day.1"].firstMatch.waitForExistence(timeout: 5))
        capture("27-week-large")
    }

    func testWeekBulkActionAndSchoolDayWithoutHomework() {
        launch("week-cases")
        let week = app.segmentedControls.buttons["Неделя"].firstMatch
        XCTAssertTrue(week.waitForExistence(timeout: 12))
        week.tap()
        let monday = app.buttons["week.day.1"].firstMatch
        let third = app.buttons["week.day.3"].firstMatch
        XCTAssertTrue(monday.waitForExistence(timeout: 6))
        XCTAssertTrue(third.waitForExistence(timeout: 6))
        XCTAssertEqual(third.value as? String, "Без ДЗ")
        let originalHeight = monday.frame.height
        XCTAssertTrue((monday.value as? String)?.contains("Осталось 5") == true)
        monday.swipeLeft()
        let finish = app.buttons["Всё готово"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.tap()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 5))
        XCTAssertEqual(monday.value as? String, "Готово")
        capture("31-week-states")
        XCTAssertLessThanOrEqual(monday.frame.height, originalHeight + 4)
        XCTAssertGreaterThanOrEqual(monday.frame.height, 44)
        monday.swipeLeft()
        let undo = app.buttons["Вернуть"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        XCTAssertTrue((monday.value as? String)?.contains("Осталось 5") == true)
        third.tap()
        XCTAssertTrue(app.buttons["schoolDay.3"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["schoolDay.3"].firstMatch.isSelected)
        XCTAssertFalse(app.staticTexts["diary.progress"].exists)
        XCTAssertTrue(app.buttons["lesson.1"].firstMatch.exists)
        capture("32-day-no-homework")
    }

    func testFoodWallet() {
        launch("diary")
        XCTAssertTrue(app.tabBars.buttons["Питание"].firstMatch.waitForExistence(timeout: 12))
        app.tabBars.buttons["Питание"].firstMatch.tap()
        let transfer = app.buttons["Перевести"].firstMatch
        XCTAssertTrue(transfer.waitForExistence(timeout: 6))
        capture("10-food")
        transfer.tap()
        XCTAssertTrue(app.buttons["Отмена"].firstMatch.waitForExistence(timeout: 6))
        let review = app.buttons["transfer.review"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertFalse(review.isEnabled)
        XCTAssertEqual(review.label, "Проверить перевод")
        let hundred = app.buttons["100 ₽"].firstMatch
        XCTAssertGreaterThanOrEqual(hundred.frame.height, 44)
        hundred.tap()
        XCTAssertTrue(review.isEnabled)
        capture("11-transfer")
        review.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "100 ₽")).firstMatch.exists)
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "730,50")).firstMatch.exists)
        capture("28-transfer-review")
        alert.buttons["Отмена"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(review.isEnabled)
        app.buttons["Поменять счета местами"].firstMatch.tap()
        XCTAssertFalse(review.isEnabled)
        app.buttons["Всё"].firstMatch.tap()
        XCTAssertTrue(review.isEnabled)
        review.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "225 ₽")).firstMatch.exists)
        alert.buttons["Отмена"].tap()
    }

    func testProfileAndCalendar() {
        launch("diary")
        let profile = app.buttons["Профиль и настройки"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 12))
        profile.tap()
        XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Средний балл"].exists)
        capture("12-settings")
        app.buttons["Готово"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["diary.calendar"].tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 6))
        capture("13-calendar")
    }

    func testAccentSelectionPersistsWhenClosingProfile() {
        launch("settings")
        let done = app.buttons["Готово"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 12))
        let mint = app.buttons["Изумруд"].firstMatch
        for _ in 0..<4 {
            if mint.exists && mint.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.80))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.36))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(mint.isHittable)
        mint.tap()
        XCTAssertTrue(mint.isSelected)
        XCTAssertFalse(app.buttons["Синий"].firstMatch.isSelected)
        capture("44-appearance")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["schoolDay.1"].firstMatch.isSelected)
        capture("45-mint-day")
    }

    func testThresholdSliderAndRounding() {
        launch("grades")
        let threshold = app.staticTexts["grades.threshold"].firstMatch
        XCTAssertTrue(threshold.waitForExistence(timeout: 12))
        XCTAssertEqual(threshold.label, "4,60")
        let profile = app.buttons["Профиль и настройки"].firstMatch
        let slider = app.sliders["settings.gradeThreshold"].firstMatch
        @MainActor func dragThreshold(from: CGFloat, to: CGFloat) {
            profile.tap()
            XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForExistence(timeout: 5))
            if !slider.isHittable {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.65))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.35))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            XCTAssertTrue(slider.waitForExistence(timeout: 5))
            XCTAssertTrue(slider.isHittable)
            // Exercise both end stops. Interior detents depend on the native thumb's drag offset.
            let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
            let target = slider.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5))
            thumb.press(forDuration: 0.2, thenDragTo: target, withVelocity: XCUIGestureVelocity(120), thenHoldForDuration: 0.5)
        }
        dragThreshold(from: 0.35, to: 1.05)
        capture("21-threshold-slider")
        app.buttons["Готово"].firstMatch.tap()
        XCTAssertTrue(threshold.waitForExistence(timeout: 5))
        XCTAssertEqual(threshold.label, "4,80")
        capture("22-threshold-grades")
        dragThreshold(from: 0.94, to: -0.05)
        let rule = app.staticTexts["settings.gradeRule"].firstMatch
        XCTAssertTrue(rule.waitForExistence(timeout: 5))
        XCTAssertTrue(rule.label.contains("3,50"))
        let menu = app.descendants(matching: .any)["settings.gradeThresholdMenu"].firstMatch
        menu.tap()
        let schoolDefault = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "4,60")).firstMatch
        XCTAssertTrue(schoolDefault.waitForExistence(timeout: 5))
        capture("24-threshold-choices")
        schoolDefault.tap()
        XCTAssertTrue(rule.label.contains("3,60"))
        app.buttons["Готово"].firstMatch.tap()
        XCTAssertTrue(threshold.waitForExistence(timeout: 5))
        XCTAssertEqual(threshold.label, "4,60")
    }

    func testSubjectAndGradeForecast() {
        launch("grades")
        let algebra = app.buttons["grades.subject.Алгебра"].firstMatch
        XCTAssertTrue(algebra.waitForExistence(timeout: 12))
        algebra.tap()
        let calculator = app.buttons["Калькулятор"].firstMatch
        XCTAssertTrue(calculator.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Исправить"].exists)
        capture("14-subject")
        calculator.tap()
        let add = app.buttons["forecast.add.5"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        let reset = app.buttons["Сброс"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        let average = app.staticTexts["forecast.average"].firstMatch
        XCTAssertTrue(average.waitForExistence(timeout: 5))
        XCTAssertEqual(average.label, "4,65")
        capture("15-forecast")
        // An identifier on the entire DisclosureGroup overrides the individual mark controls.
        let disclosure = app.buttons["Изменить оценки в расчёте"].firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        disclosure.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'forecast.mark.'"))
        let mark = rows.firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 6))
        XCTAssertTrue(mark.label.contains("Оценка 5"))
        XCTAssertGreaterThan(rows.count, 1)
        mark.tap()
        let change = app.buttons["Заменить на 3"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        XCTAssertTrue(change.waitForNonExistence(timeout: 5))
        XCTAssertEqual(average.label, "4,41")
        capture("29-forecast-edit")
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 5))
        XCTAssertEqual(average.label, "4,60")
        app.buttons["Готово"].firstMatch.tap()
        XCTAssertTrue(calculator.waitForExistence(timeout: 5))
        calculator.tap()
        XCTAssertTrue(average.waitForExistence(timeout: 5))
        XCTAssertEqual(average.label, "4,60")
        XCTAssertFalse(reset.exists)
    }
}
