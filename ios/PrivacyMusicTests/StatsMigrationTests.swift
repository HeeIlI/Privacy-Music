import XCTest
@testable import PrivacyMusic

final class StatsMigrationTests: XCTestCase {
    func testOnlyDoubledLengthsChange() {
        func song(_ id: String, _ duration: Int) -> Song {
            var song = Song(id: id, title: id, artists: [], thumbnail: nil)
            song.duration = duration
            return song
        }
        let stored = ["a": song("a", 490), "b": song("b", 245), "c": song("c", 300)]
        let fixed = StatsMigration.fixed(stored) { ["a": 245.0, "b": 245.0][$0] }
        XCTAssertEqual(fixed["a"]?.duration, 245)
        XCTAssertEqual(fixed["b"]?.duration, 245)
        XCTAssertEqual(fixed["c"]?.duration, 300)
    }
}
