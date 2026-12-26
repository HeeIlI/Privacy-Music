import XCTest
@testable import PrivacyMusic

final class LibraryArtistsTests: XCTestCase {
    func testCollectionInputsKeepOrderAndRefreshMetadata() {
        let first = Song(id: "a", title: "First")
        let second = Song(id: "b", title: "Second")
        let third = Song(id: "c", title: "Third")
        let list = UserPlaylist(id: "p", name: "List", songs: [second, third], created: 0, modified: 0)
        let local = Track(id: "local", title: "Local", fileName: "local.m4a", hasCover: false, addedAt: Date())
        let input = LibraryCollectionInput(liked: [first], downloaded: [first, second], playlists: [list], local: [local])
        XCTAssertEqual(input.tracks.map(\.id), ["yt:a", "yt:b", "yt:c", "local"])
        let edited = LibraryCollectionInput(liked: [Song(id: "a", title: "New")], downloaded: input.downloaded,
                                            playlists: input.playlists, local: input.local)
        XCTAssertNotEqual(input, edited)
        XCTAssertEqual(edited.tracks.first?.title, "New")
    }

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
