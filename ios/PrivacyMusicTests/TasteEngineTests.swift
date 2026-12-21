import XCTest
@testable import PrivacyMusic

final class TasteEngineTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func song(_ id: String, _ artist: String) -> Song {
        Song(id: id, title: id, artists: [NameRef(name: artist)])
    }

    private func signals(plays: [PlayRecord] = [], songs: [Song] = [], liked: [Song] = []) -> TasteSignals {
        TasteSignals(seeds: ["One", "Two", "Three", "Four", "Five"].map { TasteArtist(name: $0) }, seededAt: now,
                     plays: plays, songs: Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) }),
                     liked: liked, hidden: [])
    }

    private func play(_ id: String, ms: Int64 = 60_000) -> PlayRecord {
        PlayRecord(song: id, at: Int64(now.timeIntervalSince1970 * 1000), ms: ms)
    }

    func testWithoutPlaysTheChosenArtistsLead() {
        let s = signals()
        let top = TasteEngine.sources(weights: TasteEngine.weights(s, now: now), seeds: s.seeds, related: [], round: 0)
        XCTAssertEqual(top.map(\.name), ["One", "Two", "Three", "Four", "Five"])
    }

    func testListeningBringsANewArtistIntoTheTopFive() {
        let new = song("n", "Newcomer")
        let s = signals(plays: Array(repeating: play("n"), count: 20), songs: [new])
        let top = TasteEngine.sources(weights: TasteEngine.weights(s, now: now), seeds: s.seeds, related: [], round: 0,
                                      known: ["newcomer": TasteArtist(name: "Newcomer")])
        XCTAssertEqual(top.first?.name, "Newcomer")
        XCTAssertEqual(top.count, 5)
    }

    func testSkipsLikesAndAging() {
        let s = signals(plays: [play("x", ms: 5_000), play("y", ms: 0)], songs: [song("x", "Skipped"), song("y", "Playing")],
                        liked: [song("z", "Liked")])
        let weights = TasteEngine.weights(s, now: now)
        XCTAssertEqual(weights["skipped"], -0.5)
        XCTAssertNil(weights["playing"])
        XCTAssertEqual(weights["liked"], 3)
        XCTAssertEqual(TasteEngine.weights(s, now: now.addingTimeInterval(60 * 86_400))["one"] ?? 0, 3, accuracy: 0.001)
    }

    func testDiscoverySlotIsUnheardAndRotates() {
        let related = [TasteArtist(name: "One"), TasteArtist(name: "Fresh A"), TasteArtist(name: "Fresh B")]
        let s = signals()
        let weights = TasteEngine.weights(s, now: now)
        let first = TasteEngine.sources(weights: weights, seeds: s.seeds, related: related, round: 0)
        let second = TasteEngine.sources(weights: weights, seeds: s.seeds, related: related, round: 1)
        XCTAssertEqual(first.count, 6)
        XCTAssertEqual(first.last?.name, "Fresh A")
        XCTAssertEqual(second.last?.name, "Fresh B")
    }

    func testQuickPicksSkipHiddenLimitArtistsAndRepeatForTheSameRound() {
        let candidates = (0..<5).map { song("a\($0)", "Alpha") } + [song("b", "Beta"), song("h", "Gamma"),
                          Song(id: "local:1", title: "Local"), Song(id: "v", title: "Video", isVideo: true)]
        let weights = ["alpha": 5.0, "beta": 1.0, "gamma": 9.0]
        func picks(_ round: Int) -> [String] {
            TasteEngine.quickPicks(candidates, weights: weights, recent: [], day: 100, round: round, limit: 10,
                                   hidden: ["h"]).map(\.id)
        }
        XCTAssertEqual(picks(0).filter { $0.hasPrefix("a") }.count, 2)
        XCTAssertEqual(picks(0).last, "b")
        XCTAssertFalse(picks(0).contains("h") || picks(0).contains("local:1") || picks(0).contains("v"))
        XCTAssertEqual(picks(0), picks(0))
    }

    func testRecentlyPlayedSongsRankLower() {
        let ids = TasteEngine.quickPicks([song("old", "A"), song("new", "B")], weights: ["a": 2, "b": 3],
                                         recent: ["new"], day: 1, round: 0, limit: 2).map(\.id)
        XCTAssertEqual(ids, ["old", "new"])
    }
}
