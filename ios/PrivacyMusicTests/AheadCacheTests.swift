import XCTest
@testable import PrivacyMusic

final class AheadCacheTests: XCTestCase {
    func testTrimDeletesLeastRecentlyUsedFirst() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let names = ["old", "mid", "new"]
        for (i, name) in names.enumerated() {
            let url = dir.appendingPathComponent(name + ".m4a")
            try Data(repeating: 1, count: 10).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 + i))],
                                                  ofItemAtPath: url.path)
        }
        try Data(repeating: 1, count: 50).write(to: dir.appendingPathComponent("x.m4a.part"))
        AheadCache.trim(in: dir, to: 25)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(left, ["mid.m4a", "new.m4a", "x.m4a.part"])
    }

    func testUnmeasuredSavedSongsAreDroppedOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "ahead-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: dir)
            defaults.removePersistentDomain(forName: suite)
        }
        let book = LengthBook(file: dir.appendingPathComponent("lengths-v2.json"))
        book.note("measured111", 100, .stated)
        for name in ["measured111", "unknown1111"] {
            try Data([1]).write(to: dir.appendingPathComponent(name + ".m4a"))
        }
        AheadCache.dropUnmeasured(in: dir, book: book, defaults: defaults)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("measured111.m4a").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("unknown1111.m4a").path))
        try Data([1]).write(to: dir.appendingPathComponent("unknown1111.m4a"))
        AheadCache.dropUnmeasured(in: dir, book: book, defaults: defaults)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("unknown1111.m4a").path))
    }

    func testOnlyVideoIDsGetAFile() {
        XCTAssertNil(AheadCache.file("../etc"))
        XCTAssertNil(AheadCache.file(""))
    }
}
