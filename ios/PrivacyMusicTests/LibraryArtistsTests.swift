import XCTest
@testable import PrivacyMusic

final class LibraryArtistsTests: XCTestCase {
    private func track(_ id: String, _ artists: [NameRef], thumbnail: String? = nil) -> Track {
        var song = Song(id: id, title: id, artists: artists)
        song.thumbnail = thumbnail
        return song.track
    }

    /// Owner 24.12: «Arctic Monkeys» stood twice, once by its channel and once by the bare label.
    func testOneArtistStandsOnce() {
        let groups = LibraryArtists.groups([
            track("a", [NameRef(name: "Arctic Monkeys", id: "UC1")]),
            track("b", [NameRef(name: "Arctic Monkeys", id: nil)], thumbnail: "https://example.invalid/b.jpg"),
        ])
        XCTAssertEqual(groups.map(\.name), ["Arctic Monkeys"])
        XCTAssertEqual(groups.first?.channel, "UC1")
        XCTAssertEqual(groups.first?.tracks.count, 2)
        XCTAssertEqual(groups.first?.cover?.id, "yt:b")
    }

    func testADuetWithItsOwnChannelStaysWholeAndAFileWithoutArtistIsLeftOut() {
        let groups = LibraryArtists.groups([
            track("a", [NameRef(name: "Nico & Vinz", id: "UC2")]),
            track("b", []),
        ])
        XCTAssertEqual(groups.map(\.name), ["Nico & Vinz"])
    }
}
