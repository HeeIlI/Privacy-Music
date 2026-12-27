import CryptoKit
import Foundation
import XCTest
@testable import PrivacyMusic

final class MusicLibraryStorageTests: XCTestCase {
    @MainActor
    func testPreservesDamagedLibraryBeforeSavingNewData() throws {
        try withDirectory { directory in
            let file = directory.appendingPathComponent("music.json")
            let damaged = Data("invalid library".utf8)
            try damaged.write(to: file)

            let key = SymmetricKey(size: .bits256)
            let vault = StatsVault(directory: directory) { _ in key }
            let library = MusicLibrary(directory: directory, vault: vault)
            let archived = try FileManager.default.contentsOfDirectory(at: vault.file.deletingLastPathComponent(), includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("music.broken-") }
            XCTAssertEqual(archived.count, 1)
            let path = try XCTUnwrap(archived.first)
            let bytes = try Data(contentsOf: path)
            XCTAssertNotEqual(bytes, damaged)
            XCTAssertEqual(try vault.open(bytes, name: path.lastPathComponent), damaged)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

            library.setLiked(Song(id: "fresh", title: "Fresh"), true)
            XCTAssertEqual(MusicLibrary(directory: directory).liked.map(\.id), ["fresh"])
        }
    }

    @MainActor
    func testFailedReadDoesNotReplaceTheExistingPath() throws {
        try withDirectory { directory in
            let destination = directory.appendingPathComponent("blocked", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("music.json")
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: destination)

            let library = MusicLibrary(directory: directory)
            library.setLiked(Song(id: "not-saved", title: "Not saved"), true)

            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), destination.path)
        }
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}

