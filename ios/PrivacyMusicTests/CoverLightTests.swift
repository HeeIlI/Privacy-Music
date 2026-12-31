import UIKit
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

    /// The colours go with the song: the last ones stay while a cover is read, and go when there is none.
    @MainActor
    func testTheLightsFollowTheSong() async throws {
        let defaults = UserDefaults.standard
        let before = defaults.object(forKey: "phone.ambient")
        defaults.set(true, forKey: "phone.ambient")
        defer { defaults.set(before, forKey: "phone.ambient") }
        try FileManager.default.createDirectory(at: Storage.covers, withIntermediateDirectories: true)
        var files: [URL] = []
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        func song(_ colour: UIColor?) throws -> Track {
            let id = "light-" + UUID().uuidString
            if let colour {
                let picture = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
                    colour.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
                }
                let file = Storage.covers.appendingPathComponent("\(id).jpg")
                try XCTUnwrap(picture.jpegData(compressionQuality: 1)).write(to: file)
                files.append(file)
            }
            return Track(id: id, title: id, artist: nil, album: nil, duration: 1, fileName: "\(id).m4a",
                         hasCover: colour != nil, addedAt: Date())
        }
        func shows(_ key: String) async throws {
            for _ in 0..<100 where CoverLight.shared.key != key { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertEqual(CoverLight.shared.key, key)
        }
        func follow(_ track: Track) { CoverLight.shared.follow(track, base: 0, dark: true) }
        let red = try song(.red), blue = try song(.blue), bare = try song(nil)

        follow(red)
        try await shows(red.id)
        XCTAssertNotNil(CoverLight.shared.ground)
        let first = CoverLight.shared.glows
        follow(blue)
        // Still the last song's while the new cover is on its way.
        XCTAssertEqual(CoverLight.shared.glows, first)
        try await shows(blue.id)
        XCTAssertNotEqual(CoverLight.shared.glows, first)
        follow(bare)
        try await shows("")
        XCTAssertTrue(CoverLight.shared.glows.isEmpty)
        XCTAssertNil(CoverLight.shared.ground)
        // A cover that should be there and cannot be read.
        follow(red)
        try await shows(red.id)
        var broken = try song(nil)
        broken.hasCover = true
        follow(broken)
        try await shows("")
        // Skipped past within the wait: the colours of the song left behind do not arrive.
        follow(red)
        follow(bare)
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertEqual(CoverLight.shared.key, "")
    }

    private func rgb(_ ground: [UInt8], x: Int, y: Int) -> UInt32 {
        let at = (y * 48 + x) * 3
        return UInt32(ground[at]) << 16 | UInt32(ground[at + 1]) << 8 | UInt32(ground[at + 2])
    }

    private func colours(_ ground: [UInt8]) -> [UInt32] {
        (0..<48).flatMap { y in (0..<48).map { x in rgb(ground, x: x, y: y) } }
    }

    /// OKLab lightness.
    private func lightness(_ colour: UInt32) -> Double {
        let c = channels(colour).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let l: Double = cbrt(0.4122214708 * c[0] + 0.5363325363 * c[1] + 0.0514459929 * c[2])
        let m: Double = cbrt(0.2119034982 * c[0] + 0.6806995451 * c[1] + 0.1073969566 * c[2])
        let s: Double = cbrt(0.0883024619 * c[0] + 0.2817188376 * c[1] + 0.6299787005 * c[2])
        return 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    }

    func testAWhiteCoverLeavesWhiteTextReadable() {
        let ground = CoverColors.ground(pixels: pixels { _, _ in (255, 255, 255) }, base: 0x1B060E)
        XCTAssertEqual(ground.count, 48 * 48 * 3)
        for colour in colours(ground) {
            XCTAssertLessThanOrEqual(lightness(colour), 0.42)
            XCTAssertGreaterThanOrEqual(1.05 / (luminance(channels(colour)) + 0.05), 4.5)
        }
    }

    func testABlackCoverIsDarkButNotAHole() {
        for colour in colours(CoverColors.ground(pixels: pixels { _, _ in (0, 0, 0) }, base: 0)) {
            XCTAssertGreaterThanOrEqual(lightness(colour), 0.04)
            XCTAssertLessThanOrEqual(lightness(colour), 0.08)
        }
    }

    func testTheGroundKeepsTheCoversColoursInPlace() {
        let ground = CoverColors.ground(pixels: pixels { _, y in y < 24 ? (220, 30, 30) : (30, 60, 220) }, base: 0)
        let apart = abs(hue(rgb(ground, x: 24, y: 0)) - hue(rgb(ground, x: 24, y: 47)))
        XCTAssertGreaterThan(min(apart, 360 - apart), 60)
    }

    func testTheSameCoverGivesTheSameGround() {
        let cover = pixels { x, y in (x * 5, y * 5, 120) }
        XCTAssertEqual(CoverColors.ground(pixels: cover, base: 0x1B060E),
                       CoverColors.ground(pixels: cover, base: 0x1B060E))
    }

    func testALightThemeGetsALightGround() {
        let black = pixels { _, _ in (0, 0, 0) }
        for colour in colours(CoverColors.ground(pixels: black, base: PhoneTheme.day.bg, dark: false)) {
            XCTAssertGreaterThanOrEqual(lightness(colour), 0.80)
        }
    }

    func testTheThemesAreUntouched() {
        XCTAssertEqual(PhoneTheme.all.count, 20)
    }
}
