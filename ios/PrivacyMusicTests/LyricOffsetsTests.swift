import XCTest
@testable import PrivacyMusic

final class LyricOffsetsTests: XCTestCase {
    func testShiftIsRememberedPerSongAndTheOldestAreDropped() throws {
        let suite = "test.lyrics." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        LyricOffsets.save(5, for: "a", defaults: defaults)
        XCTAssertEqual(LyricOffsets.load("a", defaults: defaults), 5)
        XCTAssertEqual(LyricOffsets.load("b", defaults: defaults), 0)
        for i in 0..<LyricOffsets.limit { LyricOffsets.save(1, for: "s\(i)", defaults: defaults) }
        XCTAssertEqual(LyricOffsets.load("a", defaults: defaults), 0)
        LyricOffsets.save(0, for: "s5", defaults: defaults)
        XCTAssertEqual(LyricOffsets.load("s5", defaults: defaults), 0)
    }
}
