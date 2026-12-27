import XCTest
@testable import PrivacyMusic

final class PlaybackTimingTests: XCTestCase {
    func testClockFreezesAndRecoveryIsBounded() {
        var probe = PlaybackTiming()
        probe.reset(now: 0, position: 0)
        for second in 1...180 {
            let time = Double(second)
            XCTAssertEqual(probe.check(now: time, position: time, resolving: false, retried: false), .play)
        }
        XCTAssertEqual(probe.check(now: 184, position: 180, resolving: false, retried: false), .buffer)
        XCTAssertEqual(probe.check(now: 196, position: 180, resolving: false, retried: false), .retry)
        probe.reset(now: 196, position: 180)
        XCTAssertEqual(probe.check(now: 212, position: 180, resolving: false, retried: true), .fail)
        XCTAssertEqual(probe.check(now: 212, position: 181, resolving: false, retried: true), .play)
    }

    func testAddressResolutionHasItsOwnDeadline() {
        var probe = PlaybackTiming()
        probe.reset(now: 5, position: 0)
        XCTAssertEqual(probe.check(now: 66, position: 0, resolving: true, retried: false), .buffer)
        XCTAssertEqual(probe.check(now: 81, position: 0, resolving: true, retried: false), .fail)
    }

    func testSessionWaitRestartsNetworkDeadline() {
        var timing = PlaybackTiming()
        for t in 0...60 { timing.reset(now: Double(t), position: 0) }
        XCTAssertEqual(timing.check(now: 61, position: 0, resolving: false, retried: false), .play)
        XCTAssertEqual(timing.check(now: 76, position: 0, resolving: false, retried: false), .retry)
    }
}
