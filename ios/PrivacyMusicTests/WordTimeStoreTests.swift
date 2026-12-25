import XCTest
@testable import PrivacyMusic

final class WordTimeStoreTests: XCTestCase {
    private var folder: URL!
    private var store: WordTimeStore!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("WordTimes-" + UUID().uuidString)
        store = WordTimeStore(folder: folder, limit: 2)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testSavesAndReads() {
        let times = WordTimes(lines: [[1, 1.5], nil])
        XCTAssertNil(store.times(for: "a"))
        store.save(times, for: "a")
        XCTAssertEqual(store.times(for: "a"), times)
    }

    func testOlderVersionIsNotRead() {
        store.save(WordTimes(lines: [[1]], version: WordTimes.version - 1), for: "a")
        XCTAssertNil(store.times(for: "a"))
    }

    func testKeyFollowsTheText() {
        let one = [PhoneLyrics.Line(text: "one", start: 1)]
        let key = WordTimeStore.key(videoId: "dQw4w9WgXcQ", lines: one)
        XCTAssertEqual(key, WordTimeStore.key(videoId: "dQw4w9WgXcQ", lines: one))
        XCTAssertNotEqual(key, WordTimeStore.key(videoId: "dQw4w9WgXcQ", lines: [PhoneLyrics.Line(text: "two", start: 1)]))
        XCTAssertNotEqual(key, WordTimeStore.key(videoId: "dQw4w9WgXcQ", lines: [PhoneLyrics.Line(text: "one", start: 2)]))
    }
}
