import XCTest
@testable import PrivacyMusic

final class PhoneDesignTests: XCTestCase {
    func testQueueRowsGetUniqueIDsAndRemovingAnotherSongKeepsThem() {
        XCTAssertEqual(PhoneQueueIDs.stable(["a", "b", "a"]), ["a#1", "b#1", "a#2"])
        XCTAssertEqual(PhoneQueueIDs.stable(["a", "a"]), ["a#1", "a#2"])
    }

    /// Text on a glass sheet stays readable even over pure white (dark theme) or pure black (light theme).
    func testSheetBackingKeepsTextReadable() {
        XCTAssertGreaterThanOrEqual(PhonePalette.backingOpacity, 0.8)
        for (base, behind, ink) in [([42.0, 30, 23], 255.0, 255.0), ([244.0, 238, 232], 0.0, 0.0)] {
            let surface = base.map { $0 * PhonePalette.backingOpacity + behind * (1 - PhonePalette.backingOpacity) }
            let secondary = surface.map { ink * 0.72 + $0 * 0.28 }
            XCTAssertGreaterThanOrEqual(ratio(secondary, surface), 4.5)
        }
    }

    private func ratio(_ a: [Double], _ b: [Double]) -> Double {
        func luminance(_ c: [Double]) -> Double {
            let linear = c.map { v -> Double in
                let s = v / 255
                return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
