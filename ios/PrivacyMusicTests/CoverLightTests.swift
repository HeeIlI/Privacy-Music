import XCTest
@testable import PrivacyMusic

final class CoverLightTests: XCTestCase {
    private func pixels(_ colour: (Int, Int) -> (Int, Int, Int)) -> [UInt8] {
        var result: [UInt8] = []
        for y in 0..<48 {
            for x in 0..<48 {
                let (r, g, b) = colour(x, y)
                result += [UInt8(r), UInt8(g), UInt8(b)]
            }
        }
        return result
    }

    private func channels(_ rgb: UInt32) -> [Double] {
        [Double((rgb >> 16) & 255) / 255, Double((rgb >> 8) & 255) / 255, Double(rgb & 255) / 255]
    }

    private func luminance(_ c: [Double]) -> Double {
        let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }

    private func hue(_ rgb: UInt32) -> Double {
        let c = channels(rgb)
        let top = c.max()!, span = top - c.min()!
        guard span > 0 else { return 0 }
        let sector: Double
        if top == c[0] { sector = (c[1] - c[2]) / span } else if top == c[1] { sector = (c[2] - c[0]) / span + 2 }
        else { sector = (c[0] - c[1]) / span + 4 }
        return (sector * 60 + 360).truncatingRemainder(dividingBy: 360)
    }

    func testAGreyCoverGivesSoftGreys() {
        let glows = CoverColors.glows(pixels: pixels { x, y in let v = (x + y) * 2; return (v, v, v) })
        XCTAssertEqual(glows.count, 4)
        XCTAssertTrue(glows.allSatisfy { $0.alpha == 0.08 })
    }

    func testTwoColoursStayTwo() {
        let glows = CoverColors.glows(pixels: pixels { _, y in y < 24 ? (90, 150, 200) : (200, 160, 90) })
        let apart = abs(hue(glows[0].color) - hue(glows[2].color))
        XCTAssertGreaterThan(min(apart, 360 - apart), 60)
    }

    func testTheSameCoverGivesTheSameLights() {
        let cover = pixels { x, y in (x * 5, y * 5, 120) }
        XCTAssertEqual(CoverColors.glows(pixels: cover), CoverColors.glows(pixels: cover))
    }

    /// White text over the tinted mini-player, in the darkest and the lightest dark theme.
    func testMiniPlayerTextStaysReadable() throws {
        let backs = PhoneTheme.all.filter(\.dark).map(\.bg).sorted { luminance(channels($0)) < luminance(channels($1)) }
        let ends = [try XCTUnwrap(backs.first), try XCTUnwrap(backs.last)]
        for colour in [(220, 30, 30), (30, 60, 220), (240, 220, 30), (30, 180, 60), (255, 255, 255), (0, 0, 0)] {
            let tint = channels(CoverColors.tint(CoverColors.glows(pixels: pixels { _, _ in colour })))
            for back in ends {
                let mixed = zip(tint, channels(back)).map { $0 * 0.38 + $1 * 0.62 }
                XCTAssertGreaterThanOrEqual(1.05 / (luminance(mixed) + 0.05), 4.5, "\(colour) on \(back)")
            }
        }
    }

    func testTheThemesAreUntouched() {
        XCTAssertEqual(PhoneTheme.all.count, 20)
    }
}
