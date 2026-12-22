import XCTest
@testable import PrivacyMusic

final class ProfileCardTests: XCTestCase {
    func testOldProfileWithoutCardOpensAndLimitsApply() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(ProfileCard.load(from: directory), ProfileCard())
        try ProfileCard(nick: String(repeating: "W", count: 40), bio: "  ", color: "ruby").save(to: directory)
        let saved = ProfileCard.load(from: directory)
        XCTAssertEqual(saved.nick?.count, ProfileCard.nickLimit)
        XCTAssertNil(saved.bio)
        XCTAssertEqual(saved.color, "ruby")
    }
}
