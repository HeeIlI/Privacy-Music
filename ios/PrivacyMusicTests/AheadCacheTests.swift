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

    func testOnlyVideoIDsGetAFile() {
        XCTAssertNil(AheadCache.file("../etc"))
        XCTAssertNil(AheadCache.file(""))
    }
}
