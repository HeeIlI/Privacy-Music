import XCTest
@testable import PrivacyMusic

final class InstantFetchTests: XCTestCase {
    func testContiguousStopsAtAGap() {
        XCTAssertEqual(InstantFetch.contiguous([0...9, 20...29, 10...19]), 30)
        XCTAssertEqual(InstantFetch.contiguous([0...9, 11...20]), 10)
    }

    func testHeadHoldsIndexAndTwoSeconds() {
        XCTAssertEqual(InstantFetch.headBytes(indexEnd: 1311, bitrate: 130_000), 1312 + 32_500)
    }

    func testHeadForASlowLinkIsLongerAndCapped() {
        XCTAssertEqual(InstantFetch.headBytes(indexEnd: 1311, bitrate: 130_000, seconds: 6), 1312 + 97_500)
        XCTAssertEqual(InstantFetch.headBytes(indexEnd: 1311, bitrate: 320_000, seconds: 6), 1312 + 112 * 1024)
    }

    func testPaceCarriesWhereThePlayerIs() {
        let pace = InstantFetch.Pace()
        XCTAssertFalse(pace.hurried)
        pace.setPosition(12.5)
        pace.hurry()
        XCTAssertEqual(pace.position, 12.5)
        XCTAssertTrue(pace.hurried)
    }
}
