import XCTest
@testable import PrivacyMusic

final class PlaybackTimingTests: XCTestCase {
    func testAudioEndTakesPrecedenceOverEmptyContainerTail() {
        XCTAssertEqual(PlaybackTiming.audioLimit(container: 480, audioEnd: 180), 180)
        XCTAssertNil(PlaybackTiming.audioLimit(container: 480, audioEnd: 480))
        XCTAssertNil(PlaybackTiming.audioLimit(container: 480, audioEnd: .nan))
        XCTAssertNil(PlaybackTiming.audioLimit(container: 480, audioEnd: 0))
        XCTAssertNil(PlaybackTiming.audioLimit(container: 180, audioEnd: 480))
    }

    private func limit(_ container: Double, _ source: Double?, _ saved: Double?, _ catalogue: Double?,
                       _ audioEnd: Double? = nil) -> Double? {
        PlaybackTiming.trueLength(container: container, source: source, saved: saved, catalogue: catalogue,
                                  audioEnd: audioEnd)
    }

    func testTrueLengthCutsInflatedContainers() {
        // «Cry For Me»: 8:09 on the clock, 3:45 in the catalogue (×2.17).
        XCTAssertEqual(limit(489, nil, nil, 225), 225)
        XCTAssertEqual(limit(482, nil, nil, 241), 241)
        XCTAssertEqual(limit(426.131156462585, 213.066, nil, 480), 213.066)
        XCTAssertEqual(limit(489, nil, 225.4, 225), 225.4)
        XCTAssertEqual(limit(480, 180, nil, nil), 180)
        XCTAssertEqual(limit(489, nil, nil, nil, 225), 225)
    }

    func testTrueLengthLeavesHonestContainersAlone() {
        XCTAssertNil(limit(300, nil, nil, 240))
        XCTAssertNil(limit(480, 480, nil, 240))
        XCTAssertNil(limit(225, 225, nil, 225))
        XCTAssertNil(limit(213, 213.06, nil, nil))
        XCTAssertNil(limit(.nan, nil, nil, 225))
        XCTAssertNil(limit(213, .nan, nil, nil))
        XCTAssertNil(limit(489, nil, nil, 0))
        XCTAssertNil(limit(175, nil, nil, 189))
        XCTAssertNil(limit(205, nil, nil, 189))
    }

    func testOverrunOnlyForInflatedContainers() {
        XCTAssertTrue(PlaybackTiming.overran(position: 229, duration: 489, expected: 225))
        XCTAssertFalse(PlaybackTiming.overran(position: 226, duration: 489, expected: 225))
        XCTAssertFalse(PlaybackTiming.overran(position: 500, duration: 510, expected: 505))
        XCTAssertFalse(PlaybackTiming.overran(position: 200, duration: 205, expected: 189))
        XCTAssertFalse(PlaybackTiming.overran(position: 20, duration: 40, expected: 5))
    }

    func testSavedLengthsSurviveARestartAndDropTheOldest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("lengths.json")
        let store = LengthStore(file: file, limit: 2)
        store.set("aaaaaaaaaaa", 100)
        store.set("bbbbbbbbbbb", 200)
        store.set("ccccccccccc", 300)
        store.set("ddddddddddd", .nan)
        XCTAssertNil(store.get("aaaaaaaaaaa"))
        XCTAssertNil(store.get("ddddddddddd"))
        let reopened = LengthStore(file: file, limit: 2)
        XCTAssertEqual(reopened.get("bbbbbbbbbbb"), 200)
        XCTAssertEqual(reopened.get("ccccccccccc"), 300)
    }

    func testListRowsShowTheMeasuredLengthOfTheSameRecording() {
        XCTAssertEqual(SavedLengths.shown(nil, catalogue: 189, measured: 175), 175)
        XCTAssertEqual(SavedLengths.shown(nil, catalogue: 100, measured: 175), 100)
        XCTAssertEqual(SavedLengths.shown(nil, catalogue: nil, measured: 175), 175)
        XCTAssertEqual(SavedLengths.shown(nil, catalogue: 189), 189)
        // A doubled container length kept as the catalogue one: the queue shows what the player shows.
        XCTAssertEqual(SavedLengths.shown(nil, catalogue: 482, measured: 240), 240)
    }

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
}
