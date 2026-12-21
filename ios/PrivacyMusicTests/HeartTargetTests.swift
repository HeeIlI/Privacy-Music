import XCTest
@testable import PrivacyMusic

@MainActor
final class HeartTargetTests: XCTestCase {
    func testHeartSavesIntoTheChosenPlaylistWithoutTouchingLikes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        let song = Song(id: "aaaaaaaaaaa", title: "A")
        let list = music.createPlaylist("Road")

        XCTAssertNil(music.heartPlaylist(""))
        XCTAssertEqual(music.heartPlaylist(list.id)?.name, "Road")
        music.toggle(song, in: list.id)
        music.add([song], to: list.id)
        XCTAssertTrue(music.inPlaylist(song.id, list.id))
        XCTAssertEqual(music.playlist(list.id)?.songs.count, 1)
        music.toggle(song, in: list.id)
        XCTAssertFalse(music.inPlaylist(song.id, list.id))
        XCTAssertTrue(music.liked.isEmpty)

        music.deletePlaylist(list.id)
        XCTAssertNil(music.heartPlaylist(list.id))
    }
}
