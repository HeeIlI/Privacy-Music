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

    var body: some View {
        VStack(spacing: 0) {
            cover
                .frame(width: 360, height: 140)
                .clipped()
                .overlay { LinearGradient(colors: [.clear, base], startPoint: .center, endPoint: .bottom) }
            portrait.padding(.top, -44)
            Text(verbatim: name).font(.title.bold()).foregroundStyle(nickColor)
                .lineLimit(1).minimumScaleFactor(0.6).padding(.top, PD.tight)
            if parts.bio, let bio {
                Text(verbatim: bio).font(.subheadline).opacity(0.75).lineLimit(2).padding(.top, 4)
            }
            if let month, month.streams > 0 {
                if parts.figures {
                    HStack(spacing: PD.tight) {
                        figure("\(month.minutes)", T("хвилин музики"))
                        figure("\(month.streams)", T("Прослуховувань"))
                        figure("\(month.streak)", streakLabel(month.streak))
                    }
                    .padding(.top, PD.gap)
                }
                VStack(spacing: PD.tight) {
                    if parts.artist, let artist = month.artists.first {
                        line(T("Топ виконавців"), artist.0, artistPicture, round: true)
                    }
                    if parts.song, let song = month.songs.first {
                        line(T("Топ пісень"), song.0.title, songPicture, round: false)
                    }
                }
                .padding(.top, PD.gap)
            }
            Spacer(minLength: 0)
            Text(verbatim: "Privacy Music").font(.footnote.bold()).opacity(0.7).padding(.bottom, PD.gap)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 0)
        .frame(width: 360, height: 450)
        .foregroundStyle(dark ? Color.white : Color.black)
        .background {
            base.overlay(LinearGradient(colors: [tint.opacity(0.25), .clear], startPoint: .bottom, endPoint: .center))
        }
        .dynamicTypeSize(.large)
    }

    @ViewBuilder private var cover: some View {
        if let banner {
            Image(uiImage: banner).resizable().scaledToFill()
        } else {
            LinearGradient(colors: [tint.opacity(0.55), base], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var portrait: some View {
        Circle().fill(tint.opacity(0.35)).frame(width: 88, height: 88)
            .overlay {
                if let avatar { Image(uiImage: avatar).resizable().scaledToFill() }
                else { Image(systemName: "person.fill").font(.system(size: 40)) }
            }
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(base, lineWidth: 3) }
    }

    private func figure(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption2).opacity(0.7).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 104, height: 64)
        .background(card, in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
    }

    private func line(_ title: String, _ value: String, _ picture: UIImage?, round: Bool) -> some View {
        HStack(spacing: PD.gap) {
            Group {
                if let picture { Image(uiImage: picture).resizable().scaledToFill() }
                else { card }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: round ? 22 : PD.rowArtRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).opacity(0.7)
                Text(verbatim: value).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PD.margin + PD.gap)
    }
}
