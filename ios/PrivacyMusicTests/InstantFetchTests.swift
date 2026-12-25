import XCTest
@testable import PrivacyMusic

final class InstantFetchTests: XCTestCase {
    func testPlanCoversTheRestWithoutGaps() {
        let plan = InstantFetch.plan(total: 3_900_000, after: 34_000)
        XCTAssertEqual(plan.first, 34_000...(34_000 + InstantFetch.firstStep - 1))
        XCTAssertEqual(plan.last?.upperBound, 3_899_999)
        for (a, b) in zip(plan, plan.dropFirst()) { XCTAssertEqual(a.upperBound + 1, b.lowerBound) }
    }

    func testContiguousStopsAtAGap() {
        XCTAssertEqual(InstantFetch.contiguous([0...9, 20...29, 10...19]), 30)
        XCTAssertEqual(InstantFetch.contiguous([0...9, 11...20]), 10)
    }

    func testHeadHoldsIndexAndTwoSeconds() {
        XCTAssertEqual(InstantFetch.headBytes(indexEnd: 1311, bitrate: 130_000), 1312 + 32_500)
    }

    func testLongerIsLeftOutOnlyWhenTheWholeFileIsCloseAndInTime() {
        XCTAssertFalse(InstantFetch.offersLonger(wholeIn: 0.5, headLeft: 1.8))
        XCTAssertTrue(InstantFetch.offersLonger(wholeIn: 1.5, headLeft: 1.8))
        XCTAssertTrue(InstantFetch.offersLonger(wholeIn: 4, headLeft: 20))
        XCTAssertTrue(InstantFetch.offersLonger(wholeIn: 0.1, headLeft: 0.5))
    }

    func testPacedPartsAreSpreadOverTheWindow() {
        XCTAssertEqual(InstantFetch.due(offset: 500, from: 500, total: 2_500, window: 20, since: 100), 100)
        XCTAssertEqual(InstantFetch.due(offset: 1_500, from: 500, total: 2_500, window: 20, since: 100), 110)
        XCTAssertEqual(InstantFetch.due(offset: 100, from: 500, total: 2_500, window: 20, since: 100), 100)
    }

    func testHurryEndsTheWait() async throws {
        let pace = InstantFetch.Pace()
        pace.hurry()
        let started = ProcessInfo.processInfo.systemUptime
        try await pace.wait(until: started + 60)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1)
    }
}
