import XCTest
@testable import PrivacyMusic

final class LibrarySnapshotsTests: XCTestCase {
    func testDueOncePerDay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(LibrarySnapshots.isDue(last: nil, now: now))
        XCTAssertFalse(LibrarySnapshots.isDue(last: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(LibrarySnapshots.isDue(last: now.addingTimeInterval(-86_400), now: now))
    }

    func testListIsNewestFirstAndIgnoresOtherFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["library-100.json", "library-300.json", "library-200.json", "music.json"] {
            try Data("{}".utf8).write(to: dir.appendingPathComponent(name))
        }
        XCTAssertEqual(LibrarySnapshots.list(in: dir).map { $0.url.lastPathComponent },
                       ["library-300.json", "library-200.json", "library-100.json"])
    }
}
