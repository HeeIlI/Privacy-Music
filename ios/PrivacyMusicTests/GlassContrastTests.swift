import SwiftUI
import XCTest
@testable import PrivacyMusic

/// F16-G: glass must not cost legibility. Every theme is checked at its brightest and darkest backdrop points,
/// with and without the glass plate over them.
final class GlassContrastTests: XCTestCase {
    /// Text, secondary text and the accent read on every theme at every corner of the two sliders.
    func testEveryThemeReadsAtEverySetting() {
        for theme in PhoneTheme.all {
            for s in [-1.0, 0, 1] {
                for c in [-1.0, 0, 1] {
                    let t = theme.tuned(saturation: s, contrast: c)
                    let at = "\(theme.id) \(s) \(c)"
                    XCTAssertGreaterThanOrEqual(t.worstContrast(t.text), 4.5, at)
                    XCTAssertGreaterThanOrEqual(t.worstContrast(t.sub), 4.5, at)
                    XCTAssertGreaterThanOrEqual(PhoneContrast.ratio(Color(rgb: t.accent), Color(rgb: t.onAccent)), 4.5, at)
                }
            }
        }
    }
}
