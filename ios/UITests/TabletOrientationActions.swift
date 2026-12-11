import XCTest
import UIKit

final class TabletOrientationActions: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testDashboardMenuWorksInPortraitAndLandscape() {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["SAILING_PARITY_ISOLATE_RELEASE_FEED"] = "1"
        app.launchArguments = ["-displayMode", "0"]
        app.launch()
        let menu = app.buttons["dashboard-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 30), app.debugDescription)
        let window = app.windows.firstMatch
        let picker = app.buttons["dashboard-mode-picker"].firstMatch
        let done = app.buttons["dashboard-menu-done"].firstMatch

        for (orientation, label) in [(UIDeviceOrientation.portrait, "portrait"), (.landscapeLeft, "landscape")] {
            device.orientation = orientation
            let arranged = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard window.exists, menu.exists, menu.isHittable, menu.isEnabled else { return false }
                let size = window.frame.size
                guard size.width > 0, size.height > 0 else { return false }
                return label == "portrait" ? size.height > size.width : size.width > size.height
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [arranged], timeout: 30), .completed, app.debugDescription)
            menu.tap()
            XCTAssertTrue(picker.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertTrue(done.exists && done.isHittable, app.debugDescription)
            let evidence = XCTAttachment(screenshot: app.screenshot())
            evidence.name = "iPad dashboard menu in \(label)"
            evidence.lifetime = .keepAlways
            add(evidence)
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 18), app.debugDescription)
            XCTAssertTrue(menu.isHittable, app.debugDescription)
            print("PASS iPad orientation: \(label)")
        }
    }
}
