import XCTest
@testable import PrivacyMusic

final class LengthBookTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func book() -> LengthBook { LengthBook(file: directory.appendingPathComponent("lengths-v2.json")) }

    func testStrongerOriginWins() {
        let book = book()
        book.note("a", 225, .catalogue)
        book.note("a", 224.6, .stated)
        book.note("a", 490, .catalogue)
        XCTAssertEqual(book.get("a")?.seconds, 224.6)
        XCTAssertEqual(book.get("a")?.origin, .stated)
    }

    func testSilenceOnlyShortens() {
        let book = book()
        book.note("a", 300, .stated)
        book.noteSilence("a", from: 280)
        XCTAssertEqual(book.get("a")?.shown, 280)
        book.noteSilence("a", from: 310)
        XCTAssertEqual(book.get("a")?.shown, 280)
    }

    /// The album page says 3:45; the statistics kept a doubled 8:10 («Cry For Me»).
    func testRowsPreferTheBookOverAHistorySnapshot() {
        let book = book()
        book.note("a", 225, .catalogue)
        XCTAssertEqual(book.seconds(for: Song(id: "a", title: "a", duration: 490)), 225)
        book.note("b", 245, .legacy)
        XCTAssertEqual(book.seconds(for: Song(id: "b", title: "b", duration: 490)), 245)
    }

    func testSurvivesRestartAndKeepsManyEntries() {
        let first = book()
        for i in 0..<5000 { first.note("id\(i)", Double(100 + i % 300), .catalogue) }
        first.flush()
        let second = book()
        XCTAssertEqual(second.get("id0")?.seconds, 100)
        XCTAssertEqual(second.get("id4999")?.seconds, Double(100 + 4999 % 300))
    }

    func testMismatchesNameWhyARowShowsAnotherNumber() {
        let lengths = book()
        func song(_ id: String, _ seconds: Int) -> Song {
            var song = Song(id: id, title: id)
            song.duration = seconds // length-ok: a test row
            return song
        }
        lengths.note("aaaaaaaaaaa", 14, .stated)
        XCTAssertEqual(lengths.mismatches([song("aaaaaaaaaaa", 331)]).map(\.2), ["stated"])
        XCTAssertEqual(lengths.mismatches([song("bbbbbbbbbbb", 14), song("bbbbbbbbbbb", 331)]).map(\.2), ["dupId"])
        XCTAssertTrue(lengths.mismatches([song("ccccccccccc", 200)]).isEmpty)
    }
}
