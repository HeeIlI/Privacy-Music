import XCTest
@testable import PrivacyMusic

final class PicksMemoryTests: XCTestCase {
    func testKeepsAWeekAndNoMoreThanTheCap() {
        let day: Int64 = 86_400_000
        var memory = PicksMemory()
        memory.note(["old"], artists: [], at: day)
        memory.note(["new"], artists: ["a"], at: 9 * day)
        XCTAssertNil(memory.shown["old"])
        XCTAssertEqual(memory.lastArtists, ["a"])
        memory.note((0..<500).map { "id\($0)" }, artists: [], at: 10 * day)
        XCTAssertEqual(memory.shown.count, PicksMemory.cap)
        XCTAssertNil(memory.shown["new"], "the oldest go first")
    }

    func testSavedPerProfile() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "picks-test"))
        defer { defaults.removePersistentDomain(forName: "picks-test") }
        var memory = PicksMemory()
        memory.note(["x"], artists: ["a"], at: 1_000)
        memory.save(profile: "one", defaults: defaults)
        XCTAssertEqual(PicksMemory.load(profile: "one", defaults: defaults), memory)
        XCTAssertEqual(PicksMemory.load(profile: "two", defaults: defaults), PicksMemory())
        XCTAssertNotEqual(PicksMemory.key("one"), PicksMemory.key("two"))
    }
}
