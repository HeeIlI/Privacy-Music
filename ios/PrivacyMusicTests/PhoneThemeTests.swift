import SwiftUI
import XCTest
@testable import PrivacyMusic

final class PhoneThemeTests: XCTestCase {
    func testTwentyThemesTenOfEachScheme() {
        let themes = PhoneTheme.all
        XCTAssertEqual(Set(themes.map(\.id)).count, 20)
        XCTAssertEqual(themes.filter(\.dark).count, 10)
        XCTAssertFalse(themes.contains { $0.name == $0.id })
    }

    /// The same numbers as the approved script (plans/theme-tune-v1.py), ±1 in an 8-bit channel.
    func testTuningMatchesTheScript() throws {
        struct Row: Decodable {
            let id: String
            let s: Double, c: Double
            let bg: String, text: String, sub: String, accent: String
            let glassAlpha: Double
        }
        let url = try XCTUnwrap(Bundle(for: PhoneThemeTests.self)
            .url(forResource: "theme-tune", withExtension: "json", subdirectory: "Fixtures"))
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: url))
        XCTAssertEqual(rows.count, 180)
        func near(_ rgb: UInt32, _ hex: String) -> Bool {
            let other = UInt32(hex.dropFirst(), radix: 16) ?? 0
            return [16, 8, 0].allSatisfy { abs(Int((rgb >> $0) & 255) - Int((other >> $0) & 255)) <= 1 }
        }
        for row in rows {
            let t = try XCTUnwrap(PhoneTheme.find(row.id)).tuned(saturation: row.s, contrast: row.c)
            let at = "\(row.id) \(row.s) \(row.c)"
            XCTAssertTrue(near(t.bg, row.bg), "bg " + at)
            XCTAssertTrue(near(t.text, row.text), "text " + at)
            XCTAssertTrue(near(t.sub, row.sub), "sub " + at)
            XCTAssertTrue(near(t.accent, row.accent), "accent " + at)
            XCTAssertEqual(t.glassAlpha, row.glassAlpha, accuracy: 0.002, at)
        }
    }

    func testAnOldChoiceBecomesTheNearestThemeOnce() {
        let name = "themes-migration"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("midnight", forKey: "phone.themeID")
        defaults.set(1, forKey: "phone.theme")
        PhoneThemeMigration.run(defaults)
        let moved = PhoneTheme.find(defaults.string(forKey: "phone.themeID") ?? "")
        XCTAssertEqual(moved?.dark, false)
        defaults.set("sapfir", forKey: "phone.themeID")
        PhoneThemeMigration.run(defaults)
        XCTAssertEqual(defaults.string(forKey: "phone.themeID"), "sapfir")
    }

    func testContrastRatio() {
        XCTAssertEqual(PhoneContrast.ratio(.white, .black), 21, accuracy: 0.1)
        XCTAssertEqual(PhoneContrast.ratio(.red, .red), 1, accuracy: 0.001)
    }
}
