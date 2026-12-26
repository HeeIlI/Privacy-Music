import XCTest
@testable import PrivacyMusic

final class SoundGuardTests: XCTestCase {
    private final class Item {}
    private let item = Item()

    private func actions(times: [Double], end: Double = 100, playing: Bool = false, local: Bool = true,
                         watch: inout SoundGuard) -> [SoundGuard.Action] {
        times.enumerated().map { second, time in
            watch.check(now: Double(second), item: ObjectIdentifier(item), song: "a", time: time, end: end,
                        playing: playing, local: local)
        }
    }

    func testAMovingSongIsLeftAlone() {
        var watch = SoundGuard()
        XCTAssertEqual(actions(times: [1, 2, 3, 4, 5, 6], playing: true, watch: &watch),
                       Array(repeating: .wait, count: 6))
    }

    func testStandingAtTheEndGoesOn() {
        var watch = SoundGuard()
        XCTAssertEqual(actions(times: [99.5, 99.5, 99.5, 99.5], watch: &watch).last, .finish)
    }

    func testStandingInTheMiddleIsNudgedThenLoadedAgainOnce() {
        var watch = SoundGuard()
        // The first answer only notes where the song is.
        let first = actions(times: Array(repeating: 50.0, count: 8), watch: &watch)
        XCTAssertEqual(first.filter { $0 == .nudge }.count, 1)
        XCTAssertEqual(first.filter { $0 == .reload }.count, 1)
        XCTAssertEqual(first.firstIndex(of: .nudge), 3)
        // The same song again after the reload: no second one.
        XCTAssertFalse(actions(times: Array(repeating: 50.0, count: 10), watch: &watch).contains(.reload))
    }

    func testAStreamWaitingForTheNetworkIsNotTouched() {
        var watch = SoundGuard()
        XCTAssertEqual(actions(times: Array(repeating: 50.0, count: 10), local: false, watch: &watch),
                       Array(repeating: .wait, count: 10))
    }
}
