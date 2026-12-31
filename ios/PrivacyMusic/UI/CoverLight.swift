import ImageIO
import SwiftUI

/// Four soft lights in the colours of a cover, for the player and the mini-player. Pure: no UIKit, no I/O.
enum CoverColors {
    /// Top left, top right, bottom left, bottom right, placed like the lights of the themes.
    private static let places: [(x: Double, y: Double, rx: Double, ry: Double)] =
        [(0.1, -0.05, 1.0, 0.45), (0.95, 0.05, 0.9, 0.4), (0.0, 0.95, 0.9, 0.4), (1.0, 1.0, 0.9, 0.4)]

    private struct Lab {
        var l: Double
        var a: Double
        var b: Double
    }

    /// `pixels` are `side` × `side` RGB, row by row, three bytes each.
    static func glows(pixels: [UInt8], side: Int = 48) -> [PhoneGlow] {
        guard side > 1, pixels.count >= side * side * 3 else { return [] }
        let half = side / 2
        return places.indices.map { quadrant -> PhoneGlow in
            let left = quadrant % 2 == 0, top = quadrant < 2
            var sum = Lab(l: 0, a: 0, b: 0)
            var count = 0.0
            for y in (top ? 0 : half)..<(top ? half : side) {
                for x in (left ? 0 : half)..<(left ? half : side) {
                    let at = (y * side + x) * 3
                    let lab = oklab(Double(pixels[at]) / 255, Double(pixels[at + 1]) / 255, Double(pixels[at + 2]) / 255)
                    sum.l += lab.l
                    sum.a += lab.a
                    sum.b += lab.b
                    count += 1
                }
            }
            let mean = Lab(l: sum.l / count, a: sum.a / count, b: sum.b / count)
            let chroma = (mean.a * mean.a + mean.b * mean.b).squareRoot()
            // Dark and a little stronger in colour, so that it is a light behind the controls and not a picture.
            let more = max(1, min(1.75, 0.2 / max(chroma, 0.0001)))
            let soft = Lab(l: 0.30 + 0.30 * mean.l, a: mean.a * more, b: mean.b * more)
            let place = places[quadrant]
            return PhoneGlow(rgb(soft), chroma < 0.02 ? 0.08 : 0.22, x: place.x, y: place.y, rx: place.rx, ry: place.ry)
        }
    }

    /// The player's ground, `side` × `side` RGB in and out: the cover blurred, its lightness held where the theme's
    /// text reads, its colour a little stronger, and 15 % of the theme's `base`.
    static func ground(pixels: [UInt8], side: Int = 48, base: UInt32, dark: Bool = true) -> [UInt8] {
        guard side > 1, pixels.count >= side * side * 3 else { return [] }
        var values: [Double] = pixels.prefix(side * side * 3).map { Double($0) / 255 }
        for _ in 0..<3 {
            values = blurred(values, side: side, step: 1)
            values = blurred(values, side: side, step: side)
        }
        let under: [Double] = [Double((base >> 16) & 255), Double((base >> 8) & 255), Double(base & 255)]
        var result = [UInt8](repeating: 0, count: side * side * 3)
        for at in stride(from: 0, to: result.count, by: 3) {
            var lab = oklab(values[at], values[at + 1], values[at + 2])
            lab.l = dark ? min(lab.l * 0.55, 0.36) + 0.06 : 0.80 + 0.12 * lab.l
            lab.a *= 1.35
            lab.b *= 1.35
            let colour = rgb(lab)
            let channels: [Double] = [Double((colour >> 16) & 255), Double((colour >> 8) & 255), Double(colour & 255)]
            for channel in 0..<3 {
                let mixed: Double = channels[channel] * 0.85 + under[channel] * 0.15
                result[at + channel] = UInt8(min(255, max(0, mixed.rounded())))
            }
        }
        return result
    }

    /// One box blur of radius 6 along rows (`step` 1) or columns (`step` = `side`), the edge pixels repeated.
    private static func blurred(_ values: [Double], side: Int, step: Int) -> [Double] {
        let radius = 6
        let other = step == 1 ? side : 1
        var result = values
        for line in 0..<side {
            for channel in 0..<3 {
                let start = line * other
                var sum = 0.0
                for offset in -radius...radius {
                    sum += values[(start + min(side - 1, max(0, offset)) * step) * 3 + channel]
                }
                for i in 0..<side {
                    result[(start + i * step) * 3 + channel] = sum / Double(2 * radius + 1)
                    let enters = min(side - 1, i + radius + 1), leaves = max(0, i - radius)
                    sum += values[(start + enters * step) * 3 + channel] - values[(start + leaves * step) * 3 + channel]
                }
            }
        }
        return result
    }

