import SwiftUI

/// A waveform's colour from the song's cover, muted (PLAN-ios-mix2 E1).
enum MixColor {
    static func wave(_ track: Track?) async -> Color? {
        guard let track else { return nil }
        var url = track.coverURL
        if url == nil, let thumbnail = track.thumbnail { url = await ImageCache.shared.load(thumbnail) }
        guard let url, let image = await CoverMemory.picture("mix#" + track.id, local: url, side: 48)?.cgImage else { return nil }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        // The most colourful of the colours that are neither near black nor near white.
        var best: (hue: Double, saturation: Double)?
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let (h, s, l) = hsl(Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255)
            if l >= 0.45, l <= 0.7, s > (best?.saturation ?? 0.15) { best = (h, s) }
        }
        guard let best else { return nil }
        return color(hue: best.hue, saturation: best.saturation * 0.55, lightness: 0.7).opacity(0.9)
    }

    static func hsl(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let high = max(r, g, b), low = min(r, g, b), span = high - low
        let light = (high + low) / 2
        guard span > 0.0001 else { return (0, 0, light) }
        let saturation = span / (1 - abs(2 * light - 1))
        var hue: Double
        if high == r { hue = (g - b) / span } else if high == g { hue = (b - r) / span + 2 } else { hue = (r - g) / span + 4 }
        hue /= 6
        return (hue < 0 ? hue + 1 : hue, min(1, saturation), light)
    }

    private static func color(hue: Double, saturation: Double, lightness: Double) -> Color {
        let value = lightness + saturation * min(lightness, 1 - lightness)
        let hsb = value > 0 ? 2 * (1 - lightness / value) : 0
        return Color(hue: hue, saturation: hsb, brightness: value)
    }
}
