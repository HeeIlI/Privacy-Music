import SwiftUI
import XCTest
@testable import PrivacyMusic

/// IC: the three icon sets of Settings.
final class SettingsIconStyleTests: XCTestCase {
    private typealias RGB = (Double, Double, Double)

    private func rgb(_ value: UInt32) -> RGB {
        (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }

    private func mix(_ a: RGB, _ b: RGB, _ share: Double) -> RGB {
        (a.0 + (b.0 - a.0) * share, a.1 + (b.1 - a.1) * share, a.2 + (b.2 - a.2) * share)
    }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        func light(_ c: RGB) -> Double {
            func channel(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.0) + 0.7152 * channel(c.1) + 0.0722 * channel(c.2)
        }
        let x = light(a), y = light(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testTheChoiceIsStoredAndDefaultsToTheThemeTone() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        XCTAssertNil(SettingsIconStyle(rawValue: defaults.string(forKey: SettingsIconStyle.key) ?? ""))
        XCTAssertEqual(SettingsIconStyle.allCases.map(\.rawValue), ["theme", "vivid", "glass"])
        defaults.set(SettingsIconStyle.glass.rawValue, forKey: SettingsIconStyle.key)
        XCTAssertEqual(SettingsIconStyle(rawValue: defaults.string(forKey: SettingsIconStyle.key) ?? ""), .glass)
    }

    func testEverySectionHasItsOwnColour() {
        XCTAssertEqual(Set(PhoneGlyph.allCases.map { $0.hueRGB.top }).count, PhoneGlyph.allCases.count)
    }

    /// The glyph over the middle of its glass, over the theme's card. 2.8, not 3: the approved light yellow is 2.9.
    func testGlassGlyphsReadInEveryTheme() {
        for theme in PhoneTheme.all {
            let card = mix(rgb(theme.bg), rgb(theme.glass), theme.glassAlpha)
            for glyph in PhoneGlyph.allCases {
                let middle = mix(rgb(glyph.hueRGB.top), rgb(glyph.hueRGB.bottom), 0.5)
                let tile = mix(card, middle, theme.dark ? 0.23 : 0.18)
                XCTAssertGreaterThanOrEqual(contrast(rgb(glyph.glassGlyph(dark: theme.dark)), tile), 2.8,
                                            "\(theme.id) \(glyph.rawValue)")
            }
        }
    }

    /// White on the approved solid tiles. The lightest one (yellow) is about 2.1: the row's title names the section.
    func testVividGlyphsStayVisible() {
        for glyph in PhoneGlyph.allCases {
            let middle = mix(rgb(glyph.hueRGB.top), rgb(glyph.hueRGB.bottom), 0.5)
            XCTAssertGreaterThanOrEqual(contrast((1, 1, 1), middle), 2.0, glyph.rawValue)
        }
    }
}
