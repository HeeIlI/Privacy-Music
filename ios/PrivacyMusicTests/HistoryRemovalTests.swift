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
}
