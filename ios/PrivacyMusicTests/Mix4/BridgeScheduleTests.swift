import XCTest
@testable import PrivacyMusic

final class BridgeScheduleTests: XCTestCase {
    func testTheComingSongArrivesAtItsPlaceAsTheBridgeEnds() throws {
        let start = try XCTUnwrap(BridgeTiming.comingStart(bTo: 24.5, length: 17, handOver: 16.5))
        XCTAssertEqual(start + (17 - 16.5), 24.5, accuracy: 0.001)
    }

    func testNoStartBeforeTheSongsBeginning() {
        XCTAssertNil(BridgeTiming.comingStart(bTo: 3, length: 17, handOver: 1))
        XCTAssertNil(BridgeTiming.comingStart(bTo: 30, length: 10, handOver: 10))
    }

    func testTheSwitchIsInsideTheLastTwentyMilliseconds() {
        let at = BridgeTiming.switchAt(length: 17)
        XCTAssertGreaterThan(at, 17 - 0.02)
        XCTAssertLessThan(at, 17)
    }
}
