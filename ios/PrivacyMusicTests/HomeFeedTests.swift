import XCTest
@testable import PrivacyMusic

@MainActor
final class HomeFeedTests: XCTestCase {
    private func mix(_ song: String) -> TasteMix {
        TasteMix(artist: TasteArtist(name: "Artist"), songs: [Song(id: song, title: song)], related: [])
    }

    func testFreshSetWaitsWhileHomeIsVisible() async {
        let feed = HomeFeed()
        await feed.offer([mix("first")], visible: true)
        XCTAssertEqual(feed.mixes.first?.songs.first?.id, "first", "nothing was on screen yet")
        await feed.offer([mix("second")], visible: true)
        XCTAssertEqual(feed.mixes.first?.songs.first?.id, "first")
        XCTAssertTrue(feed.freshReady)
        feed.applyPending()
        XCTAssertEqual(feed.mixes.first?.songs.first?.id, "second")
        XCTAssertFalse(feed.freshReady)
    }

    func testFreshSetAppliesAtOnceWhileHomeIsHidden() async {
        let feed = HomeFeed()
        await feed.offer([mix("first")], visible: true)
        await feed.offer([mix("second")], visible: false)
        XCTAssertEqual(feed.mixes.first?.songs.first?.id, "second")
        XCTAssertFalse(feed.freshReady)
    }

    func testSetGoesStaleAfterItsLifetime() async {
        let feed = HomeFeed()
        XCTAssertTrue(feed.stale)
        await feed.offer([mix("first")], visible: true)
        XCTAssertFalse(feed.stale)
        XCTAssertTrue(feed.isStale(now: Date().addingTimeInterval(HomeFeed.lifetime + 1)))
    }

    func testWarmingNothingReturns() async {
        await CoverWarmup.warm([nil, nil])
    }

    func testShelvesSurviveEncoding() throws {
        let album = AlbumItem(browseId: "b", playlistId: nil, title: "Album", subtitle: "", thumbnail: nil)
        let shelf = Shelf(title: "T", items: [.album(album), .song(Song(id: "s", title: "S"))], style: .carousel)
        let back = try JSONDecoder().decode([Shelf].self, from: JSONEncoder().encode([shelf]))
        XCTAssertEqual(back.first?.items, shelf.items)
        XCTAssertEqual(back.first?.style, .carousel)
    }

    func testRankingOffTheMainThreadGivesTheSameAnswerAndKeepsHiddenSongsOut() async {
        var inputs = HomeFeed.Inputs()
        for i in 0..<200 {
            inputs.songs["s\(i)"] = Song(id: "s\(i)", title: "Song \(i)",
                                         artists: [NameRef(name: "Artist \(i % 20)", id: nil)])
        }
        for i in 0..<2000 {
            inputs.plays.append(PlayRecord(song: "s\(i % 200)", at: Int64(1_000_000 + i), ms: 60_000))
        }
        inputs.hidden = ["s1"]
        let now = Date(timeIntervalSince1970: 2_000_000)
        let here = HomeFeed.ranked(inputs, mixes: [mix("near")], round: 0, now: now)
        let ready = inputs, shelf = mix("near")
        let there = await Task.detached { HomeFeed.ranked(ready, mixes: [shelf], round: 0, now: now) }.value
        XCTAssertFalse(here.picks.isEmpty)
        XCTAssertEqual(here.picks.map(\.id), there.picks.map(\.id))
        XCTAssertEqual(here.discoveries.map(\.id), there.discoveries.map(\.id))
        XCTAssertFalse(here.picks.contains { $0.id == "s1" })
    }
}
