import SwiftUI
import XCTest
@testable import PrivacyMusic

final class PhoneThemeTests: XCTestCase {
    private func lab(_ rgb: UInt32) -> (Double, Double, Double) {
        func linear(_ v: UInt32) -> Double {
            let c = Double(v & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(rgb >> 16), g = linear(rgb >> 8), b = linear(rgb)
        func f(_ t: Double) -> Double { t > 0.008856 ? pow(t, 1.0 / 3) : 7.787 * t + 16.0 / 116 }
        let x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047)
        let y = f(0.2126 * r + 0.7152 * g + 0.0722 * b)
        let z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883)
        return (116 * y - 16, 500 * (x - y), 200 * (y - z))
    }

    private func distance(_ a: UInt32, _ b: UInt32) -> Double {
        let p = lab(a), q = lab(b)
        return sqrt(pow(p.0 - q.0, 2) + pow(p.1 - q.1, 2) + pow(p.2 - q.2, 2))
    }

    func testThemesAndAccentsAreTellableApartAndReadable() {
        let themes = PhoneTheme.all
        for (i, a) in themes.enumerated() {
            for b in themes.dropFirst(i + 1) {
                XCTAssertGreaterThanOrEqual(distance(a.dark, b.dark), 6.0, a.id + "/" + b.id)
                XCTAssertGreaterThanOrEqual(distance(a.light, b.light), 5.5, a.id + "/" + b.id)
            }
            XCTAssertNotNil(PhoneAccent.find(a.accent))
        }
        let accents = PhoneAccent.all
        for (i, a) in accents.enumerated() {
            for b in accents.dropFirst(i + 1) {
                XCTAssertGreaterThanOrEqual(distance(a.dark, b.dark), 10, a.id + "/" + b.id)
            }
            for theme in themes {
                XCTAssertGreaterThanOrEqual(PhoneContrast.ratio(Color(rgb: a.dark), Color(rgb: theme.dark)), 4.5, a.id + " " + theme.id)
                XCTAssertGreaterThanOrEqual(PhoneContrast.ratio(Color(rgb: a.light), Color(rgb: theme.light)), 4.5, a.id + " " + theme.id)
            }
        }
    }

    func testContrastRatio() {
        XCTAssertEqual(PhoneContrast.ratio(.white, .black), 21, accuracy: 0.1)
        XCTAssertEqual(PhoneContrast.ratio(.red, .red), 1, accuracy: 0.001)
    }
}
