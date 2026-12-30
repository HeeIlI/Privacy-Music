import AVFoundation
import XCTest
@testable import PrivacyMusic

/// Telling a sounding song to play again sets its clock anew: a stumble at the switch of songs.
final class TransitionKickTests: XCTestCase {
    private func kick(_ by: String, _ rate: Float, _ status: AVPlayer.TimeControlStatus) -> Bool {
        PlayerController.kickNeeded(by: by, rate: rate, status: status)
    }

    func testASongThatCameInSoundingIsLeftAlone() {
        for by in ["mix", "mix4", "gapless"] {
            XCTAssertFalse(kick(by, 1, .waitingToPlayAtSpecifiedRate), by)
            XCTAssertFalse(kick(by, 1, .playing), by)
            XCTAssertTrue(kick(by, 0, .paused), by) // never got going
        }
    }

    func testAStandingPlayerIsStarted() {
        for by in ["tap", "next", "crossfade", ""] {
            XCTAssertTrue(kick(by, 0, .paused), by)
        }
    }

    func testAPlayerWithItsRateSetIsLeftAlone() {
        XCTAssertFalse(kick("tap", 1, .waitingToPlayAtSpecifiedRate))
        XCTAssertFalse(kick("tap", 1, .playing))
    }
}
