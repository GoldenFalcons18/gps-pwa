import XCTest
@testable import WatchNavigation

final class SignalSequenceTests: XCTestCase {
    func testScheduleUsesTheActualConfiguredRaceStartOffset() {
        let date = Date(timeIntervalSince1970: 640)
        let start = SignalSequence.scheduledSequenceStart(selectedDate: date, clockOffset: -0.75,
            scheduleAtRaceStart: true, profileID: "standard-start", actualStartOffsetSeconds: 540)
        XCTAssertEqual(start.timeIntervalSince1970, 60)
    }

    func testOrangeFlagAlwaysUsesOrangeMastAndOtherFlagsStayOffIt() {
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "orange", otherFlagOrdinal: 0), 1)
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "orange", otherFlagOrdinal: 4), 1)
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "X", otherFlagOrdinal: 2), 0)
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "第一代表", otherFlagOrdinal: 3), 0)
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "first-sub", otherFlagOrdinal: 0), 0)
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "class-420", otherFlagOrdinal: 4), 3)
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "P", otherFlagOrdinal: 0), 4)
        XCTAssertEqual(SignalSequence.mastPoleIndex(flagID: "AP", otherFlagOrdinal: 3), 4)
    }

    func testOrangeAnchorRequiresOrangeFlagToStillBeRaised() {
        let timeline = SignalSequence.events(durationMinutes: 20, profileID: "standard-start")
        let orangeLower = timeline.first { $0.flags.contains(where: { $0.id == "orange" }) && !$0.raised }!
        XCTAssertEqual(SignalSequence.raisedFlagTime(events: timeline, flagID: "orange", elapsed: Double(orangeLower.secondsAfterStart - 1), baseTime: 1_000), 1_000)
        XCTAssertNil(SignalSequence.raisedFlagTime(events: timeline, flagID: "orange", elapsed: Double(orangeLower.secondsAfterStart), baseTime: 1_000))
    }

    func testPostponementDisplayKeepsAnAlreadyRaisedOrangeFlag() {
        let flags = SignalSequence.flagsWhilePostponementRaised([
            SignalSequence.flag("orange"),
            SignalSequence.flag("class-4")
        ])
        XCTAssertEqual(flags.map(\.id), ["orange", "AP"])
    }

    func testRecallAndAbandonControlsWaitForSequenceStart() {
        XCTAssertFalse(SignalSequence.canOperateRaceSignals(hasStarted: false, firstActionPending: false, restartPending: false))
        XCTAssertFalse(SignalSequence.canOperateRaceSignals(hasStarted: true, firstActionPending: true, restartPending: false))
        XCTAssertFalse(SignalSequence.canOperateRaceSignals(hasStarted: true, firstActionPending: false, restartPending: true))
        XCTAssertTrue(SignalSequence.canOperateRaceSignals(hasStarted: true, firstActionPending: false, restartPending: false))
    }
    func testStartRuleSelectsItsMatchingPreparationSignal() {
        XCTAssertEqual(SignalSequence.preparationFlagID(forStartRule: "P"), "P")
        XCTAssertEqual(SignalSequence.preparationFlagID(forStartRule: "I"), "I")
        XCTAssertEqual(SignalSequence.preparationFlagID(forStartRule: "U"), "U")
        XCTAssertEqual(SignalSequence.preparationFlagID(forStartRule: "Z"), "Z")
        XCTAssertEqual(SignalSequence.preparationFlagID(forStartRule: "Black"), "black")
        XCTAssertEqual(SignalSequence.preparationFlagID(forStartRule: "Default"), "P")
    }

    func testManualOrangeRaiseCanRebaseTimelineAtClassWarning() throws {
        let actions = #"[{"flagID":"class-4","minute":5,"second":0,"raised":true,"enabled":true,"horn":"short"}]"#
        let configured = try XCTUnwrap(SignalSequence.configuredStartEvents(
            json: actions,
            profileID: "standard-start",
            prepFlagID: "P",
            orangeEnabled: true,
            orangeDisplayedMinutes: 5,
            orangeRemovedMinutes: 4,
            raceDelayEnabled: false,
            raceDelayMinutes: 0
        ))
        let anchored = try XCTUnwrap(SignalSequence.eventsStartingAtFirstClassWarning(configured))
        XCTAssertEqual(anchored.map(\.secondsAfterStart), [0, 60, 240, 300, 540])
        XCTAssertTrue(anchored.first?.title.contains("予告信号") == true)
        XCTAssertEqual(SignalSequence.startAfterOrangeRaise(now: 65, orangeRaisedAt: 0, intervalMinutes: 1, minimumLeadSeconds: 15), 120)
        XCTAssertEqual(SignalSequence.startAfterOrangeRaise(now: 50, orangeRaisedAt: 0, intervalMinutes: 1, minimumLeadSeconds: 15), 60)
        XCTAssertEqual(SignalSequence.startAfterOrangeRaise(now: 65, orangeRaisedAt: 50, intervalMinutes: 1, minimumLeadSeconds: 15), 120)
        XCTAssertEqual(SignalSequence.startAfterOrangeRaise(now: 300, orangeRaisedAt: 0, intervalMinutes: 5, minimumLeadSeconds: 15), 300)
        XCTAssertEqual(SignalSequence.startAfterOrangeRaise(now: 301, orangeRaisedAt: 0, intervalMinutes: 5, minimumLeadSeconds: 15), 360)
    }

    func testStartReferenceOffsetTracksOrangePhaseSettings() {
        let defaults = UserDefaults.standard
        let oldEnabled = defaults.object(forKey: "signalOrangeEnabled")
        let oldDisplayed = defaults.object(forKey: "signalOrangeDisplayedMinutes")
        defer {
            if let oldEnabled { defaults.set(oldEnabled, forKey: "signalOrangeEnabled") }
            else { defaults.removeObject(forKey: "signalOrangeEnabled") }
            if let oldDisplayed { defaults.set(oldDisplayed, forKey: "signalOrangeDisplayedMinutes") }
            else { defaults.removeObject(forKey: "signalOrangeDisplayedMinutes") }
        }
        defaults.set(true, forKey: "signalOrangeEnabled")
        defaults.set(5, forKey: "signalOrangeDisplayedMinutes")
        XCTAssertEqual(SignalSequence.startReferenceOffset(profileID: "standard-start"), 600)
        defaults.set(4, forKey: "signalOrangeDisplayedMinutes")
        XCTAssertEqual(SignalSequence.startReferenceOffset(profileID: "standard-start"), 540)
        defaults.set(false, forKey: "signalOrangeEnabled")
        XCTAssertEqual(SignalSequence.startReferenceOffset(profileID: "standard-start"), 300)
        XCTAssertEqual(SignalSequence.startReferenceOffset(profileID: "video-20"), 0)
    }

    func testVideoSchedulesMatchReferenceTimesFlagStatesAndHornSignals() {
        UserDefaults.standard.set(5, forKey: "signalOrangeDisplayedMinutes")
        UserDefaults.standard.set(10, forKey: "signalOrangeRemovedAfterMinutes")
        let videoA = SignalSequence.events(profileID: "video-20")
        XCTAssertEqual(videoA.map(\.secondsAfterStart), [0, 300, 360, 540, 600, 1200])
        XCTAssertEqual(videoA.map { $0.flags.map(\.id) }, [["orange"], ["green"], ["blue-square"], ["blue-square"], ["green"], ["orange"]])
        XCTAssertEqual(videoA.map(\.raised), [true, true, true, false, false, false])
        XCTAssertEqual(videoA.map(\.hornPulses), [[0], [0], [0], [1], [0], []])

        UserDefaults.standard.set(4, forKey: "signalOrangeDisplayedMinutes")
        UserDefaults.standard.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        let videoB = SignalSequence.events(profileID: "video-13")
        XCTAssertEqual(videoB.map(\.secondsAfterStart), [0, 240, 300, 480, 540, 780])
        XCTAssertEqual(videoB.map { $0.flags.map(\.id) }, [["orange"], ["class-4", "diagonal"], ["checker"], ["checker"], ["class-4", "diagonal"], ["orange"]])
        XCTAssertEqual(videoB.map(\.raised), [true, true, true, false, false, false])
        XCTAssertEqual(videoB.map(\.hornPulses), [[0], [0], [0], [1], [0], []])

        UserDefaults.standard.set(5, forKey: "signalOrangeDisplayedMinutes")
        UserDefaults.standard.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        XCTAssertEqual(SignalSequence.events(profileID: "standard-start").map(\.secondsAfterStart), [0, 300, 360, 540, 600, 840])
    }

    func testOrangeDisableSettingAppliesToAllVideoProfilesAndRestartStartsOrangeDown() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "signalOrangeEnabled")
        defaults.set(false, forKey: "signalOrangeEnabled")
        defer {
            if let previous { defaults.set(previous, forKey: "signalOrangeEnabled") }
            else { defaults.removeObject(forKey: "signalOrangeEnabled") }
        }

        for profile in ["standard-start", "video-13", "video-20"] {
            let events = SignalSequence.events(profileID: profile)
            XCTAssertFalse(events.contains { $0.flags.contains { $0.id == "orange" } })
            XCTAssertEqual(events.first?.secondsAfterStart, 0, "With orange disabled, the first race signal is action zero")
        }

        defaults.set(5, forKey: "signalOrangeDisplayedMinutes")
        defaults.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        let orangeOffStandard = SignalSequence.events(profileID: "standard-start")
        XCTAssertEqual(orangeOffStandard.map(\.secondsAfterStart), [0, 60, 240, 300])
        XCTAssertEqual(orangeOffStandard.map(\.flag), ["クラス旗 4", "P旗", "P旗", "クラス旗 4"])

        defaults.set(true, forKey: "signalOrangeEnabled")
        defaults.set(7, forKey: "signalOrangeDisplayedMinutes")
        defaults.set(3, forKey: "signalOrangeRemovedAfterMinutes")
        XCTAssertEqual(
            SignalSequence.events(profileID: "standard-start").map(\.secondsAfterStart),
            [0, 420, 480, 660, 720, 900],
            "Changing orange display time shifts the race signals; removal remains relative to the last shifted signal"
        )
        defaults.set(5, forKey: "signalOrangeDisplayedMinutes")
        defaults.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        let restart = SignalSequence.recallRestartEvents(orangeRemovedMinutes: 4)
        XCTAssertEqual(SignalSequence.raisedFlags(events: restart, elapsed: 0).map(\.id), ["class-4", "orange"])
        XCTAssertEqual(SignalSequence.flag("AP").artworkName, "Answering Pennant")
        XCTAssertEqual(SignalSequence.flag("first-sub").artworkName, "First Substitute")
    }

    func testSelectedStartRuleChangesThePreparationFlag() {
        let expected = ["P": "P", "I": "I", "U": "U", "Z": "Z", "black": "black"]
        for (rule, flagID) in expected {
            let events = SignalSequence.events(profileID: "standard-start", classFlagID: "class-4", prepFlagID: rule)
            XCTAssertEqual(events[2].flags.first?.id, flagID)
            XCTAssertEqual(events[3].flags.first?.id, flagID)
            XCTAssertEqual(events[2].colorHex, events[3].colorHex)
        }
    }

    func testTimerRefreshAlignsToCorrectedWholeSecond() {
        let now = Date(timeIntervalSince1970: 123.456)
        let next = SignalSequence.nextAlignedTickDate(after: now, clockOffset: 0.25)
        XCTAssertEqual(next.timeIntervalSince1970, 123.75, accuracy: 0.001)

        let atBoundary = Date(timeIntervalSince1970: 123.75)
        let following = SignalSequence.nextAlignedTickDate(after: atBoundary, clockOffset: 0.25)
        XCTAssertEqual(following.timeIntervalSince1970, 124.75, accuracy: 0.001)
    }

    func testSequenceZeroAlignsToRealMinuteAfterMinimumLeadTime() {
        XCTAssertEqual(SignalSequence.nextMinuteBoundary(at: 10, minimumLeadSeconds: 15), 60)
        XCTAssertEqual(SignalSequence.nextMinuteBoundary(at: 60, minimumLeadSeconds: 0), 60)
        XCTAssertEqual(SignalSequence.nextMinuteBoundary(at: 50, minimumLeadSeconds: 15), 120)
        XCTAssertEqual(SignalSequence.countdownSeconds(50.1), 51)
        XCTAssertEqual(SignalSequence.countdownSeconds(51.0), 51)
        XCTAssertEqual(SignalSequence.countdownSeconds(0.0), 0)
    }

    func testStandardStartScheduleUsesRaceStartOffsetsAndRequestedHornSignals() {
        UserDefaults.standard.set(5, forKey: "signalOrangeDisplayedMinutes")
        UserDefaults.standard.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        let events = SignalSequence.events(profileID: "standard-start", classFlagID: "class-4", prepFlagID: "P")

        XCTAssertEqual(events.map(\.secondsAfterStart), [0, 300, 360, 540, 600, 840])
        XCTAssertEqual(events.map(\.raised), [true, true, true, false, false, false])
        XCTAssertEqual(events.map(\.hornPulses), [[0], [0], [0], [1], [0], []])
        XCTAssertEqual(events.map(\.title), [
            "橙旗を掲揚（予告信号の5分前）",
            "クラス旗 4を掲揚（予告信号・スタート5分前）",
            "P旗を掲揚（準備信号・スタート4分前）",
            "P旗を降下（スタート1分前）",
            "クラス旗 4を降下（スタート）",
            "橙旗を降下（最後の信号から設定時間後）"
        ])
    }

    func testStandardSequenceIsTheDefaultAndHighlightsOrangeFlagFirst() {
        UserDefaults.standard.set(5, forKey: "signalOrangeDisplayedMinutes")
        UserDefaults.standard.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        XCTAssertEqual(SignalSequence.events().map(\.secondsAfterStart), [0, 300, 360, 540, 600, 840])
        XCTAssertEqual(SignalSequence.initialEventIndex(), 0)
    }

    func testRecallRestartAndOrangeFlagRemovalTimes() {
        let restart = SignalSequence.recallRestartEvents(classFlagID: "class-4", prepFlagID: "P")
        XCTAssertEqual(restart.map(\.secondsAfterStart), [0, 0, 60, 240, 300, 540])
        XCTAssertEqual(restart.map(\.hornPulses), [[], [0], [0], [1], [0], []])
        XCTAssertEqual(SignalSequence.raisedFlags(events: restart, elapsed: 539).map(\.id), ["orange"])
        XCTAssertEqual(SignalSequence.raisedFlags(events: restart, elapsed: 540), [])
        XCTAssertEqual(SignalSequence.flags(elapsed: 839, profileID: "standard-start").map(\.id), ["orange"])
        XCTAssertEqual(SignalSequence.flags(elapsed: 840, profileID: "standard-start"), [])
    }

    func testAPRestartKeepsRaisedOrangeUntilItsActualLowerEvent() {
        let restart = SignalSequence.recallRestartEvents(orangeEnabled: true, orangeRemovedMinutes: 4)
        let orangeState = try! XCTUnwrap(restart.first { $0.flags.contains(where: { $0.id == "orange" }) && $0.raised })
        let orangeLower = try! XCTUnwrap(restart.first { $0.flags.contains(where: { $0.id == "orange" }) && !$0.raised })
        let classWarning = try! XCTUnwrap(restart.first { $0.title.contains("再予告信号") })

        XCTAssertFalse(SignalSequence.shouldReleaseManualOrangeOverride(for: orangeState))
        XCTAssertTrue(SignalSequence.shouldReleaseManualOrangeOverride(for: orangeLower))
        XCTAssertEqual(classWarning.secondsAfterStart, 0)
        XCTAssertEqual(orangeLower.secondsAfterStart, 540)
        XCTAssertEqual(restart.first(where: { $0.title.contains("準備信号") })?.secondsAfterStart, 60)
    }

    func testAPRestartWaitsForOrangeFlagIntervalAndNeverStartsBeforeOneMinute() {
        XCTAssertEqual(SignalSequence.postponementRestartWarningTime(loweredAt: 1_000, orangeRaisedAt: 900, orangeDisplayedMinutes: 5, orangeEnabled: true), 1_200)
        XCTAssertEqual(SignalSequence.postponementRestartWarningTime(loweredAt: 1_000, orangeRaisedAt: 700, orangeDisplayedMinutes: 5, orangeEnabled: true), 1_080)
        XCTAssertEqual(SignalSequence.postponementRestartWarningTime(loweredAt: 1_000, orangeRaisedAt: nil, orangeDisplayedMinutes: 5, orangeEnabled: true), 1_320)
        XCTAssertEqual(SignalSequence.postponementRestartWarningTime(loweredAt: 1_000, orangeRaisedAt: nil, orangeDisplayedMinutes: 5, orangeEnabled: false), 1_080)
        XCTAssertEqual(SignalSequence.postponementLowerTime(warningAt: 1_320), 1_260)
        XCTAssertEqual(SignalSequence.postponementLowerTime(warningAt: 1_080), 1_020)
        let apLower = SignalSequence.postponementLowerTime(warningAt: SignalSequence.postponementRestartWarningTime(loweredAt: 1_034, orangeRaisedAt: 934, orangeDisplayedMinutes: 5, orangeEnabled: true))
        XCTAssertEqual(apLower.truncatingRemainder(dividingBy: 60), 0, "AP降下は実時刻の分0秒")
    }

    func testManualOrangeRaiseIsRecordedWithItsActualSequenceOffset() {
        let events = SignalSequence.eventsStartingAtFirstClassWarning(SignalSequence.events(durationMinutes: 14, profileID: "standard-start"))!
        let timeline = SignalSequence.recordingManualOrangeRaise(in: events, raisedAt: 754, sequenceStartAt: 960)
        let record = try! XCTUnwrap(timeline.first { $0.id == SignalSequence.manualOrangeRaiseRecordEventID })
        XCTAssertEqual(record.secondsAfterStart, -206)
        XCTAssertEqual(960 + Double(record.secondsAfterStart), 754)
        XCTAssertTrue(record.raised)
        XCTAssertEqual(record.flags.first?.id, "orange")
    }

    func testRecallAndPostponementUseRequestedShortHornCounts() {
        XCTAssertEqual(SignalSequence.individualRecallRaise.flags.map(\.id), ["X"])
        XCTAssertEqual(SignalSequence.individualRecallRaise.hornPulses, [0])
        XCTAssertEqual(SignalSequence.generalRecallRaise.flags.map(\.id), ["first-sub"])
        XCTAssertEqual(SignalSequence.generalRecallRaise.hornPulses, [0, 0])
        XCTAssertEqual(SignalSequence.generalRecallLower.hornPulses, [0])
        XCTAssertEqual(SignalSequence.postponementRaise.flags.map(\.id), ["AP"])
        XCTAssertEqual(SignalSequence.postponementRaise.hornPulses, [0, 0])
        XCTAssertEqual(SignalSequence.postponementLower.hornPulses, [0])
    }

    func testAbandonAllUsesThreeShortSoundsAndLowerUsesOne() {
        XCTAssertEqual(SignalSequence.abandonRaise.hornPulses, [0, 0, 0])
        XCTAssertEqual(SignalSequence.abandonLower.hornPulses, [0])
        XCTAssertEqual(SignalSequence.nextMinuteBoundary(at: 125, minimumLeadSeconds: 0), 180)
    }

    func testFlagsChangeAtTheScheduledBoundaries() {
        func ids(at elapsed: Double) -> [String] {
            SignalSequence.flags(elapsed: elapsed, profileID: "standard-start", classFlagID: "class-4", prepFlagID: "P")
                .map(\.id)
                .sorted()
        }

        XCTAssertEqual(ids(at: 299), ["orange"])
        XCTAssertEqual(ids(at: 300), ["class-4", "orange"])
        XCTAssertEqual(ids(at: 360), ["P", "class-4", "orange"])
        XCTAssertEqual(ids(at: 540), ["class-4", "orange"])
        XCTAssertEqual(ids(at: 600), ["orange"])
    }


    func testScheduledStartsDiscardHiddenSecondsAndUseSelectedProfilesLeadTime() {
        let selected = Date(timeIntervalSince1970: 10 * 60 + 37)

        XCTAssertEqual(
            SignalSequence.scheduledSequenceStart(selectedDate: selected, clockOffset: -2, scheduleAtRaceStart: false, profileID: "standard-start").timeIntervalSince1970,
            600,
            accuracy: 0.001,
            "Sequence-start reservations must use the selected minute, with zero hidden seconds"
        )
        XCTAssertEqual(
            SignalSequence.scheduledSequenceStart(selectedDate: selected, clockOffset: -2, scheduleAtRaceStart: true, profileID: "standard-start", orangeEnabled: true, orangeDisplayedMinutes: 5).timeIntervalSince1970,
            0,
            accuracy: 0.001,
            "Rule 26 race-start reservation must begin ten minutes before the start when orange is enabled"
        )
        XCTAssertEqual(SignalSequence.scheduledStartLeadSeconds(profileID: "standard-start", orangeEnabled: false), 300)
        XCTAssertEqual(SignalSequence.scheduledStartLeadSeconds(profileID: "video-20", orangeEnabled: true, orangeDisplayedMinutes: 5), 600)
        XCTAssertEqual(SignalSequence.scheduledStartLeadSeconds(profileID: "video-13", orangeEnabled: true, orangeDisplayedMinutes: 4), 540)
        XCTAssertEqual(SignalSequence.scheduledStartLeadSeconds(profileID: "custom-five", orangeEnabled: true), 300)
    }


    func testSavedFleetStartsGenerateTheRule26TimelineUsedByTimer() {
        let json = #"[{"flagID":"class-4","minute":5,"second":0,"raised":true,"enabled":true,"horn":"short"}]"#
        let events = SignalSequence.configuredStartEvents(
            json: json,
            profileID: "standard-start",
            prepFlagID: "P",
            orangeEnabled: true,
            orangeDisplayedMinutes: 5,
            orangeRemovedMinutes: 4,
            raceDelayEnabled: false,
            raceDelayMinutes: 0
        )!

        XCTAssertEqual(events.map(\.secondsAfterStart), [0, 300, 360, 540, 600, 840])
        XCTAssertEqual(events.map(\.hornPulses), [[0], [0], [0], [1], [0], []])
        XCTAssertEqual(SignalSequence.raisedFlags(events: events, elapsed: 360).map(\.id).sorted(), ["P", "class-4", "orange"])
    }

    func testFleetStartTimeMovesSignalsAndOrangeCanBeAbsent() {
        let json = #"[{"flagID":"class-420","minute":4,"second":0,"raised":true,"enabled":true,"horn":"long"}]"#
        let events = SignalSequence.configuredStartEvents(
            json: json,
            profileID: "standard-start",
            prepFlagID: "I",
            orangeEnabled: false,
            orangeDisplayedMinutes: 5,
            orangeRemovedMinutes: 4,
            raceDelayEnabled: false,
            raceDelayMinutes: 0
        )!

        XCTAssertEqual(events.map(\.secondsAfterStart), [60, 120, 300, 360])
        XCTAssertEqual(events.first?.hornPulses, [1])
        XCTAssertFalse(events.contains { $0.flags.contains(where: { $0.id == "orange" }) })
    }

    func testFleetRaceIntervalAppliesWithoutEnableSwitchAndKeepsAutomaticClassLowering() {
        let json = #"""
        [
          {"flagID":"class-4","minute":5,"second":0,"raised":true,"enabled":true,"horn":"short"},
          {"flagID":"class-420","minute":4,"second":0,"raised":true,"enabled":true,"horn":"short"},
          {"flagID":"class-420","minute":1,"second":0,"raised":false,"enabled":true,"horn":"short"}
        ]
        """#
        let events = SignalSequence.configuredStartEvents(
            json: json,
            profileID: "standard-start",
            prepFlagID: "I",
            orangeEnabled: true,
            orangeDisplayedMinutes: 5,
            orangeRemovedMinutes: 4,
            raceDelayEnabled: false,
            raceDelayMinutes: 2
        )!

        func hasEvent(at second: Int, raised: Bool, flagID: String, titleFragment: String? = nil) -> Bool {
            events.contains { event in
                guard event.secondsAfterStart == second,
                      event.raised == raised,
                      event.flags.contains(where: { $0.id == flagID }) else { return false }
                return titleFragment.map { event.title.contains($0) } ?? true
            }
        }
        XCTAssertTrue(hasEvent(at: 300, raised: true, flagID: "class-4"))
        XCTAssertTrue(hasEvent(at: 420, raised: true, flagID: "class-420"))
        XCTAssertTrue(hasEvent(at: 600, raised: false, flagID: "class-4", titleFragment: "スタート"))
        XCTAssertTrue(hasEvent(at: 720, raised: false, flagID: "class-420", titleFragment: "スタート"))
        XCTAssertTrue(hasEvent(at: 960, raised: false, flagID: "orange"))
    }

    func testDefaultScheduleDateIsRoundedToAFullMinute() {
        let date = SignalSequence.defaultScheduledDate(now: Date(timeIntervalSince1970: 17), minimumLeadSeconds: 120)
        XCTAssertEqual(date.timeIntervalSince1970, 180, accuracy: 0.001)
    }

    func testRestartWarningIsExactlyOneMinuteAfterSignalLowering() {
        XCTAssertEqual(SignalSequence.restartWarningTime(loweredAt: 125), 240)
    }

    func testRaceCountdownUsesClassLoweringAsTheRealZero() {
        let events = SignalSequence.events(profileID: "standard-start", classFlagID: "class-4", prepFlagID: "P")

        XCTAssertEqual(SignalSequence.raceStartEventIndex(in: events), 4)
        XCTAssertEqual(SignalSequence.secondsUntilRaceStart(in: events, sequenceElapsed: 0), 600)
        XCTAssertEqual(SignalSequence.secondsUntilRaceStart(in: events, sequenceElapsed: 77), 523)
        XCTAssertEqual(SignalSequence.secondsUntilRaceStart(in: events, sequenceElapsed: 601), -1)
    }

    func testVideoSequencesUseTheirOwnClassLoweringAsRaceStart() {
        let defaults = UserDefaults.standard
        let oldDisplayed = defaults.object(forKey: "signalOrangeDisplayedMinutes")
        let oldRemoved = defaults.object(forKey: "signalOrangeRemovedAfterMinutes")
        defer {
            if let oldDisplayed { defaults.set(oldDisplayed, forKey: "signalOrangeDisplayedMinutes") }
            else { defaults.removeObject(forKey: "signalOrangeDisplayedMinutes") }
            if let oldRemoved { defaults.set(oldRemoved, forKey: "signalOrangeRemovedAfterMinutes") }
            else { defaults.removeObject(forKey: "signalOrangeRemovedAfterMinutes") }
        }
        defaults.set(5, forKey: "signalOrangeDisplayedMinutes")
        defaults.set(10, forKey: "signalOrangeRemovedAfterMinutes")
        let videoA = SignalSequence.events(profileID: "video-20")
        defaults.set(4, forKey: "signalOrangeDisplayedMinutes")
        defaults.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        let videoB = SignalSequence.events(profileID: "video-13")

        XCTAssertEqual(videoA[SignalSequence.raceStartEventIndex(in: videoA)!].secondsAfterStart, 600)
        XCTAssertEqual(videoB[SignalSequence.raceStartEventIndex(in: videoB)!].secondsAfterStart, 540)
    }

    func testFrozenSignalPlanRoundTripsWithoutFollowingLaterOrangeSettings() throws {
        let defaults = UserDefaults.standard
        let oldDisplayed = defaults.object(forKey: "signalOrangeDisplayedMinutes")
        let oldRemoved = defaults.object(forKey: "signalOrangeRemovedAfterMinutes")
        defer {
            if let oldDisplayed { defaults.set(oldDisplayed, forKey: "signalOrangeDisplayedMinutes") }
            else { defaults.removeObject(forKey: "signalOrangeDisplayedMinutes") }
            if let oldRemoved { defaults.set(oldRemoved, forKey: "signalOrangeRemovedAfterMinutes") }
            else { defaults.removeObject(forKey: "signalOrangeRemovedAfterMinutes") }
        }
        defaults.set(5, forKey: "signalOrangeDisplayedMinutes")
        defaults.set(4, forKey: "signalOrangeRemovedAfterMinutes")
        let frozen = SignalSequence.events(profileID: "standard-start")
        let snapshot = try JSONEncoder().encode(frozen)
        defaults.set(8, forKey: "signalOrangeDisplayedMinutes")
        defaults.set(9, forKey: "signalOrangeRemovedAfterMinutes")
        let changed = SignalSequence.events(profileID: "standard-start")
        let restored = try JSONDecoder().decode([SignalSequence.Event].self, from: snapshot)

        XCTAssertEqual(restored, frozen)
        XCTAssertNotEqual(changed.map(\.secondsAfterStart), restored.map(\.secondsAfterStart))
        XCTAssertEqual(restored[SignalSequence.raceStartEventIndex(in: restored)!].secondsAfterStart, 600)
    }
}