extension MusicLibraryStorageTests {
    private func legacyMusic() throws -> Data {
        let song = Song(id: "sensitive", title: "Private title")
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(song))
        let old: JSONObj = [
            "liked": [], "likedAt": [:], "playlists": [], "tombs": [:], "statsOn": true,
            "plays": [["song": song.id, "at": 123, "ms": 40000]],
            "songs": [song.id: encoded]
        ]
        return try JSONSerialization.data(withJSONObject: old)
    }

    @MainActor
    func testMigrationEncryptsAndRemovesOldPlaintextOnlyAfterVerification() throws {
        try withDirectory { directory in
            let file = directory.appendingPathComponent("music.json")
            let search = directory.appendingPathComponent("searches.json")
            let oldImport = directory.appendingPathComponent("Restored/backup.json")
            try FileManager.default.createDirectory(at: oldImport.deletingLastPathComponent(), withIntermediateDirectories: true)
            let original = try legacyMusic()
            try original.write(to: file)
            try original.write(to: oldImport)
            try JSONEncoder().encode(["Secret search"]).write(to: search)

            let locked = StatsVault(directory: directory) { _ in throw StatsVault.Failure.unavailable }
            let failed = MusicLibrary(directory: directory, vault: locked)
            XCTAssertTrue(failed.statsUnavailable)
            XCTAssertFalse(failed.clearHistory())
            XCTAssertNil(failed.startPlay(Song(id: "s", title: "Song")))
            failed.setLiked(Song(id: "other", title: "Other"), true)
            XCTAssertEqual(try Data(contentsOf: file), original)
            XCTAssertEqual(try Data(contentsOf: oldImport), original)

            let key = SymmetricKey(size: .bits256)
            let vault = StatsVault(directory: directory) { _ in key }
            let library = MusicLibrary(directory: directory, vault: vault)
            XCTAssertFalse(library.statsUnavailable)
            XCTAssertEqual(library.history.map(\.title), ["Private title"])
            XCTAssertEqual(library.searches, ["Secret search"])
            let clean = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? JSONObj)
            XCTAssertNil(clean["plays"])
            XCTAssertNil(clean["songs"])
            XCTAssertFalse(FileManager.default.fileExists(atPath: search.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: oldImport.path))
            let encrypted = try Data(contentsOf: vault.file)
            XCTAssertNil(encrypted.range(of: Data("Private title".utf8)))
            XCTAssertNil(encrypted.range(of: Data("Secret search".utf8)))

            // Retry after a termination between writing the vault and removing music.json's old fields.
            try original.write(to: file)
            let reloaded = MusicLibrary(directory: directory, vault: StatsVault(directory: directory) { _ in key })
            XCTAssertEqual(reloaded.plays, [PlayRecord(song: "sensitive", at: 123, ms: 40000)])
            XCTAssertEqual(reloaded.searches, ["Secret search"])
            XCTAssertEqual(try Data(contentsOf: vault.file), encrypted)
        }
    }

    @MainActor
    func testStaleUpdatesAndCorruptedCiphertextCannotReviveOrOverwriteStats() throws {
        try withDirectory { directory in
            let key = SymmetricKey(size: .bits256)
            let vault = StatsVault(directory: directory) { _ in key }
            let music = MusicLibrary(directory: directory, vault: vault)
            let token = try XCTUnwrap(music.startPlay(Song(id: "before", title: "Private")))
            music.updatePlay(token, ms: 30_000, final: true)
            XCTAssertTrue(music.clearHistory())
            XCTAssertTrue(music.songs.isEmpty)
            let current = try XCTUnwrap(music.startPlay(Song(id: "after", title: "New")))
            music.updatePlay(token, ms: 100_000, final: true)
            music.updatePlay(current, ms: 30_000, final: true)
            music.statsOn = false
            music.updatePlay(current, ms: 120_000, final: true)
            XCTAssertEqual(music.plays.map(\.ms), [30_000])
            // A final update is written after a quiet moment (step 7.0); leaving the screen writes it at once.
            music.flushStats()
            XCTAssertEqual(try vault.load()?.plays, music.plays)
            var damaged = try Data(contentsOf: vault.file)
            damaged[damaged.count - 1] ^= 1
            try damaged.write(to: vault.file)
            XCTAssertFalse(music.clearHistory())
            let failed = MusicLibrary(directory: directory, vault: StatsVault(directory: directory) { _ in key })
            XCTAssertTrue(failed.statsUnavailable)
            failed.clearSearches()
            failed.setLiked(Song(id: "other", title: "Other"), true)
            XCTAssertEqual(try Data(contentsOf: vault.file), damaged)
        }
    }

    @MainActor
    func testSyncIgnoresStatsEvenWhenPeerRequestsThem() throws {
        try withDirectory { directory in
            let key = SymmetricKey(size: .bits256)
            let music = MusicLibrary(directory: directory, vault: StatsVault(directory: directory) { _ in key })
            let token = try XCTUnwrap(music.startPlay(Song(id: "mine", title: "Private")))
            music.updatePlay(token, ms: 35_000, final: true)
            XCTAssertEqual(music.version, 0)
            let dump = music.syncDump(cats: ["stats", "likes"])
            XCTAssertNil(dump["plays"])
            XCTAssertNil(dump["pl_songs"])
            XCTAssertEqual(dump["cats"] as? [String], ["likes"])
            let peer: JSONObj = ["cats": ["stats"], "pl_songs": ["other": ["id": "other"]], "plays": [["other", 50, 60000]]]
            XCTAssertFalse(music.syncMerge(peer, accept: ["stats"]))
            XCTAssertEqual(music.plays.map(\.song), ["mine"])
        }
    }

    @MainActor
    func testStartOverKeepsTheUnreadableFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let good = SymmetricKey(size: .bits256)
        let writer = StatsVault(directory: dir, key: { _ in good })
        try writer.save(.init(plays: [PlayRecord(song: "a", at: 1, ms: 40_000)]))
        // Another signing team: the old key is gone and none may be created for an existing file.
        let fresh = SymmetricKey(size: .bits256)
        let lost = StatsVault(directory: dir, key: { create in
            guard create else { throw StatsVault.Failure.unavailable }
            return fresh
        })
        let library = MusicLibrary(directory: dir, vault: lost)
        XCTAssertTrue(library.statsUnavailable)
        XCTAssertTrue(library.startStatsOver())
        XCTAssertFalse(library.statsUnavailable)
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("Private").path)
        XCTAssertTrue(kept.contains { $0.hasPrefix("statistics.v1.unreadable-") })
    }
}

