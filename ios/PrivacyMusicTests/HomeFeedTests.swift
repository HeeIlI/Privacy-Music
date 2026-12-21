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
}
