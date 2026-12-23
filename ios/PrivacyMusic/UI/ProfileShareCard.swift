import SwiftUI

/// A profile picture for friends, 360 × 450 pt (1080 × 1350 px). Made on the phone; it leaves only through the
/// share sheet the person opens. ImageRenderer draws once, so every picture is passed in already loaded.
struct ProfileShareCard: View {
    struct Parts {
        var bio = true
        var figures = true
        var artist = true
        var song = true
    }

    let name: String
    let bio: String?
    /// The nick's colour, already checked against `base`.
    let nickColor: Color
    let tint: Color
    let base: Color
    let card: Color
    let dark: Bool
    let banner: UIImage?
    let avatar: UIImage?
    let month: StatsView.Calc?
    let artistPicture: UIImage?
    let songPicture: UIImage?
    var parts = Parts()

    /// One grid for the whole card: 20 pt at the sides, the tiles and the rows' card share both edges.
    var body: some View {
        VStack(spacing: 0) {
            // The picture dissolves into the card's own background, so no edge shows under it.
            cover
                .frame(width: 360, height: 120)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.3),
                                             .init(color: .black.opacity(0.8), location: 0.55),
                                             .init(color: .black.opacity(0.4), location: 0.75),
                                             .init(color: .black.opacity(0.1), location: 0.9),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            portrait.padding(.top, -44)
            Text(verbatim: name).font(.title2.bold()).foregroundStyle(nickColor)
                .lineLimit(1).minimumScaleFactor(0.6).padding(.top, PD.tight)
                .padding(.horizontal, PD.margin)
            if parts.bio, let bio {
                Text(verbatim: bio).font(.subheadline).opacity(0.75).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.top, 2).padding(.horizontal, PD.margin)
            }
            if let month, month.streams > 0 {
                if parts.figures {
                    HStack(spacing: PD.tight) {
                        figure("\(month.minutes)", T("Хвилин музики"))
                        figure("\(month.streams)", T("Прослуховувань"))
                        figure("\(month.streak)", streakLabel(month.streak))
                    }
                    .padding(.top, PD.gap)
                    .padding(.horizontal, PD.margin)
                }
                tops(month)
            }
            Spacer(minLength: PD.gap)
            Text(verbatim: "Privacy Music").font(.footnote.bold()).opacity(0.7).frame(height: 16)
                .padding(.bottom, PD.margin)
        }
        .multilineTextAlignment(.center)
        .frame(width: 360, height: 450)
        .foregroundStyle(dark ? Color.white : Color.black)
        .background {
            base.overlay(LinearGradient(colors: [tint.opacity(0.25), .clear], startPoint: .bottom, endPoint: .center))
        }
        .dynamicTypeSize(.large)
    }

    /// The first artist and the first song, as rows of one card like the lists of the profile.
    @ViewBuilder private func tops(_ month: StatsView.Calc) -> some View {
        let artist = parts.artist ? month.artists.first : nil
        let song = parts.song ? month.songs.first : nil
        if artist != nil || song != nil {
            VStack(spacing: 0) {
                if let artist {
                    line(T("Топ виконавець"), artist.0, artistPicture, round: true)
                }
                if artist != nil && song != nil {
                    Rectangle().fill((dark ? Color.white : Color.black).opacity(0.1)).frame(height: 0.5)
                        .padding(.leading, PD.gap * 2 + 36)
                }
                if let song {
                    line(T("Топ пісня"), song.0.title, songPicture, round: false)
                }
            }
            .background(card, in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
            .padding(.top, PD.gap)
            .padding(.horizontal, PD.margin)
        }
    }

    @ViewBuilder private var cover: some View {
        if let banner {
            Image(uiImage: banner).resizable().scaledToFill()
        } else {
            LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var portrait: some View {
        // Opaque under the tint, so a banner never shows through an empty portrait.
        Circle().fill(base).overlay(Circle().fill(tint.opacity(0.35))).frame(width: 80, height: 80)
            .overlay {
                if let avatar { Image(uiImage: avatar).resizable().scaledToFill() }
                else { Image(systemName: "person.fill").font(.system(size: 36)) }
            }
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(base, lineWidth: 3) }
    }

    private func figure(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption2).opacity(0.7).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: 60)
        .background(card, in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
    }

    private func line(_ title: String, _ value: String, _ picture: UIImage?, round: Bool) -> some View {
        HStack(spacing: PD.gap) {
            Group {
                if let picture { Image(uiImage: picture).resizable().scaledToFill() }
                else { card }
            }
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: round ? 18 : PD.rowArtRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).opacity(0.7).lineLimit(1)
                Text(verbatim: value).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PD.gap)
        .frame(height: 52)
    }
}
