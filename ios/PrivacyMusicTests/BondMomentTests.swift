import XCTest
@testable import PrivacyMusic

/// PF7: a ring is shown once, the day it closes.
final class BondMomentTests: XCTestCase {
    private func bond(_ name: String, hours: Int64) -> ArtistBond {
        let ms = hours * 3_600_000
        return ArtistBond(key: name, name: name, ms: ms, plays: 1, days: 1, since: 0, topSongID: nil, topSongPlays: 0)
    }

    func testTheFirstRunIsSilent() {
        let result = BondMoments.check(bonds: [bond("a", hours: 60)], seen: nil)
        XCTAssertNil(result.moment)
        XCTAssertEqual(result.seen, ["a": 2])
    }

    func testANewRingIsOneMoment() {
        let result = BondMoments.check(bonds: [bond("a", hours: 50)], seen: ["a": 1])
        XCTAssertEqual(result.moment?.key, "a")
        XCTAssertNil(BondMoments.check(bonds: [bond("a", hours: 50)], seen: result.seen).moment)
    }

    func testTwoAtOnceShowTheHighestAndRecordBoth() {
        let result = BondMoments.check(bonds: [bond("a", hours: 12), bond("b", hours: 151)], seen: [:])
        XCTAssertEqual(result.moment?.key, "b")
        XCTAssertEqual(result.seen, ["a": 1, "b": 3])
    }

    func testARingIsNeverShownAgainAfterHistoryShrinks() {
        let smaller = BondMoments.check(bonds: [bond("a", hours: 11)], seen: ["a": 2])
        XCTAssertNil(smaller.moment)
        XCTAssertEqual(smaller.seen, ["a": 2])
    }

    @MainActor func testBlockedStatisticsGiveNothing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        music.statsOn = false
        let store = ArtistBondStore()
        await store.refresh(music)
        XCTAssertTrue(store.bonds.isEmpty)
        XCTAssertNil(store.moment(profile: "test", defaults: UserDefaults(suiteName: UUID().uuidString)!))
    }
}
