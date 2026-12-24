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
