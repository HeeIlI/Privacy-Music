import AVFoundation
import XCTest
@testable import PrivacyMusic

/// 0.7.3: a slow start that still receives audio is not started over; a call delays the start without an error.
final class StartWaitTests: XCTestCase {
    func testSlowButLiveLoadIsGivenMoreTime() {
        XCTAssertTrue(PlayerController.stillLoading(before: 0.4, now: 1.2))
        XCTAssertFalse(PlayerController.stillLoading(before: 1.2, now: 1.3))
        XCTAssertFalse(PlayerController.stillLoading(before: 0, now: 0))
    }

    func testACallIsNotABrokenSong() {
        let busy = NSError(domain: NSOSStatusErrorDomain, code: AVAudioSession.ErrorCode.insufficientPriority.rawValue)
        let other = NSError(domain: NSOSStatusErrorDomain, code: AVAudioSession.ErrorCode.cannotStartPlaying.rawValue)
        XCTAssertTrue(PlayerController.heldByCall(busy))
        XCTAssertFalse(PlayerController.heldByCall(other))
    }
}
