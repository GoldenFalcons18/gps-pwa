import XCTest

final class NativeParityActions: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func makeParityApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SAILING_PARITY_ISOLATE_RELEASE_FEED"] = "1"
        return app
    }

    private func tap(_ app: XCUIApplication, _ label: String) {
        let target = app.buttons[label].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 12), "Missing: \(label)")
        target.tap()
    }

    func testSpeedReadingsAndUnitsOnDashboard() {
        let cases = [("missing", "—", "knot"), ("0.97744469", "1.9", "knot"),
                     ("6.32766827", "12.3", "knot"), ("51.39301302", "99.9", "knot"),
                     ("51.44445748", "100.0", "knot"), ("10", "36.0", "km/h")]
        let app = makeParityApp()
        for (sample, expected, unit) in cases {
            app.launchArguments = ["-displayMode", "0", "-metricUnits", unit == "km/h" ? "YES" : "NO",
                                   "--parity-speed-mps", sample]
            app.launch()
            let speed = app.descendants(matching: .any)["speed-seven-segment"].firstMatch
            XCTAssertTrue(speed.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertEqual(speed.label, "速度 " + expected)
            XCTAssertTrue(app.staticTexts[unit].firstMatch.waitForExistence(timeout: 12), app.debugDescription)
            XCTAssertTrue(!speed.frame.isEmpty && app.frame.contains(speed.frame), app.debugDescription)
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "iPhone-speed-\(sample)-\(expected)"
            capture.lifetime = .keepAlways
            add(capture)
            print("PASS iPhone dashboard speed: \(expected) \(unit)")
            app.terminate()
        }
    }

    func testSpeedUnitChangesThroughSettingsAndPersists() {
        let app = makeParityApp()
        // Seed only the input speed, not the setting being exercised.
        app.launchArguments = ["-displayMode", "0", "--parity-speed-mps", "10"]
        app.launch()
        func checkDashboard(_ expected: String, _ unit: String) {
            let speed = app.descendants(matching: .any)["speed-seven-segment"].firstMatch
            XCTAssertTrue(speed.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertEqual(speed.label, "速度 " + expected)
            XCTAssertTrue(app.staticTexts[unit].firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        }
        func choose(_ label: String) {
            let menu = app.buttons["dashboard-menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 12) && menu.isHittable, app.debugDescription)
            menu.tap()
            tap(app, "設定")
            let picker = app.descendants(matching: .any)["settings-speed-unit"].firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 12) && picker.isHittable, app.debugDescription)
            picker.tap()
            let option = app.buttons[label].firstMatch
            let menuReady = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND enabled == true AND hittable == true"),
                object: option
            )
            XCTAssertEqual(XCTWaiter.wait(for: [menuReady], timeout: 20), .completed,
                           "The actual speed option never became tappable: \(label), \(app.debugDescription)")
            option.tap()
            XCTAssertTrue(picker.waitForExistence(timeout: 12), app.debugDescription)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iPhone-live-speed-unit-" + label
            shot.lifetime = .keepAlways
            add(shot)
            tap(app, "完了")
        }
        choose("knot / nm")
        checkDashboard("19.4", "knot")
        choose("km/h / m・km")
        checkDashboard("36.0", "km/h")
        app.terminate()
        app.launch()
        checkDashboard("36.0", "km/h")
        print("PASS iPhone speed unit selected in Settings and restored after relaunch")
    }

    func testDetailedSettingsPersist() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "0", "--preview-settings"]
        app.launch()
        let speedSettings = app.buttons["速度・座標・時刻"].firstMatch
        if !speedSettings.isHittable { app.swipeUp() }
        XCTAssertTrue(speedSettings.waitForExistence(timeout: 12))
        speedSettings.tap()
        let toggle = app.switches["settings-twelve-hour"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        let initial = toggle.value as? String
        XCTAssertNotNil(initial)
        // Scroll the row well into view before touching the real control.
        if !toggle.isHittable || toggle.frame.midY > app.frame.maxY - 100 { app.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        let expected = initial == "1" ? "0" : "1"
        let nativeSwitch = toggle.switches.firstMatch
        if nativeSwitch.exists && nativeSwitch.isHittable {
            nativeSwitch.tap()
        } else if toggle.frame.width <= 95 {
            toggle.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.50)).tap()
        }
        func waitForFlip() -> Bool {
            let flipped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: toggle)
            return XCTWaiter.wait(for: [flipped], timeout: 14) == .completed
        }
        if !waitForFlip() {
            // On iOS 27 the wider accessibility element can be the switch's
            // row. Try the neighboring part of its trailing control once.
            XCTAssertEqual(toggle.value as? String, initial)
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.50)).tap()
            XCTAssertTrue(waitForFlip(), toggle.debugDescription)
        }
        app.terminate()
        app.launch()
        let reopened = app.buttons["速度・座標・時刻"].firstMatch
        if !reopened.isHittable { app.swipeUp() }
        reopened.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        XCTAssertEqual(toggle.value as? String, expected)
    }

    func testSignalAbandonFlagPreventsDirectResume() {
        let app = makeParityApp()
        // Temporary argument-domain preferences simulate the N flag already up.
        // Do not sound the horn or schedule a real start.
        app.launchArguments = ["-displayMode", "4", "-signalVideoStarted", "YES",
                               "-signalVideoStartAt", "0", "-signalVideoPausedSeconds", "120",
                               "-signalRestartWarningAt", "0", "-signalAbandonFlagUp", "YES",
                               "-signalHornEnabled", "NO"]
        app.launch()
        let lower = app.buttons["N旗 降下"].firstMatch
        XCTAssertTrue(lower.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["停止"].firstMatch.exists, app.debugDescription)
        for unsafe in ["開始", "再開", "一時停止", "クラス旗待ち（取消）"] {
            XCTAssertFalse(app.buttons[unsafe].firstMatch.exists, app.debugDescription)
        }
    }

    func testSignalAbandonRaiseLowerAndStop() {
        let app = makeParityApp()
        // The fixture places a simulated start in the past. All flag changes
        // and the restart cancellation must come from live screen controls.
        app.launchArguments = ["-displayMode", "4", "--preview-signal-after-race-start",
                               "-signalHornEnabled", "NO", "-signalClockOffset", "0"]
        app.launch()
        let raise = app.buttons["すべて中止 N旗"].firstMatch
        let lower = app.buttons["N旗 降下"].firstMatch
        let stop = app.buttons["停止"].firstMatch
        let countdown = app.staticTexts["signal-next-countdown"].firstMatch
        XCTAssertTrue(raise.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(countdown.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(countdown.label, "--:--")
        raise.tap()
        XCTAssertTrue(lower.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["再開"].firstMatch.exists)
        lower.tap()
        XCTAssertTrue(lower.waitForNonExistence(timeout: 12), app.debugDescription)
        let pending = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label MATCHES %@", "(00|01):[0-5][0-9]|02:00"), object: countdown)
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 15), .completed, app.debugDescription)
        let nextTitle = app.staticTexts["signal-next-title"].firstMatch
        XCTAssertTrue(nextTitle.label.contains("再予告信号"), nextTitle.label)
        XCTAssertFalse(app.buttons["開始"].firstMatch.exists)
        XCTAssertFalse(app.buttons["再開"].firstMatch.exists)
        XCTAssertTrue(stop.isHittable, app.debugDescription)
        stop.tap()
        XCTAssertTrue(app.buttons["開始"].firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(countdown.label, "--:--")
        XCTAssertFalse(stop.exists)
        XCTAssertFalse(lower.exists)
    }

    func testSignalHornControlsPersist() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "4"]
        app.launch()
        func reveal(_ element: XCUIElement) {
            for _ in 0..<4 {
                if element.exists && element.isHittable && element.frame.midY < app.frame.maxY - 58 { break }
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.77))
                let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.44))
                from.press(forDuration: 0.1, thenDragTo: to)
            }
            XCTAssertTrue(element.exists && element.isHittable, element.debugDescription)
            XCTAssertLessThan(element.frame.midY, app.frame.maxY - 58)
        }
        func openControls() {
            let disclosure = app.buttons["ホーン設定"].firstMatch
            reveal(disclosure)
            disclosure.tap()
        }
        openControls()
        let mute = app.switches["仮想ホーンを有効にする"].firstMatch
        reveal(mute)
        if mute.value as? String == "1" {
            let native = mute.switches.firstMatch
            if native.exists && native.isHittable {
                native.tap()
            } else if mute.frame.width <= 95 {
                mute.tap()
            } else {
                mute.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.50)).tap()
            }
        }
        XCTAssertEqual(mute.value as? String, "0")
        let fields = ["volume", "short", "long", "gap"]
        var expected: [String: String] = [:]
        for name in fields {
            let slider = app.sliders["signal-horn-\(name)"].firstMatch
            let display = app.staticTexts["signal-horn-\(name)-value"].firstMatch
            reveal(slider)
            XCTAssertTrue(display.exists)
            let initial = display.label
            slider.adjust(toNormalizedSliderPosition: 0.35)
            if display.label == initial { slider.adjust(toNormalizedSliderPosition: 0.65) }
            let updated = display.label
            XCTAssertNotEqual(updated, initial)
            if name == "volume" {
                guard let percent = Int(updated.replacingOccurrences(of: "%", with: "")) else {
                    return XCTFail("Invalid volume display: \(updated)")
                }
                XCTAssertTrue((0...100).contains(percent) && percent.isMultiple(of: 5))
            } else {
                guard let seconds = Double(updated.replacingOccurrences(of: "秒", with: "")) else {
                    return XCTFail("Invalid duration display: \(updated)")
                }
                XCTAssertGreaterThanOrEqual(seconds, 0.1)
                XCTAssertLessThanOrEqual(seconds, name == "gap" ? 3.0 : 10.0)
                XCTAssertEqual(seconds * 10, (seconds * 10).rounded(), accuracy: 0.0001)
            }
            expected[name] = updated
        }
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "iPhone signal horn settings after four edits"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        app.terminate()
        app.launch()
        openControls()
        reveal(mute)
        XCTAssertEqual(mute.value as? String, "0")
        for name in fields {
            let slider = app.sliders["signal-horn-\(name)"].firstMatch
            reveal(slider)
            let display = app.staticTexts["signal-horn-\(name)-value"].firstMatch
            XCTAssertTrue(display.exists)
            XCTAssertEqual(display.label, expected[name])
        }
    }

    func testSignalPostponementScheduleAndCancel() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "4", "-signalHornEnabled", "NO",
                               "-signalOrangeEnabled", "YES", "-signalOrangeDisplayedMinutes", "5",
                               "-signalClockOffset", "0"]
        app.launch()
        let raise = app.buttons["AP 掲揚"].firstMatch
        let schedule = app.buttons["AP降下手順を開始"].firstMatch
        let cancel = app.buttons["AP降下予約中（取消）"].firstMatch
        let start = app.buttons["開始"].firstMatch
        let title = app.staticTexts["signal-next-title"].firstMatch
        let countdown = app.staticTexts["signal-next-countdown"].firstMatch
        guard raise.waitForExistence(timeout: 18), raise.isHittable else {
            return XCTFail(app.debugDescription)
        }
        raise.tap()
        XCTAssertTrue(schedule.waitForExistence(timeout: 12))
        XCTAssertFalse(start.exists)
        schedule.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 12))
        let pending = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label CONTAINS %@", "AP降下"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 12), .completed)
        XCTAssertNotEqual(countdown.label, "--:--")
        XCTAssertFalse(start.exists)
        XCTAssertEqual(app.staticTexts["signal-next-direction"].firstMatch.label, "↓")
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "iPhone AP pending lowering"
        capture.lifetime = .keepAlways
        add(capture)
        cancel.tap()
        XCTAssertTrue(schedule.waitForExistence(timeout: 12))
        XCTAssertFalse(cancel.exists)
        XCTAssertFalse(start.exists)
        XCTAssertEqual(countdown.label, "--:--")
        schedule.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 12))
        tap(app, "停止")
        XCTAssertTrue(raise.waitForExistence(timeout: 12))
        XCTAssertTrue(start.exists)
        XCTAssertEqual(countdown.label, "--:--")
    }

    func testSignalRecallFlagsAndRestart() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "4", "--preview-signal-after-race-start",
                               "-signalCustomPrepFlag", "P", "-signalHornEnabled", "NO",
                               "-signalClockOffset", "0"]
        app.launch()
        let xRaise = app.buttons["個別リコール X旗"].firstMatch
        let xLower = app.buttons["X旗 降下"].firstMatch
        let generalLower = app.buttons["第一代表旗 降下"].firstMatch
        let title = app.staticTexts["signal-next-title"].firstMatch
        let countdown = app.staticTexts["signal-next-countdown"].firstMatch
        XCTAssertTrue(xRaise.waitForExistence(timeout: 18), app.debugDescription)
        xRaise.tap()
        XCTAssertTrue(xLower.waitForExistence(timeout: 12))
        XCTAssertEqual(countdown.label, "--:--")
        let x = XCTAttachment(screenshot: app.screenshot())
        x.name = "iPhone individual recall X flag"
        x.lifetime = .keepAlways
        add(x)
        xLower.tap()
        XCTAssertTrue(xRaise.waitForExistence(timeout: 12))
        XCTAssertEqual(countdown.label, "--:--")
        xRaise.tap()
        XCTAssertTrue(xLower.waitForExistence(timeout: 12))

        tap(app, "ゼネラルリコール")
        XCTAssertTrue(generalLower.waitForExistence(timeout: 12))
        XCTAssertFalse(xLower.exists)
        XCTAssertFalse(app.buttons["開始"].firstMatch.exists)
        XCTAssertFalse(app.buttons["再開"].firstMatch.exists)
        let general = XCTAttachment(screenshot: app.screenshot())
        general.name = "iPhone general recall first substitute"
        general.lifetime = .keepAlways
        add(general)
        generalLower.tap()
        XCTAssertTrue(generalLower.waitForNonExistence(timeout: 12))
        let pending = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label CONTAINS %@", "再予告信号"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 12), .completed)
        XCTAssertNotEqual(countdown.label, "--:--")
        XCTAssertFalse(app.buttons["再開"].firstMatch.exists)
        tap(app, "停止")
        XCTAssertTrue(app.buttons["開始"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(countdown.label, "--:--")
    }

    func testSignalScheduleCancelAndCommit() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "4"]
        app.launch()
        tap(app, "開始時刻を予約")
        XCTAssertTrue(app.navigationBars["開始時刻を予約"].waitForExistence(timeout: 8))
        tap(app, "キャンセル")
        XCTAssertFalse(app.navigationBars["開始時刻を予約"].exists)
        tap(app, "開始時刻を予約")
        tap(app, "予約")
        XCTAssertTrue(app.buttons["クラス旗待ち（取消）"].firstMatch.waitForExistence(timeout: 8))
        tap(app, "停止")
    }

    func testStartLineWaypointsFromSimulatorFix() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "3", "--test-start-line-fix-gap"]
        app.launch()
        let names = ["アウターマーク", "シグナルボート"]
        let buttons = names.map { app.buttons["現在地を\($0)に登録"].firstMatch }

        func waitForButtons(enabled: Bool, timeout: TimeInterval, fixPrefix: String? = nil) -> Bool {
            let check = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                buttons.allSatisfy {
                    guard $0.exists && $0.isEnabled == enabled else { return false }
                    guard let fixPrefix else { return true }
                    return ($0.value as? String)?.hasPrefix(fixPrefix) == true
                }
            }, object: nil)
            return XCTWaiter.wait(for: [check], timeout: timeout) == .completed
        }
        func readCoordinate(_ name: String, prefix: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name)：\(prefix)")).firstMatch
        }

        func register(_ name: String, using button: XCUIElement, fix prefix: String) -> Bool {
            let expected = readCoordinate(name, prefix: prefix)
            for _ in 0..<2 {
                let eligible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    button.exists && button.isHittable && button.isEnabled &&
                        ((button.value as? String)?.hasPrefix(prefix) == true)
                }, object: nil)
                guard XCTWaiter.wait(for: [eligible], timeout: 20) == .completed else {
                    XCTFail("No tappable \(name) with the expected fresh fix \(prefix): \(app.debugDescription)")
                    return false
                }
                button.tap()
                if expected.waitForExistence(timeout: 14) { return true }
            }
            XCTFail("The actual \(name) button did not persist coordinate \(prefix): \(app.debugDescription)")
            return false
        }
        for (name, button) in zip(names, buttons) {
            guard register(name, using: button, fix: "0.0200") else { return }
        }
        // The host now stops publishing fixes, then resumes at a different position.
        guard waitForButtons(enabled: false, timeout: 39) else {
            return XCTFail("The timer did not disable both endpoints without a fresh GPS fix: \(app.debugDescription)")
        }
        for name in names {
            XCTAssertTrue(readCoordinate(name, prefix: "0.0200").exists, "GPS outage replaced \(name)")
        }
        let outage = XCTAttachment(screenshot: app.screenshot())
        outage.name = "iPhone timer endpoints during GPS outage"
        outage.lifetime = .keepAlways
        add(outage)

        guard waitForButtons(enabled: true, timeout: 55, fixPrefix: "0.0205") else {
            return XCTFail("Endpoint buttons did not recover with a new GPS fix: \(app.debugDescription)")
        }
        for (name, button) in zip(names, buttons) {
            guard register(name, using: button, fix: "0.0205") else { return }
        }
        app.terminate()
        app.launch()
        for name in names {
            XCTAssertTrue(readCoordinate(name, prefix: "0.0205").waitForExistence(timeout: 15))
        }
        let recovered = XCTAttachment(screenshot: app.screenshot())
        recovered.name = "iPhone timer updated endpoints after relaunch"
        recovered.lifetime = .keepAlways
        add(recovered)
        // Selecting a duration is not an explicit line reset.
        tap(app, "3分")
        for name in names {
            XCTAssertTrue(readCoordinate(name, prefix: "0.0205").exists)
        }
        tap(app, "リセット")
        func verifyLineIsCleared() {
            for name in names {
                XCTAssertTrue(readCoordinate(name, prefix: "未設定").waitForExistence(timeout: 12))
                XCTAssertFalse(readCoordinate(name, prefix: "0.0205").exists)
            }
            let distance = app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", "スタートラインまで")).firstMatch
            XCTAssertTrue(distance.label.hasSuffix("—"), distance.label)
        }
        verifyLineIsCleared()
        app.terminate()
        app.launch()
        verifyLineIsCleared()
        let reset = XCTAttachment(screenshot: app.screenshot())
        reset.name = "iPhone start line reset persists"
        reset.lifetime = .keepAlways
        add(reset)
    }

    func testStartTimerControls() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "3"]
        app.launch()
        for duration in ["1分", "3分", "5分", "10分", "1分"] { tap(app, duration) }
        tap(app, "開始")
        XCTAssertTrue(app.buttons["一時停止"].firstMatch.waitForExistence(timeout: 8))
        tap(app, "0秒合わせ")
        tap(app, "一時停止")
        XCTAssertTrue(app.buttons["再開"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["0秒合わせ"].firstMatch.isEnabled)
        tap(app, "再開")
        tap(app, "リセット")
        XCTAssertTrue(app.buttons["開始"].firstMatch.waitForExistence(timeout: 8))

        // Let the real one-minute timer expire; no injected deadline or clock.
        tap(app, "開始")
        XCTAssertTrue(app.buttons["一時停止"].firstMatch.waitForExistence(timeout: 8))
        let finished = app.staticTexts["スタート"].firstMatch
        XCTAssertTrue(finished.waitForExistence(timeout: 75), "The timer did not reach START.")
        XCTAssertFalse(app.buttons["0秒合わせ"].firstMatch.isEnabled)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "iPhone timer at START"
        capture.lifetime = .keepAlways
        add(capture)
        tap(app, "リセット")
        XCTAssertTrue(finished.waitForNonExistence(timeout: 8))
    }

    private func openGroupJSONShare(mixed: Bool = false) -> (XCUIApplication, XCUIElement)? {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "1", "--preview-library", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments += mixed ? ["--preview-mixed-import-export"] : ["--preview-library-overlays", "--preview-group-export"]
        app.launch()
        let scope = app.buttons["map-export-scope"].firstMatch
        let groupOption = app.buttons["map-export-option-group"].firstMatch
        func hittable(_ control: XCUIElement, timeout: TimeInterval) -> Bool {
            let check = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                control.exists && control.isHittable
            }, object: nil)
            return XCTWaiter.wait(for: [check], timeout: timeout) == .completed
        }
        guard scope.waitForExistence(timeout: 25), scope.isEnabled else {
            XCTFail("Export scope is not ready: \(app.debugDescription)")
            return nil
        }
        if scope.isHittable {
            scope.tap()
        } else {
            let frame = scope.frame
            let viewport = app.frame
            let library = app.navigationBars["地点・グループ・エリア"].firstMatch
            guard library.exists, !groupOption.exists, app.alerts.count == 0,
                  frame.height >= 44, frame.width >= 44, viewport.contains(frame) else {
                XCTFail("The export scope is covered or offscreen: \(app.debugDescription)")
                return nil
            }
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iPhone-visible-export-scope-before-touch"
            shot.lifetime = .keepAlways
            add(shot)
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - viewport.minX, dy: frame.midY - viewport.minY)).tap()
        }
        guard hittable(groupOption, timeout: 15) else {
            XCTFail("The group export option is not ready: \(app.debugDescription)")
            return nil
        }
        groupOption.tap()
        let groupName = mixed ? "取込検証" : "デモ海域"
        let groupRow = app.buttons["map-export-folder-\(groupName)"].firstMatch
        guard hittable(groupRow, timeout: 15) else {
            XCTFail("The requested group is not ready: \(app.debugDescription)")
            return nil
        }
        groupRow.tap()
        guard groupRow.waitForNonExistence(timeout: 20) else {
            XCTFail("The export group chooser remained open after tapping the group: \(app.debugDescription)")
            return nil
        }
        let export = app.buttons["JSON・地点のみ"].firstMatch
        // The menu can close before a slow simulator publishes the updated
        // accessibility snapshot. Require the exact scope and a usable export
        // control before tapping; the exported bytes are checked independently.
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard (scope.value as? String) == groupName else { return false }
            return export.exists && export.isEnabled && export.isHittable
        }, object: nil)
        guard XCTWaiter.wait(for: [chosen], timeout: 50) == .completed else {
            XCTFail("The selected export group never became usable: \(app.debugDescription)")
            return nil
        }
        let preview = app.descendants(matching: .any)["LP.CaptionBar.TopCaption"].firstMatch
        let nativeSheet = app.descendants(matching: .any)["ActivityListView"].firstMatch
        export.tap()
        // XCTest may tap while the UIKit menu is still dismissing. If the
        // same enabled export row is still visible, tap its actual center once.
        if !nativeSheet.waitForExistence(timeout: 12) && export.exists && export.isEnabled &&
            scope.exists && (scope.value as? String) == groupName &&
            app.frame.contains(export.frame) && !export.frame.isEmpty && !app.alerts.firstMatch.exists {
            let frame = export.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)).tap()
        }
        // iOS presents the filename without its extension in the native caption.
        // The .json file and its selected contents are checked separately on disk.
        guard nativeSheet.waitForExistence(timeout: 40) else {
            XCTFail("The native share sheet did not open: \(app.debugDescription)")
            return nil
        }
        if mixed {
            // The local-save/reimport test needs the exact filename to find its copy.
            guard preview.waitForExistence(timeout: 45) else {
                XCTFail("The share sheet opened but never showed its export filename: \(app.debugDescription)")
                return nil
            }
            XCTAssertTrue(preview.label.hasPrefix("SailingGPS-waypoints-"), preview.label)
            return (app, preview)
        }
        return (app, nativeSheet)
    }

    func testWaypointCoordinateKeyboardFourDigitsAndFormatSwitch() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "1", "--preview-waypoint"]
        app.launch()
        let format = app.buttons["coordinate-format-1"].firstMatch
        XCTAssertTrue(format.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["coordinate-format-0"].tap()
        app.buttons["coordinate-format-2"].tap()
        format.tap()
        app.buttons["coordinate-keyboard"].tap()
        func enter(_ identifier: String, _ value: String) {
            let field = app.textFields[identifier].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
            let clear = app.buttons["clear-\(identifier)"].firstMatch
            XCTAssertTrue(clear.waitForExistence(timeout: 8), app.debugDescription)
            clear.tap()
            field.tap()
            field.typeText(value)
            XCTAssertEqual(field.value as? String, value)
        }
        enter("coordinate-lat-0", "35")
        enter("coordinate-lat-1", "17.9768")
        enter("coordinate-lon-0", "139")
        enter("coordinate-lon-1", "29.1562")
        tap(app, "適用")
        let latitude = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "35°17.9768")).firstMatch
        let longitude = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "139°29.1562")).firstMatch
        XCTAssertTrue(latitude.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(longitude.exists)
        app.buttons["coordinate-format-2"].tap()
        app.buttons["coordinate-format-0"].tap()
        format.tap()
        XCTAssertTrue(latitude.waitForExistence(timeout: 8))
        XCTAssertTrue(longitude.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "waypoint-four-decimal-minutes"
        shot.lifetime = .keepAlways
        add(shot)
        tap(app, "キャンセル")
    }

    func testNavigationMapFullScreenAndReturnForBothProviders() {
        let app = makeParityApp()
        for provider in ["apple", "openfreemap"] {
            app.launchArguments = ["-displayMode", "1", "-mapProvider", provider, "-showMapWaypoints", "NO"]
            app.launch()
            let toggle = app.buttons["map-fullscreen-toggle"].firstMatch
            let follow = app.buttons["現在地へ追従"].firstMatch
            let zoom = app.buttons["地図を拡大"].firstMatch
            let target = app.buttons["目標"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertEqual(toggle.frame.width, 44, accuracy: 2)
            XCTAssertEqual(toggle.frame.height, 44, accuracy: 2)
            XCTAssertTrue(toggle.isHittable)
            XCTAssertTrue(follow.isHittable)
            XCTAssertTrue(target.exists)
            let normalBottom = follow.frame.midY
            toggle.tap()
            let expanded = NSPredicate(format: "label == %@", "地図の全画面表示を終了")
            expectation(for: expanded, evaluatedWith: toggle)
            waitForExpectations(timeout: 8)
            XCTAssertTrue(follow.isHittable)
            XCTAssertTrue(zoom.isHittable)
            XCTAssertFalse(target.exists)
            XCTAssertGreaterThan(follow.frame.midY - normalBottom, app.frame.height * 0.25)
            zoom.tap()
            follow.tap()
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "map-fullscreen-\(provider)"
            shot.lifetime = .keepAlways
            add(shot)
            toggle.tap()
            XCTAssertTrue(target.waitForExistence(timeout: 8))
            XCTAssertEqual(toggle.label, "地図を全画面表示")
            XCTAssertEqual(follow.frame.midY, normalBottom, accuracy: 16)
            app.terminate()
        }
    }

    func testOpenFreeMapLongPressOpensActionsAtPressedCoordinate() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "1", "-mapProvider", "openfreemap", "-showMapWaypoints", "NO"]
        app.launch()
        let follow = app.buttons["現在地へ追従"].firstMatch
        let zoom = app.buttons["地図を拡大"].firstMatch
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(zoom.waitForExistence(timeout: 15), app.debugDescription)
        let mapButtonRow = zoom.frame.midY
        let width = app.frame.width
        let action = app.staticTexts["地図の操作"].firstMatch
        let copy = app.buttons["座標をコピー"].firstMatch
        let coordinatePattern = #"^[0-9]+°[0-9]+\.[0-9]{4}′[NS], [0-9]+°[0-9]+\.[0-9]{4}′[EW]$"#
        let coordinateLabel = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", coordinatePattern)).firstMatch
        // Use the real zoom and follow controls to locate the map's unobstructed
        // row, then send a physical long press in two distinct map positions.
        let left = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: width * 0.27, dy: mapButtonRow - app.frame.minY))
        let middle = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: width * 0.58, dy: mapButtonRow - app.frame.minY))
        func readPressedCoordinate(_ point: XCUICoordinate, name: String) -> String {
            XCTAssertFalse(action.exists)
            point.press(forDuration: 1.2)
            XCTAssertTrue(action.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertTrue(coordinateLabel.waitForExistence(timeout: 8), app.debugDescription)
            let label = coordinateLabel.label
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            add(screenshot)
            XCTAssertTrue(copy.isHittable)
            copy.tap()
            XCTAssertTrue(action.waitForNonExistence(timeout: 8))
            print("QA_MAP_COPY_DISPLAY: \(label)")
            return label
        }
        let before = readPressedCoordinate(left, name: "OpenFreeMap before drag")
        let secondPosition = readPressedCoordinate(middle, name: "OpenFreeMap second point")
        XCTAssertNotEqual(before, secondPosition, "Separate map presses must report different coordinates.")

        // A real swipe, not the preview hook, must move the coordinate under
        // the same screen position by more than sub-meter GPS fixture jitter.
        left.press(forDuration: 0.08, thenDragTo: middle)
        let after = readPressedCoordinate(left, name: "OpenFreeMap after drag")
        func degrees(_ label: String) -> [Double] {
            label.components(separatedBy: ", ").compactMap { axis in
                let pieces = axis.split(whereSeparator: { $0 == "°" || $0 == "′" })
                guard pieces.count == 3, let d = Double(pieces[0]), let m = Double(pieces[1]) else { return nil }
                let sign: Double = pieces[2] == "S" || pieces[2] == "W" ? -1 : 1
                return sign * (d + m / 60)
            }
        }
        let prior = degrees(before), current = degrees(after)
        guard prior.count == 2, current.count == 2 else {
            XCTFail("Could not parse map readings before/after drag: \(before), \(after)")
            return
        }
        XCTAssertGreaterThan(hypot(prior[0] - current[0], prior[1] - current[1]), 0.00004,
                             "The same screen point did not move far enough after the drag: \(before), \(after)")
        print("Live OpenFreeMap drag shifted the pressed coordinate: \(before) -> \(after)")

        // Read the live renderer at the same two physical points at each scale.
        // At this near-equator fixture, the angular distance halves per zoom level.
        func span(_ a: String, _ b: String) -> Double {
            let lhs = degrees(a), rhs = degrees(b)
            guard lhs.count == 2, rhs.count == 2 else {
                XCTFail("Could not parse viewport measurements: \(a), \(b)")
                return .nan
            }
            return hypot(lhs[0] - rhs[0], lhs[1] - rhs[1])
        }
        let pannedSpan = span(after, readPressedCoordinate(middle, name: "OpenFreeMap panned second point"))
        XCTAssertGreaterThan(pannedSpan, 0.00008)
        XCTAssertTrue(zoom.isHittable && zoom.isEnabled)
        zoom.tap()
        let closer = readPressedCoordinate(left, name: "OpenFreeMap zoom in left")
        let closerSpan = span(closer, readPressedCoordinate(middle, name: "OpenFreeMap zoom in second point"))
        XCTAssertEqual(closerSpan / pannedSpan, 0.5, accuracy: 0.08,
                       "Zoom + must halve the coordinate distance between the same fingers.")
        let zoomOut = app.buttons["地図を縮小"].firstMatch
        XCTAssertTrue(zoomOut.isHittable && zoomOut.isEnabled)
        zoomOut.tap()
        let wider = readPressedCoordinate(left, name: "OpenFreeMap zoom out left")
        let widerSpan = span(wider, readPressedCoordinate(middle, name: "OpenFreeMap zoom out second point"))
        XCTAssertEqual(widerSpan / pannedSpan, 1.0, accuracy: 0.08)
        let dragDistance = span(before, after)
        XCTAssertLessThan(span(after, wider), dragDistance * 0.20,
                          "Restoring the scale must not recenter the panned map.")
        XCTAssertTrue(follow.isHittable && follow.isEnabled)
        follow.tap()
        let recovered = readPressedCoordinate(left, name: "OpenFreeMap GPS follow left")
        let recoveredSpan = span(recovered, readPressedCoordinate(middle, name: "OpenFreeMap GPS follow second point"))
        XCTAssertLessThan(span(before, recovered), dragDistance * 0.20,
                          "Follow must return to the synthetic GPS viewport, not the panned one.")
        XCTAssertEqual(recoveredSpan / pannedSpan, 1.0, accuracy: 0.08,
                       "Following must preserve the chosen zoom scale.")
        print("Live OpenFreeMap buttons: span \(pannedSpan) -> \(closerSpan) -> \(widerSpan); Follow restored \(recovered), span \(recoveredSpan)")
    }

    func testOpenFreeMapVisiblePinEditsAndHiddenPinOpensMapActions() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "1", "-mapProvider", "openfreemap", "--target-none"]
        app.launch()
        let zoom = app.buttons["地図を拡大"].firstMatch
        XCTAssertTrue(zoom.waitForExistence(timeout: 15), app.debugDescription)
        let row = zoom.frame.midY - app.frame.minY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let pinSpot = origin.withOffset(CGVector(dx: app.frame.width * 0.27, dy: row))
        let emptySpot = origin.withOffset(CGVector(dx: app.frame.width * 0.58, dy: row))
        let actions = app.staticTexts["地図の操作"].firstMatch
        let show = app.buttons["ウェイポイントを表示"].firstMatch
        let hide = app.buttons["ウェイポイントを非表示"].firstMatch
        let name = app.descendants(matching: .any)["waypointName"].firstMatch
        let noTarget = app.staticTexts["設定目標"].firstMatch
        XCTAssertTrue(noTarget.waitForExistence(timeout: 10), app.debugDescription)

        func enterPinNameSuffix(_ suffix: String) {
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 12), app.debugDescription)
            name.tap()
            if !keyboard.waitForExistence(timeout: 8) && name.isHittable {
                // Tap the actual editable area once more if the sheet was still settling.
                name.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).tap()
            }
            guard keyboard.waitForExistence(timeout: 15) else {
                XCTFail("The waypoint name did not receive keyboard focus. \(app.debugDescription)")
                return
            }
            name.typeText(suffix)
        }

        // A genuine long press creates a disposable fixture at the same screen
        // point used later. This avoids an assumed pin location or a preview sheet.
        pinSpot.press(forDuration: 1.2)
        XCTAssertTrue(actions.waitForExistence(timeout: 15), app.debugDescription)
        if show.exists {
            show.tap()
            XCTAssertTrue(actions.waitForNonExistence(timeout: 8))
            pinSpot.press(forDuration: 1.2)
            XCTAssertTrue(actions.waitForExistence(timeout: 15))
        }
        XCTAssertTrue(hide.isHittable)
        tap(app, "ここにウェイポイントを作成")
        XCTAssertTrue(name.waitForExistence(timeout: 12), app.debugDescription)
        enterPinNameSuffix(" MAP PIN QA\nLINE2")
        guard let savedName = name.value as? String, savedName.contains("MAP PIN QA\nLINE2") else {
            XCTFail("The synthetic pin name was not entered.")
            return
        }
        tap(app, "完了")
        XCTAssertTrue(name.waitForNonExistence(timeout: 12))

        pinSpot.press(forDuration: 1.2)
        XCTAssertTrue(name.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(name.value as? String, savedName)
        XCTAssertFalse(actions.isHittable)
        enterPinNameSuffix(" CANCEL")
        XCTAssertNotEqual(name.value as? String, savedName)
        tap(app, "キャンセル")
        XCTAssertTrue(name.waitForNonExistence(timeout: 12))

        emptySpot.press(forDuration: 1.2)
        XCTAssertTrue(actions.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(hide.isHittable)
        hide.tap()
        XCTAssertTrue(actions.waitForNonExistence(timeout: 8))
        pinSpot.press(forDuration: 1.2)
        XCTAssertTrue(actions.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(name.exists)
        XCTAssertTrue(show.isHittable)
        show.tap()
        XCTAssertTrue(actions.waitForNonExistence(timeout: 8))

        pinSpot.press(forDuration: 1.2)
        XCTAssertTrue(name.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(name.value as? String, savedName, "Cancel and visibility toggles must preserve the same saved pin.")
        tap(app, "キャンセル")
        XCTAssertTrue(name.waitForNonExistence(timeout: 12))
        XCTAssertTrue(noTarget.isHittable, "Editing or hiding a waypoint must not change the active navigation target.")
        print("Live OpenFreeMap pin: visible press edited the saved pin; hidden press opened map actions; cancelling preserved its name and target")
    }

    func testMapExportGroupShowsShareSheet() {
        guard let (app, nativeSheet) = openGroupJSONShare() else { return }
        let shareAttachment = XCTAttachment(screenshot: app.screenshot())
        shareAttachment.name = "iPhone map group JSON ready to share"
        shareAttachment.lifetime = .keepAlways
        add(shareAttachment)
        // Do not choose an external recipient. Return to the same map library.
        let close = app.buttons["header.closeButton"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        close.tap()
        XCTAssertTrue(nativeSheet.waitForNonExistence(timeout: 25))
        let library = app.buttons["map-library-import"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 12))
        XCTAssertTrue(library.isHittable)
    }

    func testMapFilesSaveImportNewAndRejectDuplicatesAfterRestart() {
        guard let (app, preview) = openGroupJSONShare(mixed: true) else { return }
        let filename = preview.label
        print("Map Files fixture: \(filename)")
        let saveAction = app.cells["Save to Files"].firstMatch
        guard saveAction.waitForExistence(timeout: 25), saveAction.isHittable else {
            XCTFail("Save to Files is not actionable: \(app.debugDescription)")
            return
        }
        saveAction.tap()

        // A remote action may register before the system share sheet has settled.
        // Retry only when the same share sheet is still visible and actionable.
        // Never pick a suggested destination or any external recipient.
        let local = app.staticTexts["On My iPhone"].firstMatch
        let browse = app.buttons["Browse"].firstMatch
        if !local.waitForExistence(timeout: 12) {
            if preview.exists && saveAction.exists && saveAction.isHittable {
                saveAction.tap()
                _ = local.waitForExistence(timeout: 12)
            }
            if !local.exists && browse.exists && browse.isHittable { browse.tap() }
        }
        guard local.waitForExistence(timeout: 25), local.isHittable else {
            XCTFail("Local Files destination is not actionable: \(app.debugDescription)")
            return
        }
        local.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 25), app.debugDescription)
        save.tap()

        // Observe the app-owned library becoming usable again, not transient
        // accessibility nodes in the remote provider. The shell independently
        // checks the bytes at the local destination, and the real import below
        // checks that the picker can read back the selected file.
        let library = app.buttons["map-library-import"].firstMatch
        let returned = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                library.exists && library.isHittable && library.isEnabled
            }, object: nil
        )
        guard XCTWaiter.wait(for: [returned], timeout: 100) == .completed else {
            let evidence = XCTAttachment(screenshot: app.screenshot())
            evidence.name = "Map library did not become usable after local Files Save"
            evidence.lifetime = .keepAlways
            add(evidence)
            XCTFail("Local Save did not return to an actionable map library.")
            return
        }
        app.terminate()
        let normalLaunch = ["-displayMode", "1", "--preview-library", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments = normalLaunch + ["--preview-mixed-import-baseline"]
        app.launch()
        importLocalMapFile(filename, in: app, added: 1, skipped: 1)

        // No fixture flag on restart: both points must come from the saved library.
        app.terminate()
        app.launchArguments = normalLaunch
        app.launch()
        importLocalMapFile(filename, in: app, added: 0, skipped: 2)
    }

    private func importLocalMapFile(_ filename: String, in app: XCUIApplication, added: Int, skipped: Int) {
        let library = app.buttons["map-library-import"].firstMatch
        let browse = app.buttons["Browse"].firstMatch
        let file = app.descendants(matching: .any).matching(NSPredicate(format:
            "label BEGINSWITH %@ OR identifier ENDSWITH %@", filename, filename + ".json")).firstMatch
        func waitFor(_ timeout: TimeInterval, _ ready: @escaping () -> Bool) -> Bool {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in ready() }, object: nil)
            return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
        }
        func pickerReady() -> Bool { browse.isHittable || file.isHittable }
        func tapLibraryImport() -> Bool {
            guard library.exists, library.isEnabled && !app.alerts.firstMatch.exists else { return false }
            if library.isHittable {
                library.tap()
                return true
            }
            // XCTest can misclassify the SwiftUI Form button during modal
            // presentation. Touch its real on-screen position only after
            // confirming the foreground library and the entire row's bounds.
            let navigation = app.navigationBars["地点・グループ・エリア"].firstMatch
            let appFrame = app.frame
            let row = library.frame
            guard navigation.exists, !row.isEmpty, appFrame.contains(row),
                  row.minY >= navigation.frame.maxY, !pickerReady() else { return false }
            print("Library import XCTest hit test was unavailable; touching the visible row at \(row).")
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: row.midX - appFrame.minX, dy: row.midY - appFrame.minY)).tap()
            return true
        }
        guard library.waitForExistence(timeout: 20) else {
            XCTFail("Library import was not visible: \(app.debugDescription)")
            return
        }
        if !pickerReady() {
            _ = tapLibraryImport()
            if !waitFor(12, pickerReady) {
                // Retry only while the real picker is still not actionable.
                _ = tapLibraryImport()
            }
        }
        guard waitFor(30, pickerReady) else {
            XCTFail("Native file picker did not open: \(app.debugDescription)")
            return
        }
        // Recents can omit a saved file, and the picker may also reopen at the
        // prior destination with the exact file already visible.
        if !file.isHittable { browse.tap() }
        if !file.waitForExistence(timeout: 8) {
            let localLocation = app.staticTexts["On My iPhone"].firstMatch
            // Browse can reopen to its last subfolder. Return to Locations if needed.
            if !localLocation.isHittable {
                let back = app.navigationBars.buttons.matching(NSPredicate(format:
                    "label == %@ OR label == %@", "Browse", "Locations")).firstMatch
                if back.isHittable { back.tap() }
            }
            if localLocation.isHittable { localLocation.tap() }
        }
        guard file.waitForExistence(timeout: 30), file.isHittable else {
            XCTFail("Saved local file not available in Browse: \(filename)\n\(app.debugDescription)")
            return
        }
        file.tap()
        let expected = "追加 \(added)件・重複 \(skipped)件"
        let confirm = app.alerts["ウェイポイントを取り込みますか？"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(confirm.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", expected)).firstMatch.exists,
                      confirm.debugDescription)
        let commit = confirm.buttons["追加する"].firstMatch
        XCTAssertTrue(commit.isHittable)
        commit.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 20))
        let receipt = app.alerts["ウェイポイントの入出力"].firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(receipt.staticTexts[expected].exists, receipt.debugDescription)
        receipt.buttons["OK"].firstMatch.tap()
        XCTAssertTrue(receipt.waitForNonExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(library.waitForExistence(timeout: 20), app.debugDescription)
        tap(app, "閉じる")
    }

    func testCircleEditorUnitSwitchPreservesPhysicalRadius() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "1", "--preview-library-overlays",
                               "--preview-library", "--preview-circle-editor",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let radius = app.textFields["map-circle-radius"].firstMatch
        XCTAssertTrue(radius.waitForExistence(timeout: 20), app.debugDescription)
        let meters = app.buttons["m"].firstMatch
        let kilometers = app.buttons["km"].firstMatch
        func assertRadius(_ expected: Double, unit: XCUIElement) {
            let updated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard unit.exists, unit.isSelected,
                      let text = radius.value as? String, let value = Double(text) else { return false }
                return abs(value - expected) < 0.000001
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 20), .completed, app.debugDescription)
        }
        assertRadius(200, unit: meters)
        XCTAssertTrue(kilometers.isHittable, app.debugDescription)
        kilometers.tap()
        assertRadius(0.2, unit: kilometers)
        XCTAssertTrue(meters.isHittable, app.debugDescription)
        meters.tap()
        assertRadius(200, unit: meters)
        let cancel = app.buttons["キャンセル"].firstMatch
        XCTAssertTrue(cancel.isHittable, app.debugDescription)
        cancel.tap()
        XCTAssertTrue(radius.waitForNonExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["map-library-import"].firstMatch.waitForExistence(timeout: 20),
                      app.debugDescription)
        print("PASS iPhone circle editor: m → km → m preserves a 200 m radius; Cancel returns to the library")
    }

    func testMapGroupDeleteCancelAndCommit() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "1", "--preview-library-overlays", "--preview-library"]
        app.launch()
        let close = app.buttons["閉じる"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 12))
        let menu = app.descendants(matching: .any)["map-group-menu-デモ海域"].firstMatch
        for _ in 0..<3 where !menu.isHittable { app.swipeUp() }
        XCTAssertTrue(menu.isHittable)
        let confirm = app.alerts["グループを削除しますか？"].firstMatch
        func requestDeletion() {
            XCTAssertTrue(menu.isHittable, app.debugDescription)
            menu.tap()
            let action = app.buttons["削除・地点はメインフォルダへ"].firstMatch
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND hittable == true AND enabled == true"),
                object: action
            )
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, app.debugDescription)
            action.tap()
            XCTAssertTrue(confirm.waitForExistence(timeout: 15), app.debugDescription)
        }
        requestDeletion()
        let cancel = confirm.buttons["キャンセル"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        cancel.tap()
        guard confirm.waitForNonExistence(timeout: 30) else {
            XCTFail("The group deletion alert stayed open after cancelling: \(app.debugDescription)")
            return
        }
        guard close.waitForExistence(timeout: 25), menu.waitForExistence(timeout: 25) else {
            XCTFail("Cancelling must preserve the group and return to the library: \(app.debugDescription)")
            return
        }
        for _ in 0..<3 where !menu.isHittable { app.swipeUp() }
        let returned = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true AND enabled == true"),
            object: menu
        )
        guard XCTWaiter.wait(for: [returned], timeout: 25) == .completed else {
            XCTFail("The preserved group's menu did not become usable: \(app.debugDescription)")
            return
        }
        requestDeletion()
        let delete = confirm.buttons["グループを削除"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 8))
        delete.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(menu.waitForNonExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(close.waitForExistence(timeout: 15), app.debugDescription)
        tap(app, "閉じる")
    }

    func testMapImportPickerCancelReturnsToLibrary() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "1", "--preview-library", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let importButton = app.buttons["map-library-import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 12))
        importButton.tap()
        // Wait for the real picker action, not its Browse tab. Files may
        // restore a different tab, or publish the remote tab bar late.
        let cancel = app.buttons.matching(NSPredicate(
            format: "label IN %@", ["Cancel", "キャンセル"]
        )).firstMatch
        let pickerReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true AND enabled == true"), object: cancel)
        XCTAssertEqual(XCTWaiter.wait(for: [pickerReady], timeout: 55), .completed, app.debugDescription)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 18))
        let library = app.navigationBars["地点・グループ・エリア"].firstMatch
        let close = library.buttons["閉じる"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(importButton.exists && importButton.isEnabled, "The original import row must still be available.")
        XCTAssertFalse(app.alerts["ウェイポイントを取り込みますか？"].exists)
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        close.tap()
        XCTAssertTrue(library.waitForNonExistence(timeout: 20), app.debugDescription)
    }

    func testMenuOpensAllSixModesAndCancelsWithoutChangingMode() {
        verifyModeMenu(compact: false)
    }

    func testPhoneDashboardRemainsPortraitOnRotationRequest() {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "0"]
        app.launch()
        let nav = app.buttons["dashboard-menu"].firstMatch
        guard nav.waitForExistence(timeout: 30) else {
            XCTFail("The dashboard did not appear in portrait")
            return
        }
        device.orientation = .landscapeLeft
        XCTAssertEqual(device.orientation, .landscapeLeft)
        let window = app.windows.firstMatch
        XCTAssertGreaterThan(window.frame.width, 0)
        XCTAssertGreaterThan(window.frame.height, window.frame.width, "The iPhone app window must stay portrait")
        guard nav.isEnabled, nav.isHittable else {
            XCTFail("The portrait dashboard menu stopped accepting taps: \(app.debugDescription)")
            return
        }
        nav.tap()
        XCTAssertTrue(app.buttons["dashboard-mode-picker"].firstMatch.waitForExistence(timeout: 18))
        app.buttons["dashboard-menu-done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["dashboard-menu-done"].firstMatch.waitForNonExistence(timeout: 18))
        XCTAssertTrue(nav.isHittable)
        let evidence = XCTAttachment(screenshot: app.screenshot())
        evidence.name = "iPhone portrait dashboard remains usable after simulated rotation request"
        evidence.lifetime = .keepAlways
        add(evidence)
        print("PASS iPhone portrait dashboard remained usable with a landscape device request")
    }

    func testCompactModeMenuOpensAllSixModes() {
        verifyModeMenu(compact: true)
    }

    private func verifyModeMenu(compact: Bool) {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "3"]
        app.launch()
        if compact {
            XCTAssertGreaterThan(app.frame.width, 0)
            XCTAssertLessThanOrEqual(app.frame.width, 390, "Expected a compact iPhone in portrait: \(app.frame)")
            XCTAssertGreaterThan(app.frame.height, app.frame.width)
            print("Compact iPhone viewport: \(app.frame.width) x \(app.frame.height) points")
        }
        let modes = ["スピードメーター", "ナビゲーション", "セーリング", "タイマー", "シグナル", "風・マーク記録"]
        let nav = app.buttons["dashboard-menu"].firstMatch
        let modeTile = app.buttons["dashboard-mode-picker"].firstMatch
        let selector = app.staticTexts["モード選択"].firstMatch
        let modeHeader = app.buttons["モード切替"].firstMatch
        func confirmMode(_ name: String) {
            let selected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND value == %@", name), object: modeHeader
            )
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 20), .completed, app.debugDescription)
        }
        func chooseButton(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        func attachMenuEvidence(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func mainMenu() {
            // A compact dashboard can take a full AX snapshot after a mode
            // transition. Wait for the new button before testing its properties.
            guard nav.waitForExistence(timeout: 30) else {
                attachMenuEvidence("Dashboard-menu-missing")
                XCTFail("Dashboard menu never appeared: \(app.debugDescription)")
                return
            }
            guard nav.isEnabled else {
                attachMenuEvidence("Dashboard-menu-disabled")
                XCTFail("Dashboard menu is disabled: \(app.debugDescription)")
                return
            }
            let frame = nav.frame
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            if !nav.isHittable {
                // After Done the AX snapshot can report an on-screen button
                // as not hittable. Test a real touch at the displayed target.
                attachMenuEvidence("Dashboard-menu-before-direct-touch")
                let window = app.frame
                guard window.contains(frame), !modeTile.exists, !selector.exists, app.alerts.count == 0 else {
                    XCTFail("Dashboard menu is covered or offscreen: \(app.debugDescription)")
                    return
                }
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: frame.midX - window.minX, dy: frame.midY - window.minY)).tap()
            } else {
                XCTAssertTrue(nav.isHittable, app.debugDescription)
                nav.tap()
            }
        }
        func chooseMode() {
            guard modeTile.waitForExistence(timeout: 25) else {
                attachMenuEvidence("Dashboard-menu-did-not-open")
                XCTFail("The real mode-picker button did not appear in the dashboard menu")
                return
            }
            modeTile.tap()
            XCTAssertTrue(selector.waitForExistence(timeout: 12), app.debugDescription)
            if !compact {
                for name in modes {
                    XCTAssertTrue(chooseButton(name).exists, "Missing mode: \(name)")
                }
            }
        }
        mainMenu()
        chooseMode()
        if compact {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "Compact-iPhone-mode-picker"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        tap(app, "キャンセル")
        XCTAssertTrue(selector.waitForNonExistence(timeout: 12))
        chooseMode() // the parent menu must still be open
        tap(app, "戻る")
        XCTAssertTrue(selector.waitForNonExistence(timeout: 12))
        let menuDone = app.buttons["dashboard-menu-done"].firstMatch
        XCTAssertTrue(menuDone.waitForExistence(timeout: 12), app.debugDescription)
        menuDone.tap()
        XCTAssertTrue(menuDone.waitForNonExistence(timeout: 12), app.debugDescription)
        confirmMode("タイマー")
        for name in modes {
            mainMenu()
            chooseMode()
            let button = chooseButton(name)
            if compact {
                for _ in 0..<5 {
                    if button.exists && button.isHittable { break }
                    app.swipeUp()
                }
                XCTAssertTrue(button.exists && button.isHittable, "Unreachable compact mode: \(name)")
            }
            button.tap()
            XCTAssertTrue(selector.waitForNonExistence(timeout: 12))
            if name == "風・マーク記録" {
                let title = app.staticTexts["wind-mark-title"].firstMatch
                let done = app.buttons["wind-mark-done"].firstMatch
                XCTAssertTrue(title.waitForExistence(timeout: 15), app.debugDescription)
                let ready = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "exists == true AND hittable == true AND enabled == true"),
                    object: done
                )
                XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, app.debugDescription)
                if compact {
                    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    attachment.name = "Compact-iPhone-wind-mark-before-Done"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
                if compact {
                    let windTab = app.segmentedControls.buttons["風"].firstMatch
                    XCTAssertTrue(windTab.waitForExistence(timeout: 10) && windTab.isHittable, app.debugDescription)
                    windTab.tap()
                    XCTAssertTrue(app.textFields["wind-direction"].waitForExistence(timeout: 10),
                                  "Wind tab must receive a real tap before closing")
                    XCTAssertTrue(app.frame.contains(done.frame))
                    XCTAssertGreaterThan(done.frame.midY, app.frame.midY,
                                         "Enlarged-text Done must be in the reachable footer")
                }
                done.tap()
                if compact && !title.waitForNonExistence(timeout: 5) && done.exists && done.isEnabled {
                    // Exercise the real footer hit target, not an artificial dismiss.
                    let frame = done.frame
                    let window = app.frame
                    XCTAssertTrue(window.contains(frame) && frame.width >= 44 && frame.height >= 44)
                    print("Touching displayed Wind Done footer center after the element tap did not return")
                    app.coordinate(withNormalizedOffset: .zero)
                        .withOffset(CGVector(dx: frame.midX - window.minX, dy: frame.midY - window.minY)).tap()
                }
                if compact {
                    // Prove dismissal by opening and closing the underlying menu
                    // with actual touches; no redundant negative AX snapshot.
                    confirmMode(modes[0])
                    mainMenu()
                    XCTAssertTrue(menuDone.waitForExistence(timeout: 18), "Dashboard menu did not reopen after Wind Done")
                    XCTAssertTrue(menuDone.isHittable)
                    menuDone.tap()
                    confirmMode(modes[0])
                } else {
                    if !title.waitForNonExistence(timeout: 15) {
                        attachMenuEvidence("iPhone-wind-mark-after-Done-failure")
                        XCTFail("Wind/mark Done did not return to the dashboard: \(app.debugDescription)")
                    }
                    XCTAssertTrue(done.waitForNonExistence(timeout: 5))
                    confirmMode(modes[0])
                }
            } else {
                confirmMode(name)
            }
            print("PASS iPhone \(compact ? "compact " : "")menu mode: \(name)")
        }
        if compact {
            app.terminate()
            app.launchArguments = []
            app.launch()
            confirmMode(modes[0])
            print("PASS iPhone compact: speedometer restored after closing wind log and relaunching")
        }
    }

    func testRecordingControls() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "0"]
        app.launch()
        tap(app, "新しいGPS記録を開始")
        let pause = app.buttons["GPS記録を一時停止"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 12), app.debugDescription)
        // Check the actual simulator Home transition, not a physical screen lock.
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func isBackground(_ state: XCUIApplication.State) -> Bool {
            state == .runningBackground || state == .runningBackgroundSuspended
        }
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(home.wait(for: .runningForeground, timeout: 15),
                      "SpringBoard did not come to the foreground")
        // SpringBoard may reach foreground before XCTest refreshes the app's state.
        let transitioned = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in isBackground(app.state) },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [transitioned], timeout: 12), .completed,
                       "SpringBoard state \(home.state.rawValue); recording app state \(app.state.rawValue)")
        let backgroundStart = Date().timeIntervalSince1970
        // The external simctl Core Location fixture continues feeding while Home is frontmost.
        RunLoop.current.run(until: Date().addingTimeInterval(14))
        XCTAssertEqual(home.state, .runningForeground)
        XCTAssertTrue(isBackground(app.state), "Unexpected app state \(app.state.rawValue) at end of Home dwell")
        let backgroundEnd = Date().timeIntervalSince1970
        print("PARITY_IPHONE_HOME_SECONDS \(backgroundStart) \(backgroundEnd)")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 12))
        tap(app, "GPS記録を一時停止")
        tap(app, "GPS記録を再開")
        tap(app, "GPS記録を終了")
        tap(app, "新しいGPS記録を開始")
        tap(app, "GPS記録を終了")
        XCTAssertTrue(app.buttons["新しいGPS記録を開始"].firstMatch.waitForExistence(timeout: 8))
    }

    func testTrackGpxOpensSystemShare() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "3"]
        app.launch()
        tap(app, "メニュー")
        let listTile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "航跡一覧")).firstMatch
        XCTAssertTrue(listTile.waitForExistence(timeout: 12), app.debugDescription)
        listTile.tap()
        let gpx = app.buttons["track-gpx-parity-gpx-selected.csv"].firstMatch
        XCTAssertTrue(gpx.waitForExistence(timeout: 12), app.debugDescription)
        if !gpx.isHittable { app.swipeUp() }
        XCTAssertTrue(gpx.isHittable, app.debugDescription)
        gpx.tap()
        let shareAction = app.cells.matching(NSPredicate(
            format: "label IN %@", ["Save to Files", "ファイルに保存", "Copy", "コピー"]
        )).firstMatch
        XCTAssertTrue(shareAction.waitForExistence(timeout: 16), app.debugDescription)
        // Do not choose an external destination.
        app.terminate()
        print("PASS iPhone: selected track GPX reached the system share sheet")
    }

    func testTrackListDeletionCancelConfirmAndRelaunch() {
        let app = makeParityApp()
        // The timer dashboard exposes the real, explicitly labelled menu.
        app.launchArguments = ["-displayMode", "3"]
        app.launch()
        let menu = app.buttons["メニュー"].firstMatch
        let listTile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "航跡一覧")).firstMatch
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "航跡一覧（")).firstMatch
        let target = app.buttons["track-delete-parity-synthetic-track.csv"].firstMatch
        let confirm = app.alerts["航跡を削除"].firstMatch
        func openTrackList() {
            XCTAssertTrue(menu.waitForExistence(timeout: 12), app.debugDescription)
            menu.tap()
            XCTAssertTrue(listTile.waitForExistence(timeout: 12), app.debugDescription)
            listTile.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 12), app.debugDescription)
        }
        openTrackList()
        let countBefore = title.label
        if !target.isHittable { app.swipeUp() }
        XCTAssertTrue(target.isHittable, app.debugDescription)
        target.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(confirm.staticTexts["parity-synthetic-track"].exists, confirm.debugDescription)
        confirm.buttons["キャンセル"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 12))
        XCTAssertEqual(title.label, countBefore)
        XCTAssertTrue(target.isHittable)
        target.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(confirm.staticTexts["parity-synthetic-track"].exists)
        confirm.buttons["削除"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 12))
        XCTAssertTrue(target.waitForNonExistence(timeout: 12))
        let countAfter = title.label
        XCTAssertNotEqual(countAfter, countBefore)
        app.terminate()
        app.launch()
        openTrackList()
        XCTAssertEqual(title.label, countAfter)
        XCTAssertFalse(target.exists)
        print("Track deletion: cancel kept the selected disposable track; confirm removed it across app restart")
    }

    func testWindAndMarkShare() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "0", "--preview-wind-mark-log"]
        app.launch()
        let tag = app.textFields["mark-tag"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 12))
        tag.tap()
        tag.typeText("2S")
        XCTAssertEqual(tag.value as? String, "2S", app.debugDescription)
        let saveMark = app.buttons["record-mark"].firstMatch
        let markEnabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true AND hittable == true"), object: saveMark)
        XCTAssertEqual(XCTWaiter.wait(for: [markEnabled], timeout: 25), .completed,
                       "The real mark button never became enabled with the recorded tag and fresh GPS: \(app.debugDescription)")
        saveMark.tap()
        tap(app, "share-marks")
        sleep(2)

        // Relaunch rather than choosing an external destination in the OS share sheet.
        app.terminate()
        app.launchArguments = ["-displayMode", "0", "--preview-wind-tab"]
        app.launch()
        let direction = app.textFields["wind-direction"].firstMatch
        let speed = app.textFields["wind-speed"].firstMatch
        let saveWind = app.buttons["record-wind"].firstMatch
        let initialCount = app.staticTexts["記録済み: 3件"].firstMatch
        func enterWindAndRecord(_ degrees: String, speedValue: String? = "8.5") -> Bool {
            guard direction.waitForExistence(timeout: 18) else {
                XCTFail("The wind direction field is missing: \(app.debugDescription)")
                return false
            }
            direction.tap()
            direction.typeText(degrees)
            XCTAssertEqual(direction.value as? String, degrees)
            speed.tap()
            if let speedValue {
                speed.typeText(speedValue)
                XCTAssertEqual(speed.value as? String, speedValue)
            } else {
                let displayed = (speed.value as? String) ?? ""
                XCTAssertTrue(displayed.isEmpty || displayed == speed.placeholderValue, "Wind speed must be blank")
            }
            // First return to the recording control from the keyboard, using
            // the same route for both inputs.
            app.swipeUp()
            guard saveWind.waitForExistence(timeout: 20), saveWind.isEnabled, saveWind.isHittable else {
                XCTFail("The wind recording button is not ready: \(app.debugDescription)")
                return false
            }
            saveWind.tap()
            return true
        }
        let invalid = app.staticTexts["風向は0〜360°、風速は0以上の数値を入力してください"].firstMatch
        // All three existing fixture rows must survive each rejected input.
        guard enterWindAndRecord("360", speedValue: nil) else { return }
        XCTAssertTrue(invalid.waitForExistence(timeout: 12), "A blank speed was not rejected")
        XCTAssertTrue(initialCount.exists, app.debugDescription)
        app.terminate()
        app.launch()
        XCTAssertTrue(initialCount.waitForExistence(timeout: 18), "The blank speed must not persist")
        guard enterWindAndRecord("361") else { return }
        XCTAssertTrue(invalid.waitForExistence(timeout: 12), "An out-of-range direction was not rejected")
        XCTAssertTrue(initialCount.exists, app.debugDescription)
        app.terminate()
        app.launch()
        XCTAssertTrue(initialCount.waitForExistence(timeout: 18), "The rejected value must not persist")
        guard enterWindAndRecord("360") else { return }
        XCTAssertTrue(app.staticTexts["風を保存しました"].firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["記録済み: 4件"].firstMatch.exists, app.debugDescription)
        tap(app, "share-wind")
        sleep(2)
        app.terminate()
        app.launch()
        verifyWindMarkClearAll(app)
    }

    func testWindFixExpiresAndRecoversWithoutReopeningScreen() {
        let app = makeParityApp()
        app.launchArguments = ["-displayMode", "0", "--preview-wind-tab", "--test-wind-fix-gap"]
        app.launch()
        let save = app.buttons["record-wind"].firstMatch
        let position = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "記録位置: ")).firstMatch
        func waitForEnabled(_ enabled: Bool, timeout: TimeInterval) {
            let predicate = NSPredicate(format: "exists == true AND enabled == %@", NSNumber(value: enabled))
            let state = XCTNSPredicateExpectation(predicate: predicate, object: save)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: timeout), .completed, app.debugDescription)
        }
        waitForEnabled(true, timeout: 30)
        XCTAssertTrue(position.exists, app.debugDescription)
        let old = position.label
        XCTAssertTrue(old.contains(","), "Expected a real simulated fix, got \(old)")
        waitForEnabled(false, timeout: 75)
        XCTAssertTrue(position.exists)
        XCTAssertFalse(position.label.contains(","), "A stale coordinate was still displayed: \(position.label)")
        let outage = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        outage.name = "iPhone wind GPS expired without a new callback"
        outage.lifetime = .keepAlways
        add(outage)
        waitForEnabled(true, timeout: 38)
        XCTAssertTrue(position.label.contains(","), app.debugDescription)
        tap(app, "マーク")
        let tag = app.textFields["mark-tag"].firstMatch
        let record = app.buttons["record-mark"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 12))
        XCTAssertTrue(record.exists)
        XCTAssertFalse(record.isEnabled, "A blank mark name must not be recordable")
        print("PASS iPhone wind fix expires in place and recovers; blank mark remains disabled")
    }

    private func verifyWindMarkClearAll(_ app: XCUIApplication) {
        let clear = app.buttons["clear-wind-mark"].firstMatch
        let windBefore = app.staticTexts["記録済み: 4件"].firstMatch
        let windCount = app.staticTexts["記録済み: 3件"].firstMatch
        let markCount = app.staticTexts["記録済み: 1件"].firstMatch
        XCTAssertTrue(windBefore.waitForExistence(timeout: 12))
        let dayMenu = app.buttons["wind-mark-day"].firstMatch
        if !dayMenu.isHittable { app.swipeUp() }
        tap(app, "wind-mark-day")
        tap(app, "2026-01-01")
        let selectedDay = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND value == %@", "2026-01-01"), object: dayMenu
        )
        XCTAssertEqual(XCTWaiter.wait(for: [selectedDay], timeout: 12), .completed,
                       "Wind log date choice did not apply: \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["マーク 1件・風 1件"].firstMatch.waitForExistence(timeout: 12),
                      "Selected day should contain exactly one wind and one mark row: \(app.debugDescription)")
        tap(app, "delete-wind-mark-day")
        let dayAlert = app.alerts["選んだ日の記録を削除しますか？"].firstMatch
        XCTAssertTrue(dayAlert.waitForExistence(timeout: 10))
        dayAlert.buttons["キャンセル"].tap()
        XCTAssertTrue(windBefore.waitForExistence(timeout: 12))
        tap(app, "delete-wind-mark-day")
        XCTAssertTrue(dayAlert.waitForExistence(timeout: 10))
        dayAlert.buttons["削除"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(windCount.waitForExistence(timeout: 12))
        tap(app, "clear-wind-mark")
        let alert = app.alerts["風・マークの記録を全削除しますか？"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(windCount.waitForExistence(timeout: 12))
        tap(app, "マーク")
        XCTAssertTrue(markCount.waitForExistence(timeout: 12))
        tap(app, "clear-wind-mark")
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        let confirmation = XCTAttachment(screenshot: app.screenshot())
        confirmation.name = "iPhone wind and mark clear all confirmation"
        confirmation.lifetime = .keepAlways
        add(confirmation)
        alert.buttons["全削除"].tap()
        let empty = app.staticTexts["記録済み: 0件"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 12))
        XCTAssertFalse(clear.isEnabled)
        app.terminate()
        app.launch()
        XCTAssertTrue(empty.waitForExistence(timeout: 12))
        XCTAssertFalse(clear.isEnabled)
        tap(app, "マーク")
        XCTAssertTrue(empty.waitForExistence(timeout: 12))
        XCTAssertFalse(clear.isEnabled)
    }
}
