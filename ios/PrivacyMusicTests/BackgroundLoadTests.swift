import XCTest
@testable import PrivacyMusic

final class BackgroundLoadTests: XCTestCase {
    /// The gapless join and the crossfade need the next song whole before the current one ends, and a connection
    /// lost in the last two minutes must not matter.
    func testNextSongIsReadWellBeforeTheEnd() {
        let lead = PlayerController.bufferLead(mix: false)
        XCTAssertGreaterThanOrEqual(lead, 120)
        XCTAssertFalse(PlayerController.bufferDue(position: 10, length: 200, lead: lead))
        XCTAssertTrue(PlayerController.bufferDue(position: 80, length: 200, lead: lead))
        XCTAssertTrue(PlayerController.bufferDue(position: 0, length: 90, lead: lead))
        XCTAssertTrue(PlayerController.bufferDue(position: 0, length: 0, lead: lead))
    }

    func testMixHasTheNextSongBeforeItsAnalysis() {
        XCTAssertGreaterThan(PlayerController.bufferLead(mix: true), 150)
    }

    func testWindowedSecondClientIsNotRacedAtOnce() {
        XCTAssertEqual(StreamResolver.hedgeDelay(secondWindowed: false), 350_000_000)
        XCTAssertGreaterThanOrEqual(StreamResolver.hedgeDelay(secondWindowed: true), 2_000_000_000)
    }
}
