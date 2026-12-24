import AVFoundation
import XCTest
@testable import PrivacyMusic

final class PlayerBackgroundTests: XCTestCase {
    func testASuspensionNoticeDoesNotPause() {
        XCTAssertFalse(PlayerController.shouldPause(forInterruption: [AVAudioSessionInterruptionReasonKey: UInt(1)]))
        XCTAssertTrue(PlayerController.shouldPause(forInterruption: [AVAudioSessionInterruptionReasonKey: UInt(0)]))
        XCTAssertTrue(PlayerController.shouldPause(forInterruption: [:]))
        XCTAssertTrue(PlayerController.shouldPause(forInterruption: nil))
        XCTAssertTrue(PlayerController.mayResume([AVAudioSessionInterruptionOptionKey: UInt(1)]))
        XCTAssertFalse(PlayerController.mayResume([AVAudioSessionInterruptionOptionKey: UInt(0)]))
        XCTAssertFalse(PlayerController.mayResume(nil))
    }
}

final class SessionGateTests: XCTestCase {
    func testOneActivationServesSongAfterSong() {
        var gate = SessionGate()
        let token = gate.begin()
        XCTAssertNotNil(token)
        XCTAssertNil(gate.begin())
        gate.finish(token ?? -1, succeeded: true)
        XCTAssertTrue(gate.active)
        XCTAssertNil(gate.begin())
        gate.reset()
        XCTAssertNotNil(gate.begin())
    }

    func testAnActivationOvertakenByAPauseOrFailedSaysNothing() {
        var gate = SessionGate()
        let first = gate.begin()
        gate.reset()
        gate.finish(first ?? -1, succeeded: true)
        XCTAssertFalse(gate.active)
        let second = gate.begin()
        gate.finish(second ?? -1, succeeded: false)
        XCTAssertFalse(gate.active)
        XCTAssertFalse(gate.activating)
    }
}
