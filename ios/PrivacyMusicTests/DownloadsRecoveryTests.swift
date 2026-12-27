import XCTest
@testable import PrivacyMusic

/// Catalogue and Downloads folder recovery after an interrupted download, catalogue write or delete.
final class DownloadsRecoveryTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func touch(_ name: String) throws {
        try Data([1, 2, 3]).write(to: dir.appendingPathComponent(name))
    }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path)
    }

    func testReconcileKeepsListedAudioAndRemovesLeftovers() throws {
        try touch("aaaaaaaaaaa.m4a")
        try touch("bbbbbbbbbbb.m4a")
        try touch("ccccccccccc.m4a.part")
        try touch("notes.txt")
        let list = [Song(id: "aaaaaaaaaaa", title: "A"), Song(id: "ddddddddddd", title: "D"),
                    Song(id: "aaaaaaaaaaa", title: "A again"), Song(id: "../bad", title: "Bad")]
        let kept = Downloads.reconcile(list, in: dir, catalogueExists: true)
        XCTAssertEqual(kept.map(\.id), ["aaaaaaaaaaa"])
        XCTAssertTrue(exists("aaaaaaaaaaa.m4a"))
        XCTAssertFalse(exists("bbbbbbbbbbb.m4a"), "audio the catalogue does not list is removed")
        XCTAssertFalse(exists("ccccccccccc.m4a.part"), "unfinished downloads are removed")
        XCTAssertTrue(exists("notes.txt"), "unrelated files are never touched")
    }

    func testMissingCatalogueNeverDeletesAudio() throws {
        try touch("aaaaaaaaaaa.m4a")
        try touch("bbbbbbbbbbb.m4a.part")
        let kept = Downloads.reconcile([], in: dir, catalogueExists: false)
        XCTAssertTrue(kept.isEmpty)
        XCTAssertTrue(exists("aaaaaaaaaaa.m4a"))
        XCTAssertFalse(exists("bbbbbbbbbbb.m4a.part"))
    }

    @MainActor
    func testQueuedDownloadKeepsItsTitleForTheProgressRow() {
        let downloads = Downloads()
        downloads.download([Song(id: "aaaaaaaaaaa", title: "Song A")])
        XCTAssertEqual(downloads.titles["aaaaaaaaaaa"], "Song A")
        downloads.cancelPending()
    }

    func testLostThenRebuiltCatalogueDoesNotEraseAudio() throws {
        for id in ["aaaaaaaaaaa", "bbbbbbbbbbb"] { try touch(id + ".m4a") }
        _ = Downloads.reconcile([], in: dir, catalogueExists: false)
        try touch("ccccccccccc.m4a")
        let data = try JSONEncoder().encode([Song(id: "ccccccccccc", title: "C")])
        let list = try JSONDecoder().decode([Song].self, from: data)
        for _ in 0..<2 { _ = Downloads.reconcile(list, in: dir, catalogueExists: true) }
        for id in ["aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc"] {
            XCTAssertTrue(exists(id + ".m4a"))
        }
    }

    func testCompletedLeftoverIsRecoverable() throws {
        try touch("aaaaaaaaaaa.m4a")
        _ = Downloads.reconcile([], in: dir, catalogueExists: true)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("Recovered/aaaaaaaaaaa.m4a")), Data([1, 2, 3]))
    }
}
