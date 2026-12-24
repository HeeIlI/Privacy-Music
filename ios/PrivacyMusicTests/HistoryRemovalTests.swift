import CryptoKit
import Foundation
import XCTest
@testable import PrivacyMusic

final class HistoryRemovalTests: XCTestCase {
    @MainActor
    func testRemovingASongDropsAllItsPlaysAndKeepsTheRest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = SymmetricKey(size: .bits256)
        let library = MusicLibrary(directory: directory, vault: StatsVault(directory: directory) { _ in key })
        let a = Song(id: "aaaaaaaaaaa", title: "A")
        let b = Song(id: "bbbbbbbbbbb", title: "B")
        for song in [a, b, a] {
            let token = try XCTUnwrap(library.startPlay(song))
            library.updatePlay(token, ms: 60_000, final: true)
        }
        XCTAssertEqual(library.history.map(\.id), ["aaaaaaaaaaa", "bbbbbbbbbbb"])

        XCTAssertTrue(library.removeFromHistory("aaaaaaaaaaa"))

        XCTAssertEqual(library.history.map(\.id), ["bbbbbbbbbbb"])
        XCTAssertFalse(library.plays.contains { $0.song == "aaaaaaaaaaa" })
        XCTAssertNil(library.activePlay)
        let reopened = MusicLibrary(directory: directory, vault: StatsVault(directory: directory) { _ in key })
        XCTAssertEqual(reopened.history.map(\.id), ["bbbbbbbbbbb"])
    }

    /// A listen is written when its song ends: the player learns from the mark that its song was taken out meanwhile,
    /// and the record keeps the time the listening began.
    @MainActor
    func testTheMarkChangesWithRemovalAndClearingAndARecordKeepsItsStart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = SymmetricKey(size: .bits256)
        let library = MusicLibrary(directory: directory, vault: StatsVault(directory: directory) { _ in key })
        let first = library.historyMark("a"), other = library.historyMark("b")
        XCTAssertTrue(library.removeFromHistory("a"))
        XCTAssertNotEqual(library.historyMark("a"), first, "even before its record is written")
        XCTAssertEqual(library.historyMark("b"), other)
        XCTAssertTrue(library.clearHistory())
        XCTAssertNotEqual(library.historyMark("b"), other)
        let token = try XCTUnwrap(library.startPlay(Song(id: "a", title: "A"), at: 123))
        library.updatePlay(token, ms: 45_000, final: true)
        XCTAssertEqual(library.plays, [PlayRecord(song: "a", at: 123, ms: 45_000)])
    }

    func testTheSongPlayingNowStandsFirstAndOnce() {
        let a = Song(id: "a", title: "A", artists: [], album: nil), b = Song(id: "b", title: "B", artists: [], album: nil)
        XCTAssertEqual(MusicLibrary.withCurrent(b, [a, b]).map(\.id), ["b", "a"])
        XCTAssertEqual(MusicLibrary.withCurrent(nil, [a, b]).map(\.id), ["a", "b"])
    }
}
