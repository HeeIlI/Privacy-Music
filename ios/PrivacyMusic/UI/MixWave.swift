import SwiftUI

/// One song's waveform in three layers of real loudness: its lows show at the rim, its highs at the core.
struct MixWave: View {
    /// One column per `pitch` points; every value 0…1 is a share of half the lane's height.
    struct Column: Equatable {
        var outer: Float = 0
        var middle: Float = 0
        var core: Float = 0

        /// Three nested layers of one column. The height is the loudest band's; how deep the two inner layers
        /// reach follows the share of the middle and the high band, so all three colours can be read whatever
        /// the song is made of: a bass-heavy moment has a wide outer rim, a bright one a thick core.
        static func layered(low: Float, mid: Float, high: Float) -> Column {
            let top = min(1, max(low, mid, high))
            guard top > 0 else { return Column() }
            let sum = low + mid + high
            return Column(outer: top, middle: top * (0.45 + 0.35 * (mid + high) / sum),
                          core: top * (0.2 + 0.45 * high / sum))
        }
    }

    let columns: [Column]
    static let pitch: CGFloat = 1.5
    private static let layers: [(KeyPath<Column, Float>, Color)] = [
        (\.outer, Color(rgb: 0x2F7177)), (\.middle, Color(rgb: 0xC46F33)), (\.core, Color(rgb: 0xF1E4D2)),
    ]

    static func count(width: CGFloat) -> Int { max(0, Int(width / pitch)) + 1 }

    var body: some View {
        Canvas { context, size in
            guard columns.count > 1 else { return }
            let middle = size.height / 2
            for (value, color) in Self.layers {
                let top = columns.enumerated().map { i, column in
                    CGPoint(x: CGFloat(i) * Self.pitch, y: middle - CGFloat(column[keyPath: value]) * middle)
                }
                var path = Path()
                path.addLines(top + top.reversed().map { CGPoint(x: $0.x, y: 2 * middle - $0.y) })
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}
