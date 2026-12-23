import XCTest
@testable import PrivacyMusic

final class CollectionFactsTests: XCTestCase {
    func testArtistHasItsOwnLine() {
        let result = CollectionFacts.split("The Weeknd • Альбом • 2025", "14 пісень • 1 година 25 хвилин")
        XCTAssertEqual(result.author, "The Weeknd")
        XCTAssertEqual(result.facts, "Альбом · 2025 · 14 пісень · 1\u{00a0}год 25\u{00a0}хв")
    }

    func testTypeAndYearAloneAreNotAnArtist() {
        let result = CollectionFacts.split("Сингл • 2024", "1 пісня")
        XCTAssertNil(result.author)
        XCTAssertEqual(result.facts, "Сингл · 2024 · 1 пісня")
    }

    func testAPlainSubtitleIsTheAuthor() {
        XCTAssertEqual(CollectionFacts.split("YouTube Music", "").author, "YouTube Music")
    }
}
