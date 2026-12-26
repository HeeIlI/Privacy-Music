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

    /// A write to the defaults posts a notification on the writing thread, and whoever listens may wait for the
    /// main thread, which reads the book while drawing. The book must be free to read by then.
    func testTheBookCanBeReadWhileItSaves() {
        final class Reads: @unchecked Sendable { var results: [DispatchTimeoutResult] = [] }
        let book = AlbumBook(defaults: defaults)
        let first = track("x1"), second = track("x2")
        let reads = Reads()
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                              object: defaults, queue: nil) { _ in
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                _ = book.neighbours(first, second)
                done.signal()
            }
            reads.results.append(done.wait(timeout: .now() + 2))
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        var song = Song(id: "x1", title: "x1")
        song.album = NameRef(name: "The Fame", id: "MPREb_fame")
        book.learn([song])
        book.learnOrder(albumID: "MPREb_fame", ids: ["x1", "x2"])
        XCTAssertEqual(reads.results, [.success, .success])
    }
}
