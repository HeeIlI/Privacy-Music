import CoreImage
import SwiftUI

/// Stands where the YouTube Music shelves will be until they are asked for: a row of tiles with blurred covers under
/// one button. The covers are only those already on the phone, nothing is fetched for it.
struct HomeMixesTeaser: View {
    /// Cover addresses to choose from, the best first.
    let covers: [String]
    let show: () -> Void
    var palette = PhonePalette()
    @State private var pictures: [UIImage] = []
    /// Blurred once: the row is made anew every time it scrolls back into view.
    private static var prepared: (covers: [String], pictures: [UIImage])?
    private static let count = 3

    /// The same tile as a cover on the other shelves.
    private var side: CGFloat { palette.dense ? 132 : 166 }

    var body: some View {
        // Wider than the screen on purpose, without widening the page: the third tile peeks in.
        Color.clear
            .frame(maxWidth: .infinity).frame(height: side)
            .overlay(alignment: .leading) {
                HStack(spacing: 14) {
                    ForEach(0..<Self.count, id: \.self) { tile($0) }
                }
                .padding(.leading, PD.margin)
                .fixedSize()
                .accessibilityHidden(true)
            }
            .clipped()
            .overlay {
                Button(action: show) {
                    Text(T("Показати")).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 24).frame(minHeight: PD.hit)
                        .phoneGlass(radius: PD.hit / 2, interactive: true)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .task(id: covers) { await prepare() }
    }

    private func tile(_ index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous)
        return Group {
            if pictures.indices.contains(index) {
                Image(uiImage: pictures[index]).resizable().scaledToFill()
            } else {
                palette.card
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
    }

    private func prepare() async {
        if let ready = Self.prepared, ready.covers == covers { pictures = ready.pictures; return }
        let wanted = covers
        let limit = Self.count
        let made = await Task.detached(priority: .utility) { Self.blurred(wanted, limit: limit) }.value
        guard !Task.isCancelled else { return }
        pictures = made
        // Nothing on the phone yet is not kept: the next appearance looks again.
        if !made.isEmpty { Self.prepared = (wanted, made) }
    }

    private nonisolated static func blurred(_ addresses: [String], limit: Int) -> [UIImage] {
        let context = CIContext()
        var result: [UIImage] = []
        for address in addresses where result.count < limit {
            // The sizes the shelves, the downloads and the lists keep.
            let sizes = [YTParser.resize(address, 400), YTParser.resize(address, 544), address,
                         YTParser.resize(address, 192)]
            guard let file = sizes.lazy.compactMap({ ImageCache.cached($0) }).first,
                  let source = CIImage(contentsOf: file), source.extent.width > 0 else { continue }
            let scale = 96 / source.extent.width
            let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let soft = small.clampedToExtent().applyingGaussianBlur(sigma: 12).cropped(to: small.extent)
            if let image = context.createCGImage(soft, from: small.extent) { result.append(UIImage(cgImage: image)) }
        }
        return result
    }
}
