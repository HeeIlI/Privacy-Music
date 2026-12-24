import SwiftUI

/// One song's waveform. The look is the only thing decided here: thin columns («Б»); a solid fill or
/// frequency colours can be put in without touching the editor.
struct MixWave: View {
    /// Height of every column, 0…1, evenly across the width.
    let heights: [Float]
    let color: Color
    static let pitch: CGFloat = 2.6
    static let column: CGFloat = 1.1

    static func count(width: CGFloat) -> Int { max(0, Int(width / pitch)) }

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let middle = size.height / 2
            for (i, height) in heights.enumerated() {
                let tall = max(1.2, CGFloat(height) * size.height)
                let x = CGFloat(i) * Self.pitch
                path.addRoundedRect(in: CGRect(x: x, y: middle - tall / 2, width: Self.column, height: tall),
                                    cornerSize: CGSize(width: 0.55, height: 0.55))
            }
            context.fill(path, with: .color(color))
        }
        .accessibilityHidden(true)
    }
}
