import XCTest

@MainActor
final class DiaryUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ screen: String, large: Bool = false) {
        continueAfterFailure = false
        app.launchEnvironment["DIARY_PREVIEW"] = screen
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"] }
        app.launch()
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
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
        let progress = app.buttons["diary.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        capture("03-diary")
        let first = app.buttons["schoolDay.1"]
        let second = app.buttons["schoolDay.2"]
        first.tap()
        XCTAssertTrue(first.isSelected)
        first.press(forDuration: 0.12, thenDragTo: second)
        XCTAssertTrue(second.isSelected)
        progress.tap()
        let task = app.buttons["Готово, Алгебра"].firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 6))
        XCTAssertTrue(second.isSelected)
        capture("04-planner")
        task.tap()
        XCTAssertTrue(app.buttons["Вернуть, Алгебра"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(second.isSelected)
        app.segmentedControls.buttons["Неделя"].firstMatch.tap()
        XCTAssertTrue(app.segmentedControls.buttons["Неделя"].firstMatch.isSelected)
        capture("05-week")
    }

    func testLessonSheetAndLargeText() {
        launch("diary", large: true)
        let lesson = app.buttons["lesson.1"]
        XCTAssertTrue(lesson.waitForExistence(timeout: 12))
        capture("06-large-text")
        lesson.tap()
        XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForExistence(timeout: 5))
        capture("07-lesson")
    }

    func testSwitchFromGradesToScheduleAndBack() {
        launch("grades")
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 12))
        capture("08-grades")
        app.tabBars.buttons["Уроки"].firstMatch.tap()
        XCTAssertTrue(app.buttons["schoolDay.1"].firstMatch.waitForExistence(timeout: 6))
        capture("09-schedule")
        app.tabBars.buttons["Оценки"].firstMatch.tap()
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 6))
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
        capture("11-transfer")
    }

    func testProfileAndCalendar() {
        launch("diary")
        let profile = app.buttons["Профиль и настройки"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 12))
        profile.tap()
        XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForExistence(timeout: 6))
        capture("12-settings")
        app.buttons["Готово"].firstMatch.tap()
        app.buttons["diary.calendar"].tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 6))
        capture("13-calendar")
    }
}
