import XCTest
@testable import PrivacyMusic

final class LengthMigrationTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func book() -> LengthBook { LengthBook(file: directory.appendingPathComponent("lengths-v2.json")) }

    private func song(_ id: String, _ duration: Int) -> Song { Song(id: id, title: id, duration: duration) }

    func testStatisticsDropPlayerSnapshots() {
        let book = book()
        book.note("b", 245, .stated)
        let cleaned = LengthMigration.cleaned(["a": song("a", 490), "b": song("b", 245)], book: book)
        XCTAssertNil(cleaned["a"]?.duration)
        XCTAssertEqual(cleaned["b"]?.duration, 245)
    }

    func testLikesTakeTheBooksNumber() {
        let book = book()
        book.note("a", 245, .catalogue)
        XCTAssertEqual(LengthMigration.healed([song("a", 490)], book: book).first?.duration, 245)
    }

    func testV1LengthsBecomeLegacyAndNeverBeatYouTube() throws {
        let book = book()
        book.note("a", 244, .stated)
        let file = directory.appendingPathComponent("lengths.json")
        try Data(#"[{"id":"a","seconds":245},{"id":"b","seconds":200}]"#.utf8).write(to: file)
        LengthMigration.importV1(file, into: book)
        XCTAssertEqual(book.get("a")?.seconds, 244)
        XCTAssertEqual(book.get("a")?.origin, .stated)
        XCTAssertEqual(book.get("b")?.origin, .legacy)
    }

    /// The healing pass runs again whenever the book learns more, after the one-time migration too.
    @MainActor
    func testLibraryCopiesFollowTheBookLater() {
        let library = MusicLibrary(directory: directory)
        let id = UUID().uuidString
        library.setLiked(song(id, 490), true)
        LengthBook.shared.note(id, 245, .catalogue)
        library.applyLengths()
        XCTAssertEqual(library.liked.first?.duration, 245)
    }

    func testRunsOncePerVersionAndLeavesDownloadsUnverified() throws {
        let suite = "lengths-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = book()
        XCTAssertTrue(LengthMigration.runOnce(defaults: defaults, downloads: [song("a", 213)], book: book))
        XCTAssertEqual(book.get("a")?.seconds, 213)
        XCTAssertNil(book.trusted("a"), "a saved number is not YouTube's: the healer must still ask")
        XCTAssertFalse(LengthMigration.runOnce(defaults: defaults, downloads: [], book: book))
    }
}
