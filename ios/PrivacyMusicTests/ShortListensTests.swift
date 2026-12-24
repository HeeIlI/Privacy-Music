import XCTest
@testable import PrivacyMusic

final class ShortListensTests: XCTestCase {
    private func listen(_ book: inout ShortListens, _ seconds: Int) {
        for _ in 0..<seconds { book.add(1) }
    }

    func testSkippedSongIsNotHeardEnough() {
        var book = ShortListens()
        XCTAssertNil(book.follow("a"))
        listen(&book, 9)
        XCTAssertEqual(book.follow("b"), ShortListens.Left(id: "a", files: ["a"], heardEnough: false))
    }

    func testTenSecondsInAllKeepTheSong() {
        var book = ShortListens()
        _ = book.follow("a")
        listen(&book, 6)
        _ = book.follow("b")
        _ = book.follow("a")
        listen(&book, 4)
        XCTAssertEqual(book.follow(nil)?.heardEnough, true)
    }

    func testSeeksAreNotListening() {
        var book = ShortListens()
        _ = book.follow("a")
        book.add(120)
        book.add(-5)
        XCTAssertEqual(book.follow("b")?.heardEnough, false)
    }

    func testTheSameSongIsNotLeftAndAlbumAudioIsHeld() {
        var book = ShortListens()
        _ = book.follow("clip")
        book.hold("album")
        XCTAssertNil(book.follow("clip"))
        XCTAssertEqual(book.follow("b")?.files, ["clip", "album"])
        XCTAssertEqual(book.files, ["b"])
    }

    func testKeptMarkStaysWithTheFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertFalse(AheadCache.kept(file))
        AheadCache.keep(file)
        XCTAssertTrue(AheadCache.kept(file))
    }
}
