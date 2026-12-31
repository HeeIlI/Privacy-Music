import XCTest
@testable import PrivacyMusic

final class MixSourceTests: XCTestCase {
    private func song(_ id: String) -> Track {
        var track = Track.testTone
        track.id = "youtube:\(id)"
        track.videoId = id
        return track
    }

    func testTheComingSongIsFetchedFirstAndSavedOnesAreNot() {
        let a = song("aaaaaaaaaaa"), b = song("bbbbbbbbbbb")
        XCTAssertEqual(MixSource.wanted(current: a, next: b) { _ in false }, ["bbbbbbbbbbb", "aaaaaaaaaaa"])
        XCTAssertEqual(MixSource.wanted(current: a, next: b) { $0 == "bbbbbbbbbbb" }, ["aaaaaaaaaaa"])
        XCTAssertEqual(MixSource.wanted(current: a, next: a) { _ in false }, ["aaaaaaaaaaa"])
    }

    func testAClipIsFetchedByItsAudio() {
        let a = song("aaaaaaaaaaa"), b = song("bbbbbbbbbbb")
        let audio = { (track: Track) -> String? in track.videoId == "bbbbbbbbbbb" ? "ccccccccccc" : track.videoId }
        XCTAssertEqual(MixSource.wanted(current: a, next: b, id: audio) { _ in false }, ["ccccccccccc", "aaaaaaaaaaa"])
        XCTAssertEqual(MixSource.wanted(current: a, next: b, id: audio) { $0 == "ccccccccccc" }, ["aaaaaaaaaaa"])
    }

    func testMobileDataOnlyWhenAllowedAndNeverWhileSaving() {
        var state = WorkState()
        XCTAssertTrue(MixSource.mayFetch(mobile: false, state: state, canBuffer: true))
        XCTAssertFalse(MixSource.mayFetch(mobile: true, state: state, canBuffer: false))
        state.cellular = true
        XCTAssertFalse(MixSource.mayFetch(mobile: false, state: state, canBuffer: true))
        XCTAssertTrue(MixSource.mayFetch(mobile: true, state: state, canBuffer: true))
        for change in [{ (s: inout WorkState) in s.constrained = true }, { $0.lowPower = true }, { $0.thermal = .fair }] {
            var saving = state
            change(&saving)
            XCTAssertFalse(MixSource.mayFetch(mobile: true, state: saving, canBuffer: true))
        }
    }
}

/// The coming song's file on mobile data, and the one-time move of the old default.
final class MixNextFetchTests: XCTestCase {
    private func may(_ state: WorkState, allowed: Bool = true, heard: Double = 60, left: Double = 100) -> Bool {
        MixSource.mayFetchNext(allowed: allowed, state: state, canBuffer: true, heard: heard, left: left)
    }

    func testOnlyNearTheEndAndNeverWhileSaving() {
        var state = WorkState()
        state.cellular = true
        state.thermal = .fair
        XCTAssertTrue(may(state))
        XCTAssertFalse(may(state, allowed: false))
        XCTAssertFalse(may(state, heard: 29))
        XCTAssertTrue(may(state, left: 240))
        XCTAssertFalse(may(state, left: 241))
        XCTAssertTrue(MixSource.mayFetchNext(allowed: true, state: state, canBuffer: true, heard: 30, left: 400, eager: true))
        XCTAssertFalse(MixSource.mayFetchNext(allowed: true, state: state, canBuffer: true, heard: 29, left: 400, eager: true))
        for change in [{ (s: inout WorkState) in s.constrained = true }, { $0.lowPower = true },
                       { $0.thermal = .serious }] {
            var saving = state
            change(&saving)
            XCTAssertFalse(may(saving))
        }
    }

    func testOneMoreIdPassesBesideTheRule() {
        XCTAssertEqual(AheadCache.picked(["a", "b", "c"], nextWhole: "b") { _ in false }, ["b"])
        XCTAssertEqual(AheadCache.picked(["a", "b"], nextWhole: nil) { $0 == "a" }, ["a"])
    }

    func testTheOldDefaultMovesOnce() {
        let suite = "MixNextFetchTests"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for (stored, moved) in [(nil, "next"), ("wifi", "next"), ("always", "always")] as [(String?, String?)] {
            defaults.removePersistentDomain(forName: suite)
            if let stored { defaults.set(stored, forKey: MixSettings.onlineKey) }
            MixSettings.moveOnlineDefault(defaults)
            XCTAssertEqual(defaults.string(forKey: MixSettings.onlineKey), moved)
        }
        defaults.set("wifi", forKey: MixSettings.onlineKey)
        MixSettings.moveOnlineDefault(defaults)
        XCTAssertEqual(defaults.string(forKey: MixSettings.onlineKey), "wifi", "a choice made after the move stays")
    }
}
