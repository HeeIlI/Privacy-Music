import XCTest
@testable import PrivacyMusic

/// Only the album's own neighbours join without a gap.
final class AlbumBookOrderTests: XCTestCase {
    private let suite = "AlbumBookOrderTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func track(_ id: String, album: NameRef? = NameRef(name: "The Fame", id: "MPREb_fame")) -> Track {
        var song = Song(id: id, title: id)
        song.album = album
        return song.track
    }

    func testOnlyTheNextSongOfTheAlbumIsANeighbour() {
        let book = AlbumBook(defaults: defaults)
        book.learnOrder(albumID: "MPREb_fame", ids: ["x1", "x2", "x3", "x4"])
        XCTAssertEqual(book.neighbours(track("x1"), track("x2")), true)
        XCTAssertEqual(book.neighbours(track("x2"), track("x4")), false)
        XCTAssertEqual(book.neighbours(track("x2"), track("x1")), false)
        book.flush()
        XCTAssertEqual(AlbumBook(defaults: defaults).neighbours(track("x3"), track("x4")), true, "remembered")
    }

    func testUnknownOrderIsUnknown() {
        let book = AlbumBook(defaults: defaults)
        XCTAssertNil(book.neighbours(track("x1"), track("x2")))
        XCTAssertEqual(book.unreadAlbum(track("x1"), track("x2")), "MPREb_fame")
        book.learnOrder(albumID: "MPREb_fame", ids: ["x1", "x2"])
        XCTAssertNil(book.unreadAlbum(track("x1"), track("x2")))
    }

    func testAlbumNamesAloneDoNotJoin() {
        let book = AlbumBook(defaults: defaults)
        book.learnOrder(albumID: "MPREb_hits", ids: ["y1", "y2"])
        let named = NameRef(name: "Greatest Hits", id: nil)
        XCTAssertNil(book.neighbours(track("y1", album: named), track("y2", album: named)))
    }

    func testOneAlbumJoinsUntilItsOrderSaysOtherwise() {
        let book = AlbumBook(defaults: defaults)
        XCTAssertTrue(book.joins(track("x1"), track("x3"), unknownOrder: true))
        XCTAssertFalse(book.joins(track("x1"), track("x3"), unknownOrder: false))
        book.learnOrder(albumID: "MPREb_fame", ids: ["x1", "x2", "x3"])
        XCTAssertFalse(book.joins(track("x1"), track("x3"), unknownOrder: true))
        XCTAssertTrue(book.joins(track("x2"), track("x3"), unknownOrder: true))
    }

    func testASingleWithTheSameTitleIsNotANeighbour() {
        let book = AlbumBook(defaults: defaults)
        book.learnOrder(albumID: "MPREb_fame", ids: ["x1", "x2"])
        let single = track("s2", album: NameRef(name: "The Fame", id: "MPREb_single"))
        XCTAssertNotEqual(book.neighbours(track("x1"), single), true)
        XCTAssertFalse(book.joins(track("x1"), single, unknownOrder: true))
    }

    /// A list that names no album still plays the page's own id, so the book knows where it stands.
    func testThePageIdFromAListWithoutAlbumsIsANeighbour() {
        let book = AlbumBook(defaults: defaults)
        var named = Song(id: "x2", title: "x2")
        named.album = NameRef(name: "The Fame", id: "MPREb_fame")
        book.learn([named])
        book.learnOrder(albumID: "MPREb_fame", ids: ["x1", "x2"])
        XCTAssertEqual(book.neighbours(track("x1"), track("x2", album: nil)), true)
    }

    @MainActor
    func testAClipIsNotTheRecording() {
        var audio = track("x1"), clip = track("x2")
        audio.videoType = AudioVersion.audioType
        clip.videoType = "MUSIC_VIDEO_TYPE_OMV"
        XCTAssertTrue(AudioVersions.shared.playsRecording(audio))
        XCTAssertFalse(AudioVersions.shared.playsRecording(clip))
        XCTAssertTrue(AudioVersions.shared.playsRecording(track("x3")), "a type nobody stated is not a clip")
    }

    func testTheSwitchIsOnUnlessSaidOtherwise() {
        XCTAssertTrue(TransitionPlan.albumQueue(defaults))
        defaults.set("NO", forKey: "phone.albumQueue")
        XCTAssertFalse(TransitionPlan.albumQueue(defaults))
    }

    func testTheOldestOrderGoesPastTheLimit() {
        let book = AlbumBook(defaults: defaults)
        for i in 0...AlbumBook.orderLimit { book.learnOrder(albumID: "MPRE\(i)", ids: ["a\(i)", "b\(i)"]) }
        func pair(_ i: Int) -> Bool? {
            let album = NameRef(name: "n", id: "MPRE\(i)")
            return book.neighbours(track("a\(i)", album: album), track("b\(i)", album: album))
        }
        XCTAssertNil(pair(0))
        XCTAssertEqual(pair(1), true)
        XCTAssertEqual(pair(AlbumBook.orderLimit), true)
    }
}
