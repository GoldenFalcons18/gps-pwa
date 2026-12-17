import XCTest

final class LocationPermissionActions: XCTestCase {
    private func openWindScreen() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SAILING_PARITY_ISOLATE_RELEASE_FEED"] = "1"
        app.launchArguments = ["-displayMode", "0", "--preview-wind-tab"]
        app.launch()
        return app
    }

    func testDeniedLocationOnWindScreen() {
        let app = openWindScreen()
        let record = app.buttons["record-wind"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.staticTexts["記録位置: GPS受信待ち"].firstMatch.waitForExistence(timeout: 25),
                      app.debugDescription)
        XCTAssertFalse(record.isEnabled, "Permission denied must not permit a wind record.")
        print("PASS iPhone location permission: Denied")
    }

    func testGrantedLocationOnWindScreen() {
        let app = openWindScreen()
        let record = app.buttons["record-wind"].firstMatch
        let coordinates = app.staticTexts["記録位置: 0.023000, 0.071000"].firstMatch
        XCTAssertTrue(coordinates.waitForExistence(timeout: 40), app.debugDescription)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate {
            _, _ in record.exists && record.isEnabled
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 20), .completed, app.debugDescription)
        print("PASS iPhone location permission: Granted")
    }
}
