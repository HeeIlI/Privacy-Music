import XCTest
@testable import PrivacyMusic

final class FreeSpaceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
    private func play(_ id: String, daysAgo: Double) -> PlayRecord {
        PlayRecord(song: id, at: Int64(ago(daysAgo).timeIntervalSince1970 * 1000), ms: 60_000)
    }
    private func song(_ id: String, album: String? = nil) -> Song {
        var song = Song(id: id, title: id, artists: [], thumbnail: nil)
        song.album = album.map { NameRef(name: $0, id: "MPRE" + $0) }
        return song
    }

    func testOnlyWhatWasNotHeardForSixtyDaysLargestFirst() {
        let songs = [song("heard"), song("old"), song("new"), song("never"), song("a1", album: "A"), song("a2", album: "A")]
        let sizes: [String: Int64] = ["heard": 9, "old": 3, "new": 9, "never": 5, "a1": 4, "a2": 4]
        let groups = FreeSpace.groups(songs: songs, plays: [play("heard", daysAgo: 10), play("old", daysAgo: 90)],
                                      saved: { $0 == "new" ? self.ago(5) : self.ago(200) }, size: { sizes[$0] ?? 0 },
                                      playlists: [], now: now)
        XCTAssertEqual(groups.map(\.id), ["album:MPREA", "song:never", "song:old"])
        XCTAssertEqual(groups[0].bytes, 8)
        XCTAssertNil(groups[1].lastPlayed)
        XCTAssertNotNil(groups[2].lastPlayed)
    }

    func testAPlaylistKeptOfflineIsOneGroup() {
        let groups = FreeSpace.groups(songs: [song("x"), song("y")], plays: [], saved: { _ in self.ago(100) },
                                      size: { _ in 1 }, playlists: [(id: "p", name: "Road", songs: ["x", "y"])], now: now)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].title, "Road")
        XCTAssertEqual(groups[0].ids, ["x", "y"])
    }
}
