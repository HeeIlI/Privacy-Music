import XCTest
@testable import PrivacyMusic

@MainActor
final class OfflinePlaylistsTests: XCTestCase {
    func testMissingSongsAreTakenOnceAndWithinTheLimit() {
        let a = Song(id: "aaaaaaaaaaa", title: "A"), b = Song(id: "bbbbbbbbbbb", title: "B"), c = Song(id: "ccccccccccc", title: "C")
        XCTAssertEqual(Downloads.missing([[a, b], [b, c]], known: [a.id], room: 10).map(\.id), [b.id, c.id])
        XCTAssertEqual(Downloads.missing([[a, b, c]], known: [], room: 2).map(\.id), [a.id, b.id])
        XCTAssertTrue(Downloads.missing([[a]], known: [], room: 0).isEmpty)
    }
}