    /// The mini-player's tint: between the top left and the bottom right light.
    static func tint(_ glows: [PhoneGlow]) -> UInt32 {
        guard let first = glows.first?.color, let last = glows.last?.color else { return 0 }
        return [16, 8, 0].reduce(UInt32(0)) { result, shift in
            result | ((((first >> shift) & 0xFF) + ((last >> shift) & 0xFF)) / 2) << shift
        }
    }

    private static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    private static func screen(_ c: Double) -> UInt32 {
        let value = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        return UInt32((min(1, max(0, value)) * 255).rounded())
    }

    private static func oklab(_ red: Double, _ green: Double, _ blue: Double) -> Lab {
        let r = linear(red), g = linear(green), b = linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return Lab(l: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                   a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                   b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func rgb(_ lab: Lab) -> UInt32 {
        let l = pow(lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b, 3)
        let m = pow(lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b, 3)
        let s = pow(lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b, 3)
        let r = screen(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)
        let g = screen(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)
        let b = screen(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        return r << 16 | g << 8 | b
    }
}

/// The lights of the playing song's cover, behind «Колір плеєра від обкладинки».
@MainActor final class CoverLight: ObservableObject {
    static let shared = CoverLight()
    /// The same setting as `PhonePalette.ambient`.
    private var enabled: Bool { UserDefaults.standard.object(forKey: "phone.ambient") as? Bool ?? true }
    @Published private(set) var glows: [PhoneGlow] = []
    /// The player's still background of the same cover.
    @Published private(set) var ground: UIImage?
    /// The cover shown, for the cross-fade.
    @Published private(set) var key = ""
    private var wanted = ""
    private var pending: Task<Void, Never>?
    private var cache: [String: Found] = [:]

    private struct Found {
        let glows: [PhoneGlow]
        let ground: UIImage?
    }

    /// `base` and `dark` are the theme on screen's: the ground is mixed with it.
    func follow(_ track: Track?, base: UInt32, dark: Bool) {
        // Off: nothing is read.
        guard enabled else { return }
        // "" is a song without a cover: the theme's own background.
        let next = LibraryTone.key(track) ?? ""
        let stamp = next.isEmpty ? "" : "\(next)|\(base)|\(dark)"
        guard stamp != wanted else { return }
        wanted = stamp
        pending?.cancel()
        // Until the new cover is read, the colours of the last one stay.
        pending = Task {
            // Not at the switch of the sound: nothing is read and nothing is redrawn until it is over.
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            var found = cache[stamp]
            if found == nil, !next.isEmpty, let track {
                found = await Task.detached(priority: .utility) {
                    await Self.read(track, base: base, dark: dark)
                }.value
            }
            guard !Task.isCancelled else { return }
            if let found {
                if cache.count >= 60 { cache.removeAll() }
                cache[stamp] = found
            } else {
                wanted = "" // a cover that did not load is asked for again the next time
            }
            // No cover, or it did not load: back to the plain background, not the light of another song.
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: 1.2)) {
                glows = found?.glows ?? []
                ground = found?.ground
                key = found == nil ? "" : next
            }
        }
    }

    private nonisolated static func read(_ track: Track, base: UInt32, dark: Bool) async -> Found? {
        var file = track.coverURL
        if file == nil, let thumbnail = track.thumbnail { file = await ImageCache.shared.load(thumbnail) }
        guard let file, let pixels = pixels(of: file) else { return nil }
        let ground = picture(CoverColors.ground(pixels: pixels, base: base, dark: dark), side: 48)
        return Found(glows: CoverColors.glows(pixels: pixels), ground: ground)
    }

    private nonisolated static func picture(_ rgb: [UInt8], side: Int) -> UIImage? {
        guard rgb.count == side * side * 3 else { return nil }
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for pixel in 0..<side * side {
            for channel in 0..<3 { bytes[pixel * 4 + channel] = rgb[pixel * 3 + channel] }
        }
        let image = bytes.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
        return image.map { UIImage(cgImage: $0) }
    }

    /// A 48 × 48 copy of the picture, RGB.
    private nonisolated static func pixels(of file: URL) -> [UInt8]? {
        let side = 48
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var rgb: [UInt8] = []
        rgb.reserveCapacity(side * side * 3)
        for start in stride(from: 0, to: bytes.count, by: 4) { rgb.append(contentsOf: bytes[start..<start + 3]) }
        return rgb
    }
}
