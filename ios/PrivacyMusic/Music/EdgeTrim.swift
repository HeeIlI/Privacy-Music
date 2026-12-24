import CoreGraphics

/// Finds flat bars baked into a picture (black bars of a video frame, white sides of a wide header) and cuts them.
/// Deliberately timid: a real dark, white or framed cover stays as it is (VT, AH7).
enum EdgeTrim {
    /// Side of the grey copy that is measured.
    static let probe = 64
    private static let flat = 0.03, sameColour = 0.04, minBar = 3, content = 0.08, imbalance = 1.6, black = 0.07

    static func trimmed(_ image: CGImage) -> CGImage? {
        guard image.width >= probe, image.height >= probe, let pixels = grey(image) else { return nil }
        let rows = (0..<probe).map { y in (0..<probe).map { pixels[y * probe + $0] } }
        let columns = (0..<probe).map { x in (0..<probe).map { pixels[$0 * probe + x] } }
        let vertical = bars(rows), horizontal = bars(columns)
        // Bars all around are a frame the artist drew.
        if (vertical == nil) == (horizontal == nil) { return nil }
        let top = vertical?.0 ?? 0, bottom = vertical?.1 ?? 0, left = horizontal?.0 ?? 0, right = horizontal?.1 ?? 0
        let inner = (top..<(probe - bottom)).flatMap { y in (left..<(probe - right)).map { pixels[y * probe + $0] } }
        guard deviation(inner) > content else { return nil }
        let sx = Double(image.width) / Double(probe), sy = Double(image.height) / Double(probe)
        let x = (Double(left) * sx).rounded(.up), y = (Double(top) * sy).rounded(.up)
        let width = Double(image.width) - x - (Double(right) * sx).rounded(.up)
        let height = Double(image.height) - y - (Double(bottom) * sy).rounded(.up)
        return image.cropping(to: CGRect(x: x, y: y, width: width, height: height))
    }

    /// The black strip a clip's frame has at its top or bottom, each judged on its own (IMG_1025). Only for wide
    /// video frames: on a square cover a dark side may be the artist's.
    static func withoutBlackStrips(_ image: CGImage) -> CGImage {
        guard image.width >= probe, image.height >= probe, let pixels = grey(image) else { return image }
        let rows = (0..<probe).map { y in (0..<probe).map { pixels[y * probe + $0] } }
        func strip(_ lines: [[Double]]) -> Int {
            let count = lines.prefix(probe / 4).prefix { mean($0) < black && deviation($0) < flat }.count
            // Black all the way to the limit is a dark scene, not a strip.
            return count >= minBar && count < probe / 4 ? count : 0
        }
        let top = strip(rows), bottom = strip(rows.reversed())
        guard top + bottom > 0, deviation(Array(pixels[(top * probe)..<((probe - bottom) * probe)])) > content
        else { return image }
        let scale = Double(image.height) / Double(probe)
        let y = (Double(top) * scale).rounded(.up)
        let height = Double(image.height) - y - (Double(bottom) * scale).rounded(.up)
        return image.cropping(to: CGRect(x: 0, y: y, width: Double(image.width), height: height)) ?? image
    }

    /// Flat lines counted from both ends, when both sides have a bar of a similar width.
    private static func bars(_ lines: [[Double]]) -> (Int, Int)? {
        func run(_ lines: [[Double]]) -> Int {
            guard let edge = lines.first.map(mean) else { return 0 }
            return lines.prefix(probe / 2).prefix { deviation($0) < flat && abs(mean($0) - edge) < sameColour }.count
        }
        let first = run(lines), last = run(lines.reversed())
        guard first >= minBar, last >= minBar, first < probe / 2, last < probe / 2,
              Double(max(first, last)) <= Double(min(first, last)) * imbalance else { return nil }
        return (first, last)
    }

    private static func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(max(1, values.count)) }

    private static func deviation(_ values: [Double]) -> Double {
        let middle = mean(values)
        return (values.reduce(0) { $0 + ($1 - middle) * ($1 - middle) } / Double(max(1, values.count))).squareRoot()
    }

    /// Brightness 0...1, row 0 at the top.
    private static func grey(_ image: CGImage) -> [Double]? {
        var bytes = [UInt8](repeating: 0, count: probe * probe)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: probe, height: probe, bitsPerComponent: 8,
                                          bytesPerRow: probe, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: probe, height: probe))
            return true
        }
        guard drawn else { return nil }
        return bytes.map { Double($0) / 255 }
    }
}
