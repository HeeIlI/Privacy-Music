import XCTest
@testable import PrivacyMusic

final class StreamRecoveryTests: XCTestCase {
    func testFourAttemptsThenTheCard() {
        var recovery = StreamRecovery()
        for expected in 1...4 { XCTAssertEqual(recovery.next(now: Double(expected), position: 10), expected) }
        XCTAssertNil(recovery.next(now: 5, position: 10))
        XCTAssertTrue(recovery.exhausted)
    }

    func testNoSoundForTooLongEndsTheAttempts() {
        var recovery = StreamRecovery()
        XCTAssertEqual(recovery.next(now: 100, position: 0), 1)
        XCTAssertNil(recovery.next(now: 146, position: 0))
    }

    func testMusicAfterABreakStartsTheCountAnew() {
        var recovery = StreamRecovery()
        _ = recovery.next(now: 0, position: 30)
        recovery.progressed(33)
        XCTAssertEqual(recovery.attempts, 1)
        recovery.progressed(36)
        XCTAssertEqual(recovery.attempts, 0)
    }

    func testOnlyLaterAttemptsAskForANewAddress() {
        XCTAssertFalse(StreamRecovery.fresh(1))
        XCTAssertTrue(StreamRecovery.fresh(2))
        XCTAssertEqual(StreamRecovery.delay(1), 0)
        XCTAssertEqual(StreamRecovery.delay(4), 5)
    }

    func testCauseOfTheFailure() {
        XCTAssertEqual(StreamRecovery.cause(online: false, status: 403), .offline)
        XCTAssertEqual(StreamRecovery.cause(online: true, status: 403), .refused)
        XCTAssertEqual(StreamRecovery.cause(online: true, status: nil), .other)
    }
}
