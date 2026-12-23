import XCTest
@testable import PrivacyMusic

@MainActor
final class LengthHealerTests: XCTestCase {
    private final class Calls: @unchecked Sendable { var sizes: [Int] = [] }

    func testAsksInFiftiesAndAtMostOnceAWeek() async throws {
        let suite = "healer-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let offline = UserDefaults.standard.bool(forKey: "phone.offline")
        UserDefaults.standard.set(false, forKey: "phone.offline")
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.set(offline, forKey: "phone.offline")
        }
        let calls = Calls()
        let healer = LengthHealer(defaults: defaults)
        healer.fetch = { ids in calls.sizes.append(ids.count); return [] }
        // Unique eleven-character ids that the shared book cannot know.
        let prefix = String(UUID().uuidString.prefix(7))
        let ids = (0..<120).map { prefix + String(format: "%04d", $0) }
        healer.heal(ids)
        await healer.wait()
        XCTAssertEqual(calls.sizes, [50, 50, 20])
        healer.heal(ids)
        await healer.wait()
        XCTAssertEqual(calls.sizes, [50, 50, 20])
        UserDefaults.standard.set(true, forKey: "phone.offline")
        healer.heal([prefix + "9999"])
        await healer.wait()
        XCTAssertEqual(calls.sizes, [50, 50, 20])
    }
}
