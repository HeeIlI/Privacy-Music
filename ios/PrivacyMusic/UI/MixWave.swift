import SwiftUI

/// One song's waveform in three layers of real loudness: the whole of it, its bass and its middle.
struct MixWave: View {
    /// One column per `pitch` points; every value 0…1 is a share of half the lane's height.
    struct Column: Equatable {
        var outer: Float = 0
        var middle: Float = 0
        var core: Float = 0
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
