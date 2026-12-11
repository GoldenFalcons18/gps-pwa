import XCTest
@testable import CoordinateInput

final class SpeedDisplayParityTests: XCTestCase {
    func testReferenceUnitsAndOneDecimalBoundary() {
        let fixtures: [(Double, String)] = [(0, "0.0"), (1.9, "1.9"), (12.3, "12.3"),
                                             (99.94, "99.9"), (99.96, "100.0"), (100, "100.0")]
        for (value, expected) in fixtures {
            XCTAssertEqual(InstrumentSettings.speedText(value / 1.943844, factor: 1.943844), expected)
            XCTAssertEqual(InstrumentSettings.speedText(value / 3.6, factor: 3.6), expected)
        }
        XCTAssertEqual(InstrumentSettings.speedText(10, factor: 1.943844), "19.4")
        XCTAssertEqual(InstrumentSettings.speedText(10, factor: 3.6), "36.0")
    }

    func testMissingAndZeroAreDistinct() {
        let missing: [Double?] = [nil, -1, .nan, .infinity]
        for value in missing {
            XCTAssertEqual(InstrumentSettings.speedText(value, factor: 1.943844), "—")
        }
        let threshold = 0.5 / 1.943844
        XCTAssertEqual(InstrumentSettings.speedText(0.2, factor: 1.943844, zeroThreshold: threshold), "0.0")
        XCTAssertEqual(InstrumentSettings.speedText(threshold, factor: 1.943844, zeroThreshold: threshold), "0.5")
    }
}
