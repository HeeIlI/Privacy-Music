import XCTest
@testable import PrivacyMusic

@MainActor
final class GenreArtTests: XCTestCase {
    func testSecondVisitAsksNothing() {
        let names = PhoneGenre.names
        let covers = Dictionary(uniqueKeysWithValues: names.map { ($0, "https://example.com/" + $0) })
        let now = 2_000_000_000.0
        let stamps = Dictionary(uniqueKeysWithValues: names.map { ($0, now - 86_400) })
        XCTAssertEqual(GenreArt.wanted(names: names, covers: covers, stamps: stamps, renewed: 0, now: now), [])
        XCTAssertEqual(GenreArt.wanted(names: names, covers: [:], stamps: [:], renewed: 0, now: now), names)
    }

    func testOldCoversAreRenewedOneADay() {
        let names = PhoneGenre.names
        let covers = Dictionary(uniqueKeysWithValues: names.map { ($0, "x") })
        let now = 2_000_000_000.0
        XCTAssertEqual(GenreArt.wanted(names: names, covers: covers, stamps: [:], renewed: 0, now: now).count, 1)
        XCTAssertEqual(GenreArt.wanted(names: names, covers: covers, stamps: [:], renewed: now - 100, now: now), [])
    }
}
