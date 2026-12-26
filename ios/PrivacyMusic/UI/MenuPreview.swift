import SwiftUI

/// What a long press lifts (F32): an opaque card with the cover and the full name. Lifting the row or card
/// itself left it see-through, so its text lay over the neighbours.
struct MenuPreview: View {
    let artwork: String?
    var round = false
    let title: String
    var subtitle = ""
    /// The picture the row already shows, when the caller has it.
    var ready: UIImage? = nil
    var palette = PhonePalette()

    /// A preview is drawn once, so a picture that would load later leaves an empty square: take what a row
    /// has already put on the phone.
    private var picture: UIImage? {
        if let ready { return ready }
        guard let url = YTParser.resize(artwork, 120) else { return nil }
        return CoverMemory.now(url, key: url + "#square150", side: 150, memoryOnly: true)
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else {
                    RemoteImage(url: YTParser.resize(artwork, 200), round: round)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).lineLimit(2)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 280)
        .background {
            ZStack {
                palette.base
                Color.primary.opacity(0.06)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("menu.preview")
    }
}

extension View {
    /// The long-press menu of a song, with its card.
    func phoneSongMenu(_ song: Song) -> some View {
        contextMenu { SongMenu(song: song) } preview: {
            MenuPreview(artwork: song.thumbnail, title: song.title, subtitle: song.artistText)
        }
    }

    /// The long-press menu of an album, playlist, artist or song card.
    func phoneItemMenu(_ item: Item) -> some View {
        contextMenu { ItemMenu(item: item) } preview: {
            MenuPreview(artwork: item.thumbnail, round: item.isArtist, title: item.title, subtitle: item.subtitle)
        }
    }
}
