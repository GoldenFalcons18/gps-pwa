import XCTest

final class NativeParityActions: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func tap(_ app: XCUIApplication, _ label: String) {
        let target = app.buttons[label].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 12), "Missing: \(label)")
        target.tap()
    }

    func testRecordingControls() {
        let app = XCUIApplication()
        app.launchArguments = ["-displayMode", "0"]
        app.launch()
        tap(app, "新しいGPS記録を開始")
        tap(app, "GPS記録を一時停止")
        tap(app, "GPS記録を再開")
        tap(app, "GPS記録を終了")
        tap(app, "新しいGPS記録を開始")
        tap(app, "GPS記録を終了")
        XCTAssertTrue(app.buttons["新しいGPS記録を開始"].firstMatch.waitForExistence(timeout: 8))
    }

    func testWindAndMarkShare() {
        let app = XCUIApplication()
        app.launchArguments = ["-displayMode", "0", "--preview-wind-mark-log"]
        app.launch()
        let tag = app.textFields["mark-tag"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 12))
        tag.tap()
        tag.typeText("2S")
        let saveMark = app.buttons["record-mark"].firstMatch
        let markEnabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: saveMark)
        XCTAssertEqual(XCTWaiter.wait(for: [markEnabled], timeout: 12), .completed)
        saveMark.tap()
        tap(app, "share-marks")
        sleep(2)

        // Relaunch rather than choosing an external destination in the OS share sheet.
        app.terminate()
        app.launchArguments = ["-displayMode", "0", "--preview-wind-tab"]
        app.launch()
        let direction = app.textFields["wind-direction"].firstMatch
        XCTAssertTrue(direction.waitForExistence(timeout: 12))
        direction.tap()
        direction.typeText("360")
        let speed = app.textFields["wind-speed"].firstMatch
        speed.tap()
        speed.typeText("8.5")
        app.swipeUp()
        let saveWind = app.buttons["record-wind"].firstMatch
        let windEnabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: saveWind)
        XCTAssertEqual(XCTWaiter.wait(for: [windEnabled], timeout: 12), .completed)
        saveWind.tap()
        tap(app, "share-wind")
    }
}
