import XCTest
@testable import PrivacyMusic

final class InstantPolicyTests: XCTestCase {
    private let audio = 16_250.0
    private func link(_ kbps: Double) -> Double { kbps * 1000 / 8 }

    func testHeadGrowsAsTheLinkSlows() {
        XCTAssertEqual(InstantPolicy.headSeconds(rate: nil, audio: audio), 2)
        XCTAssertEqual(InstantPolicy.headSeconds(rate: link(8_000), audio: audio), 2)
        XCTAssertEqual(InstantPolicy.headSeconds(rate: link(400), audio: audio), 4)
        XCTAssertEqual(InstantPolicy.headSeconds(rate: link(200), audio: audio), 6)
    }

    func testStepStaysWithinItsBounds() {
        XCTAssertEqual(InstantPolicy.step(rate: link(100), left: 1, rtt: 0.12), InstantPolicy.minStep)
        XCTAssertEqual(InstantPolicy.step(rate: link(50_000), left: 20, rtt: 0.12), InstantPolicy.maxStep)
    }

    func testTheHeadWaitsOnlyOnASlowLink() {
        XCTAssertFalse(InstantPolicy.mayStart(rate: link(200), headLeft: 2, rtt: 0.12))
        XCTAssertTrue(InstantPolicy.mayStart(rate: link(2_000), headLeft: 2, rtt: 0.12))
    }

    func testTheRestGoesAtOnceOnlyWhenItLandsInTime() {
        XCTAssertTrue(InstantPolicy.takeAll(remaining: 1_000_000, rate: 1_000_000, left: 30, rtt: 0.12))
        XCTAssertFalse(InstantPolicy.takeAll(remaining: 4_000_000, rate: 100_000, left: 6, rtt: 0.12))
    }

    func testNoStopsOnTheModelledLinks() {
        let expected: [(kbps: Double, start: Double)] = [(8_000, 0.30), (1_500, 0.45), (1_000, 0.54), (500, 1.33), (350, 2.53)]
        for row in expected {
            let run = InstantPolicy.simulate(rate: link(row.kbps), total: 4_000_000, audio: audio, rtt: 0.12)
            XCTAssertEqual(run.stalls, 0, "\(row.kbps)")
            XCTAssertEqual(run.start, row.start, accuracy: 0.05, "\(row.kbps)")
            XCTAssertLessThanOrEqual(run.seams, 5, "\(row.kbps)")
        }
    }

    func testMedianOfTheLastTransfers() {
        XCTAssertNil(NetPace.median([]))
        XCTAssertEqual(NetPace.median([3, 1, 2]), 2)
        XCTAssertEqual(NetPace.median([4, 1, 2, 3]), 2.5)
    }
}
