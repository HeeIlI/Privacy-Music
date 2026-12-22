import XCTest
@testable import PrivacyMusic

final class PlaylistDeleteTests: XCTestCase {
    private func song(_ id: String) -> Song { Song(id: id, title: id) }

    func testRemovingTheSecondCopyKeepsTheFirstAndTheOtherRowsKeepTheirIdentity() {
        var songs = ["a", "b", "a", "c"].map(song)
        let rows = PlaylistRow.rows(songs)
        let index = PlaylistRow.index(of: rows[2].id, in: songs)
        XCTAssertEqual(index, 2)
        songs.remove(at: index!)
        XCTAssertEqual(songs.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(PlaylistRow.rows(songs).map(\.id), [rows[0].id, rows[1].id, rows[3].id])
    }

    func testUndoPutsSeveralRemovalsBackInOrder() {
        var songs = ["a", "b", "c", "d"].map(song)
        var stack = RemovalStack()
        for index in [1, 1] {
            stack.push(songs[index], at: index)
            songs.remove(at: index)
        }
        XCTAssertEqual(songs.map(\.id), ["a", "d"])
        RemovalStack.restore(stack.popAll(), into: &songs)
        XCTAssertEqual(songs.map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(stack.count, 0)
    }
}
