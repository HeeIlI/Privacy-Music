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
        XCTAssertFalse(StreamRecovery.fresh(1, refused: false))
        XCTAssertTrue(StreamRecovery.fresh(2, refused: false))
        XCTAssertFalse(StreamRecovery.otherClient(2, refused: false))
        XCTAssertTrue(StreamRecovery.otherClient(3, refused: false))
        XCTAssertTrue(StreamRecovery.fresh(1, refused: true))
        XCTAssertTrue(StreamRecovery.otherClient(1, refused: true))
        XCTAssertEqual(StreamRecovery.delay(2), 0.5)
        XCTAssertEqual(StreamRecovery.delay(1), 0)
        XCTAssertEqual(StreamRecovery.delay(4), 5)
    }

    func testCauseOfTheFailure() {
        XCTAssertEqual(StreamRecovery.cause(online: false, status: 403), .offline)
        XCTAssertEqual(StreamRecovery.cause(online: true, status: 403), .refused)
        XCTAssertEqual(StreamRecovery.cause(online: true, status: nil), .other)
    }

    func testStatusIsReadFromTheItemsError() {
        func wrapped(_ code: Int) -> NSError {
            let inner = NSError(domain: "CoreMediaErrorDomain", code: code)
            return NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [NSUnderlyingErrorKey: inner])
        }
        XCTAssertEqual(PlayerController.httpStatus(of: wrapped(-12660)), 403)
        XCTAssertEqual(PlayerController.httpStatus(of: wrapped(-12938)), 404)
        XCTAssertNil(PlayerController.httpStatus(of: NSError(domain: "AVFoundationErrorDomain", code: -11800)))
        XCTAssertNil(PlayerController.httpStatus(of: nil))
    }
}