extension MusicLibraryStorageTests {
    @MainActor
    func testStatisticsOpenOnRetryWithoutRewritingThem() throws {
        try withDirectory { directory in
            let key = SymmetricKey(size: .bits256)
            let writer = StatsVault(directory: directory) { _ in key }
            var saved = StatsVault.Contents()
            saved.searches = ["kept"]
            try writer.save(saved)
            let before = try Data(contentsOf: writer.file)

            var locked = true
            let vault = StatsVault(directory: directory) { _ in
                if locked { throw StatsVault.Failure.unavailable }
                return key
            }
            let library = MusicLibrary(directory: directory, vault: vault)
            XCTAssertTrue(library.statsUnavailable)
            XCTAssertFalse(library.retryStats())
            locked = false
            XCTAssertTrue(library.retryStats())
            XCTAssertFalse(library.statsUnavailable)
            XCTAssertEqual(library.searches, ["kept"])
            XCTAssertEqual(try Data(contentsOf: writer.file), before)
        }
    }
}

extension MusicLibraryStorageTests {
    /// The write that follows a song must not hold the main thread, and leaving the screen must wait for it.
    @MainActor
    func testStatisticsAreWrittenWithoutWaitingAndFlushWaitsForThem() throws {
        try withDirectory { directory in
            let key = SymmetricKey(size: .bits256)
            var slow = false
            let vault = StatsVault(directory: directory) { _ in
                if slow { Thread.sleep(forTimeInterval: 0.5) }
                return key
            }
            let music = MusicLibrary(directory: directory, vault: vault)
            let token = try XCTUnwrap(music.startPlay(Song(id: "slow", title: "Slow")))
            music.updatePlay(token, ms: 40_000, final: true)
            slow = true
            let start = Date()
            music.writeStatsInBackground()
            XCTAssertLessThan(Date().timeIntervalSince(start), 0.3)
            music.flushStats()
            slow = false
            let written = StatsVault(directory: directory) { _ in key }
            XCTAssertEqual(try written.load()?.plays, music.plays)
        }
    }

    @MainActor
    func testDeletionAlonePersistsAndNewerLikeWins() throws {
        try withDirectory { directory in
            let key = SymmetricKey(size: .bits256)
            let vault = StatsVault(directory: directory) { _ in key }
            let a = MusicLibrary(directory: directory, vault: vault)
            let cats: Set<String> = ["likes", "playlists"]
            XCTAssertTrue(a.syncMerge(["unlikes": [["a", 10]], "pldel": [["x", 10]]], accept: cats))
            a.flushPendingSave()
            let b = MusicLibrary(directory: directory, vault: vault)
            XCTAssertEqual(b.tombs["like:a"], 10)
            XCTAssertEqual(b.tombs["playlist:x"], 10)
            let song: JSONObj = ["id": "a", "title": "A"]
            for t in [20, 40] { XCTAssertTrue(b.syncMerge(["likes": [[song, t]]], accept: cats)) }
            XCTAssertFalse(b.syncMerge(["unlikes": [["a", 30]]], accept: cats))
            XCTAssertEqual(b.likedAt["a"], 40)
            XCTAssertEqual(b.liked.count, 1)
            XCTAssertTrue(b.syncMerge(["unlikes": [["a", 40]]], accept: cats))
            XCTAssertTrue(b.liked.isEmpty)
        }
    }
}
