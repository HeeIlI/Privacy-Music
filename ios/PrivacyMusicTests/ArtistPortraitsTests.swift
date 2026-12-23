import XCTest
@testable import PrivacyMusic

final class ArtistPortraitsTests: XCTestCase {
    func testSurvivesARestartAndDropsTheOldest() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = ArtistPortraits(file: file, limit: 2)
        store.set("https://a", for: "a")
        store.set("https://b", for: "b")
        store.set("https://a", for: "a")
        store.set("https://c", for: "c")
        store.flush()
        let reopened = ArtistPortraits(file: file, limit: 2)
        XCTAssertEqual(reopened.url(for: "a"), "https://a")
        XCTAssertEqual(reopened.url(for: "c"), "https://c")
        XCTAssertNil(reopened.url(for: "b"))
    }
}
