import XCTest
@testable import PrivacyMusic

final class InstantPolicyTests: XCTestCase {
    @MainActor
    func testTheInstantStartIsTurnedOnOnceAndALaterChoiceStays() {
        let suite = "InstantPolicyTests.move"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: PlayerController.instantKey)
        PlayerController.moveInstantOn(defaults)
        XCTAssertNil(defaults.object(forKey: PlayerController.instantKey))
        defaults.set(false, forKey: PlayerController.instantKey)
        PlayerController.moveInstantOn(defaults)
        XCTAssertEqual(defaults.object(forKey: PlayerController.instantKey) as? Bool, false)
    }

    @MainActor
    func testAClipsRadioIsAskedByItsAudio() {
        XCTAssertEqual(PhoneRelatedStore.radioID("clip") { $0 == "clip" ? "audio" : nil }, "audio")
        XCTAssertEqual(PhoneRelatedStore.radioID("song") { _ in nil }, "song")
    }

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
        // It would land just in time at the measured speed, with nothing to spare.
        XCTAssertFalse(InstantPolicy.takeAll(remaining: 3_000_000, rate: 500_000, left: 7, rtt: 0.12))
    }

    func testNoStopsOnTheModelledLinks() {
        let expected: [(kbps: Double, start: Double)] = [(8_000, 0.30), (1_500, 0.45), (1_000, 0.54), (500, 1.33), (350, 2.53)]
        for row in expected {
            let run = InstantPolicy.simulate(rate: link(row.kbps), total: 4_000_000, audio: audio, rtt: 0.12)
            XCTAssertEqual(run.stalls, 0, "\(row.kbps)")
            XCTAssertEqual(run.start, row.start, accuracy: 0.05, "\(row.kbps)")
            // The slowest link takes one more part before the rest goes in one (the 30 % to spare).
            XCTAssertLessThanOrEqual(run.seams, 6, "\(row.kbps)")
        }
    }

    func testALongerPrefixIsAskedWhileASeamStillFits() {
        XCTAssertNil(PlayerController.longerWanted(left: 6, playable: 8, audio: audio))
        XCTAssertEqual(PlayerController.longerWanted(left: 4, playable: 8, audio: audio), Int(14 * audio))
        XCTAssertEqual(PlayerController.longerWanted(left: 2, playable: 8, audio: audio), 0)
    }

    func testTwoPartsOnTheWayShareTheLink() {
        for kbps in [500.0, 800, 1_000, 1_500, 2_000, 3_000, 5_000] {
            let run = InstantPolicy.simulate(rate: link(kbps), total: 4_000_000, audio: audio, rtt: 0.12, inFlight: 2)
            XCTAssertEqual(run.stalls, 0, "\(kbps)")
        }
        let old = InstantPolicy.simulate(rate: link(1_000), total: 4_000_000, audio: audio, rtt: 0.12, inFlight: 2,
                                         fullRate: true)
        XCTAssertGreaterThanOrEqual(old.stalls, 1)
    }

    func testADropShowsAfterTwoTransfersAndOneQuickOneDoesNot() throws {
        let pace = NetPace()
        func note(_ bytes: Int, times: Int) { for _ in 0..<times { pace.note(bytes: bytes, seconds: 1) } }
        note(2_000_000, times: 6)
        note(300_000, times: 2)
        XCTAssertEqual(try XCTUnwrap(pace.rate), 300_000, accuracy: 1)
        pace.networkMoved()
        XCTAssertNil(pace.rate)
        note(300_000, times: 6)
        note(2_000_000, times: 2)
        XCTAssertEqual(try XCTUnwrap(pace.rate), 300_000, accuracy: 1)
    }

    func testMedianOfTheLastTransfers() {
        XCTAssertNil(NetPace.median([]))
        XCTAssertEqual(NetPace.median([3, 1, 2]), 2)
        XCTAssertEqual(NetPace.median([4, 1, 2, 3]), 2.5)
    }
}
