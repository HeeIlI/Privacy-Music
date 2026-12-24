import SwiftUI
import CoreImage

/// The picture to share, 288 × 360 pt (1080 × 1350 px). ImageRenderer draws once and cannot draw glass materials,
/// so the panel's glass is the photo blurred beforehand.
struct BondShareCard: View {
    struct Parts {
        var nick = true
        var figures = true
        var song = false
    }

    let artistName: String
    let nick: String
    let bond: ArtistBond
    let photo: UIImage?
    let blurred: UIImage?
    /// The latest month this artist was first in, if any.
    let topMonth: Int?
    let songTitle: String?
    let tint: Color
    var parts = Parts()

    static let size = CGSize(width: 288, height: 360)
    private static let panelHeight: CGFloat = 150

    var body: some View {
        ZStack(alignment: .bottom) {
            picture(photo)
            LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: UnitPoint(x: 0.5, y: 0.4), endPoint: .bottom)
            picture(blurred ?? photo)
                .mask(alignment: .bottom) { shape.frame(height: Self.panelHeight).padding(12) }
            panel
                .frame(height: Self.panelHeight)
                .background(Color.white.opacity(0.12), in: shape)
                .overlay { shape.strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5) }
                .padding(12)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(.white)
        .dynamicTypeSize(.large)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    private func picture(_ image: UIImage?) -> some View {
        Color.clear
            .frame(width: Self.size.width, height: Self.size.height)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { LinearGradient(colors: [tint, .black], startPoint: .top, endPoint: .bottom) }
            }
            .clipped()
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 6) { // optical: the panel's lines
            HStack(spacing: 6) {
                BondRing(ring: bond.ring, progress: bond.progress, size: 20, line: 2, tone: .white)
                Text(bond.ring.title ?? T("Перше кільце")).font(.caption)
            }
            Text(verbatim: artistName).font(.system(size: 26, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            HStack(alignment: .top, spacing: PD.tight) {
                if parts.figures {
                    column(T("{0} год", bond.hoursHeard), T("разом"))
                    column("\(bond.plays)", Bonds.timesLabel(bond.plays))
                }
                if parts.song, let songTitle {
                    column(songTitle, T("Пісня №1"))
                } else if let topMonth {
                    column(T("№1"), Bonds.inMonth(topMonth))
                }
            }
            Spacer(minLength: 0)
            HStack {
                if parts.nick { Text(verbatim: nick).lineLimit(1) }
                Spacer()
                Text(verbatim: "Privacy Music")
            }
            .font(.caption2).opacity(0.7)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    private func column(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: value).font(.system(size: 18, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption2).opacity(0.75).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func blur(_ image: UIImage) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let input = CIImage(image: image) else { return nil }
            let radius = max(input.extent.width, input.extent.height) / 24
            let filter = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: input.clampedToExtent(),
                                                                      kCIInputRadiusKey: radius])
            guard let output = filter?.outputImage?.cropped(to: input.extent),
                  let cg = CIContext().createCGImage(output, from: input.extent) else { return nil }
            return UIImage(cgImage: cg, scale: 1, orientation: image.imageOrientation)
        }.value
    }
}

struct BondShareSheet: View {
    let artist: TasteArtist
    let bond: ArtistBond
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var profiles = ProfileStore.shared
    @ObservedObject private var store = ArtistBondStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var parts = BondShareCard.Parts()
    @State private var photo: UIImage?
    @State private var blurred: UIImage?
    @State private var image: Image?

    private var card: BondShareCard {
        let nick = ProfileCard.load(from: PhoneProfile.directory(for: profiles.active)).nick ?? profiles.currentName
        return BondShareCard(artistName: artist.shownName, nick: nick, bond: bond, photo: photo, blurred: blurred,
                             topMonth: store.months.first { $0.key == bond.key }?.month,
                             songTitle: bond.topSongID.flatMap { music.songs[$0]?.title }, tint: palette.tint, parts: parts)
    }

    private var renderKey: String { "\(parts.nick)\(parts.figures)\(parts.song)\(photo != nil)\(blurred != nil)" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PD.gap + 6) {
                    card.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 30, y: 22)
                    VStack(spacing: 0) {
                        toggle(T("Нік"), $parts.nick)
                        PhoneDivider()
                        toggle(T("Години й рази"), $parts.figures)
                        PhoneDivider()
                        toggle(T("Пісня №1"), $parts.song)
                    }
                    .background(PhoneCardFill(radius: PD.heroRadius))
                    if let image {
                        ShareLink(item: image, preview: SharePreview(artist.shownName, image: image)) {
                            Label(T("Поділитися"), systemImage: "square.and.arrow.up").font(.body.weight(.semibold))
                                .foregroundStyle(palette.base)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color.primary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(PD.margin)
            }
            .background { PhoneBackdrop() }
            .navigationTitle(T("Картка")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
        }
        .presentationDetents([.large])
        .task {
            guard let picture = await Bonds.picture(artist, side: 1080) else { return }
            photo = picture
            blurred = await BondShareCard.blur(picture)
        }
        .task(id: renderKey) {
            let renderer = ImageRenderer(content: card)
            renderer.scale = 3.75
            image = renderer.uiImage.map { Image(uiImage: $0) }
        }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).tint(palette.tint).padding(.horizontal, 16).frame(minHeight: 50)
    }
}
