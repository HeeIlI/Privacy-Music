import SwiftUI

/// Our own picture for a cover that cannot be had: a colour of its own with a soft light, no symbols and no text.
struct PhoneArtFallback: View {
    let color: Color

    init(color: Color) { self.color = color }

    init(seed: String) {
        let hash = seed.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 360 }
        color = Color(hue: Double(hash) / 360, saturation: 0.45, brightness: 0.55)
    }

    var body: some View {
        ZStack {
            color
            EllipticalGradient(colors: [.white.opacity(0.30), .clear], center: .topLeading)
            EllipticalGradient(colors: [.black.opacity(0.35), .clear], center: .bottomTrailing)
        }
    }
}
