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

    func testDamagedOrLostRegistryIsNotANewInstallation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("profiles.json")
        XCTAssertEqual(try ProfileStore.readProfiles(url).first?.id, "main")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Profiles/" + UUID().uuidString),
                                                withIntermediateDirectories: true)
        XCTAssertThrowsError(try ProfileStore.readProfiles(url))
        try Data([1]).write(to: url)
        XCTAssertThrowsError(try ProfileStore.readProfiles(url))
        XCTAssertEqual(try Data(contentsOf: url), Data([1]))
    }
}
