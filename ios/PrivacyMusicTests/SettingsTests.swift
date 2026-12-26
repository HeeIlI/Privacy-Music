import SwiftUI
import XCTest
@testable import PrivacyMusic

final class SettingsTests: XCTestCase {
    /// Every icon parses into a drawing that stays on its 24-pt grid.
    func testGlyphsStayOnTheirGrid() {
        for glyph in PhoneGlyph.allCases {
            let box = SVGPath.path(glyph.data).boundingRect
            XCTAssertGreaterThan(max(box.width, box.height), 8, glyph.rawValue)
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).insetBy(dx: -0.01, dy: -0.01).contains(box),
                          "\(glyph.rawValue): \(box)")
        }
    }

    func testCompactNumbersAndArcsAreRead() {
        let box = SVGPath.path("M10 10c0 .5.5.8.9.5l4-3").boundingRect
        XCTAssertEqual(box.maxX, 14.9, accuracy: 0.01)
        let arc = SVGPath.path("M2 12a10 10 0 0 1 20 0").boundingRect
        XCTAssertEqual(arc.minY, 2, accuracy: 0.05)
        XCTAssertEqual(arc.width, 20, accuracy: 0.05)
    }

    @MainActor func testEveryGroupOfSettingsIsListedOnce() {
        XCTAssertEqual(SettingsPage.allCases, [.sound, .playback, .mix, .lyrics, .appearance, .language, .offline,
                                               .recommendations, .computer, .privacy, .about])
    }

    @MainActor func testSearchFindsTheScreenThatHoldsASetting() {
        let saved = UserDefaults.standard.string(forKey: I18n.defaultsKey)
        UserDefaults.standard.set("uk", forKey: I18n.defaultsKey)
        defer { UserDefaults.standard.set(saved, forKey: I18n.defaultsKey) }
        XCTAssertTrue(SettingsIndex.search("кеш").contains(.offline))
        XCTAssertTrue(SettingsIndex.search("таймер").contains(.playback))
        XCTAssertTrue(SettingsIndex.search("тем").contains(.appearance))
        XCTAssertTrue(SettingsIndex.search("стартова").contains(.appearance))
        XCTAssertTrue(SettingsIndex.search("приватн").contains(.privacy))
        XCTAssertTrue(SettingsIndex.search("  ").isEmpty)
    }
}
