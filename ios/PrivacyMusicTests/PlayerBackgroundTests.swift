import AVFoundation
import XCTest
@testable import PrivacyMusic

final class PlayerBackgroundTests: XCTestCase {
    func testASuspensionNoticeDoesNotPause() {
        XCTAssertFalse(PlayerController.shouldPause(forInterruption: [AVAudioSessionInterruptionReasonKey: UInt(1)]))
        XCTAssertTrue(PlayerController.shouldPause(forInterruption: [AVAudioSessionInterruptionReasonKey: UInt(0)]))
        XCTAssertTrue(PlayerController.shouldPause(forInterruption: [:]))
        XCTAssertTrue(PlayerController.shouldPause(forInterruption: nil))
    }
}
