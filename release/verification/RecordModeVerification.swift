import XCTest

final class RecordModeVerification: XCTestCase {
    private func hit(_ app: XCUIApplication, _ name: String) {
        let button = app.buttons[name].firstMatch
        if !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.waitForExistence(timeout: 12), name)
        button.tap()
    }

    func testDateDeleteAndFullClear() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-displayMode", "5"]
        app.launch()
        let tag = app.textFields["mark-tag"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 15))
        tag.tap()
        tag.typeText("VERIFY")
        let record = app.buttons["record-mark"].firstMatch
        let usable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: record)
        XCTAssertEqual(XCTWaiter.wait(for: [usable], timeout: 30), .completed)
        record.tap()
        hit(app, "風")
        let direction = app.textFields["wind-direction"].firstMatch
        XCTAssertTrue(direction.waitForExistence(timeout: 12))
        direction.tap()
        direction.typeText("360")
        let speed = app.textFields["wind-speed"].firstMatch
        speed.tap()
        speed.typeText("8.5")
        app.swipeUp()
        hit(app, "record-wind")
        app.terminate()
        app.launch()
        hit(app, "風")
        let todayFormatter = DateFormatter()
        todayFormatter.locale = Locale(identifier: "en_US_POSIX")
        todayFormatter.dateFormat = "yyyy-MM-dd"
        hit(app, "wind-mark-day")
        hit(app, todayFormatter.string(from: Date()))
        XCTAssertTrue(app.staticTexts["マーク 1件・風 1件"].firstMatch.waitForExistence(timeout: 12))
        hit(app, "wind-mark-day")
        hit(app, "2026-01-01")
        XCTAssertTrue(app.staticTexts["マーク 1件・風 1件"].firstMatch.waitForExistence(timeout: 12))
        hit(app, "delete-wind-mark-day")
        let dayAlert = app.alerts["選んだ日の記録を削除しますか？"].firstMatch
        XCTAssertTrue(dayAlert.waitForExistence(timeout: 10))
        dayAlert.buttons["キャンセル"].tap()
        XCTAssertTrue(app.staticTexts["マーク 1件・風 1件"].firstMatch.exists)
        hit(app, "delete-wind-mark-day")
        dayAlert.buttons["削除"].tap()
        app.terminate()
        app.launch()
        hit(app, "風")
        XCTAssertTrue(app.staticTexts["記録済み: 3件"].firstMatch.waitForExistence(timeout: 12))
        hit(app, "マーク")
        XCTAssertTrue(app.staticTexts["記録済み: 2件"].firstMatch.waitForExistence(timeout: 12))
        hit(app, "clear-wind-mark")
        let all = app.alerts["風・マークの記録を全削除しますか？"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        all.buttons["キャンセル"].tap()
        XCTAssertTrue(app.staticTexts["記録済み: 2件"].firstMatch.exists)
        hit(app, "clear-wind-mark")
        all.buttons["全削除"].tap()
        app.terminate()
        app.launch()
        let empty = app.staticTexts["記録済み: 0件"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 12))
        hit(app, "風")
        XCTAssertTrue(empty.waitForExistence(timeout: 12))
        let disabledClear = app.buttons["clear-wind-mark"].firstMatch
        for _ in 0..<3 where !disabledClear.exists { app.swipeUp() }
        XCTAssertTrue(disabledClear.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(disabledClear.isEnabled)
    }
}
