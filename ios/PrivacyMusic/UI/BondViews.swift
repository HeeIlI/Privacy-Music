import SwiftUI

/// The artist page's line under the name: the listeners' count and, after an hour of listening, the small capsule.
struct ArtistBondLine: View {
    let artist: TasteArtist
    let subtitle: String
    /// The hero has scrolled away: nothing here may be tapped.
    var faded = false
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var store = ArtistBondStore.shared
    @ObservedObject private var log = PlayLog.shared // redraws when a song is added to the log
    @State private var shown: ArtistBond?

    private var bond: ArtistBond? {
        guard music.statsOn, !music.statsUnavailable,
              let found = store.bond(artist.name, channel: artist.browseID), found.hoursHeard >= 1 else { return nil }
        return found
    }

    var body: some View {
        // One grid with the buttons below: the count keeps the left edge, the capsule the right one.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PD.gap) { line; Spacer(minLength: 0); capsule }
            VStack(alignment: .leading, spacing: 0) { line; capsule }
        }
        .task(id: music.plays.count) { await store.refresh(music) }
        .sheet(item: $shown) { BondSheet(artist: artist, bond: $0) }
    }

    @ViewBuilder private var line: some View {
        if !subtitle.isEmpty {
            Text(subtitle).font(.subheadline).foregroundStyle(palette.secondaryText).lineLimit(1)
                .frame(minHeight: PD.hit) // the capsule's height, so the rows keep one step with it and without it
        }
    }

    @ViewBuilder private var capsule: some View {
        if let bond {
            Button { shown = bond } label: { BondCapsule(artist: artist, bond: bond) }
                .buttonStyle(.plain)
                .allowsHitTesting(!faded)
                .accessibilityIdentifier("bond.capsule")
        }
    }
}

struct BondCapsule: View {
    let artist: TasteArtist
    let bond: ArtistBond
    var palette = PhonePalette()

    private var text: String {
        let hours = T("{0} год", bond.hoursHeard)
        return bond.ring.title.map { $0 + " · " + hours } ?? hours
    }

    var body: some View {
        let label = HStack(spacing: 7) { // optical: ring, words, chevron
            BondPortrait(artist: artist, bond: bond, size: 26, line: 2, photo: 20, tone: palette.dark ? .white : .primary)
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1)
            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).opacity(0.6)
                .accessibilityHidden(true)
        }
        .padding(.leading, 4).padding(.trailing, 12)
        .frame(minHeight: 32)
        Group {
            // The app's one glass, so the slider in Appearance governs this capsule too.
            if palette.dark {
                label.foregroundStyle(.white).phoneGlass(radius: 16)
            } else {
                label.phoneGlass(radius: 16)
            }
        }
        .frame(minHeight: PD.hit)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// The details behind the capsule.
struct BondSheet: View {
    let artist: TasteArtist
    let bond: ArtistBond
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @ObservedObject private var store = ArtistBondStore.shared
    @State private var sharing = false

    private var months: [MonthTop] { store.months.filter { $0.key == bond.key } }

    var body: some View {
        PhoneCompactSheet(title: bond.ring.title ?? T("Перше кільце"), subtitle: subtitle,
                          leading: AnyView(BondPortrait(artist: artist, bond: bond, size: 64, line: 2.5, photo: 54))) {
            VStack(spacing: 16) {
                figures
                progress
                favourites
                Button { sharing = true } label: {
                    Text(T("Поділитися карткою")).font(.body.weight(.semibold))
                        .foregroundStyle(palette.base)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                Text(T("З {0} · лише на цьому iPhone", Bonds.date(bond.since, year: true)))
                    .font(.caption).foregroundStyle(palette.secondaryText).multilineTextAlignment(.center)
            }
        }
        .sheet(isPresented: $sharing) { BondShareSheet(artist: artist, bond: bond).phoneSheet() }
    }

    private var subtitle: String {
        bond.ring == .none ? artist.shownName : artist.shownName + " · " + T("кільце {0} з 3", bond.ring.rawValue)
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: PD.gap) {
            figure(T("{0} год", bond.hoursHeard), T("разом"))
            figure("\(bond.plays)", Bonds.timesLabel(bond.plays))
            figure("\(bond.days)", Bonds.daysLabel(bond.days))
        }
    }

    private func figure(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.heavy).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption).foregroundStyle(palette.secondaryText).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var progress: some View {
        if let next = bond.ring.untilNext {
            let goal = ArtistBond.hours[bond.ring.rawValue] * 3_600_000
            let left = Int((goal - bond.ms + 3_599_999) / 3_600_000)
            VStack(spacing: 6) { // optical: words and their bar
                HStack {
                    Text(next).font(.footnote.weight(.medium))
                    Spacer()
                    Text(T("ще {0} год", left)).font(.footnote).foregroundStyle(palette.secondaryText)
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.hairline)
                        Capsule().fill(palette.tint).frame(width: geometry.size.width * bond.progress)
                    }
                }
                .frame(height: 4)
                .accessibilityHidden(true)
            }
        } else {
            Text(T("Усі три кільця замкнуто")).font(.footnote.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var favourites: some View {
        let song = bond.topSongID.flatMap { music.songs[$0] }
        if song != nil || !months.isEmpty {
            VStack(spacing: 0) {
                if let song, bond.topSongPlays > 0 {
                    Button { player.playSongs([song], startAt: 0) } label: {
                        HStack(spacing: PD.gap) {
                            RemoteImage(url: YTParser.resize(song.thumbnail, 240))
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(Bonds.topSongLine(bond.topSongPlays)).font(.caption).foregroundStyle(palette.secondaryText)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, PD.gap).frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhoneRowStyle())
                }
                if !months.isEmpty {
                    if song != nil, bond.topSongPlays > 0 { PhoneDivider() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(T("Ваш №1 місяця")).font(.subheadline.weight(.semibold))
                        Text(months.prefix(12).map { Bonds.monthName($0, capital: false) }.joined(separator: ", "))
                            .font(.caption).foregroundStyle(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PD.gap)
                }
            }
            .background(PhoneCardFill(radius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

/// Who was first, month by month.
struct MonthlyTopView: View {
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var store = ArtistBondStore.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                let months = Array(store.months.prefix(24))
                ForEach(Array(months.enumerated()), id: \.offset) { index, month in
                    if index > 0 { PhoneDivider() }
                    row(month)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .phoneGlass(radius: 20, minTint: 0.4)
            .padding(PD.margin)
        }
        .phoneSurface()
        .navigationTitle(T("Ваш №1 щомісяця")).phonePageTitle()
    }

    private func row(_ month: MonthTop) -> some View {
        let artist = Bonds.artist(named: month.name, music: music)
        return NavigationLink {
            BrowsePageView(browseId: artist.browseID ?? "", expectedArtist: artist).phoneSurface().phoneBack()
        } label: {
            HStack(spacing: PD.gap) {
                Text(Bonds.monthName(month, capital: true)).font(.footnote).foregroundStyle(palette.secondaryText)
                    .lineLimit(2).minimumScaleFactor(0.8).frame(width: 76, alignment: .leading)
                TastePortrait(artist: artist).frame(width: 34, height: 34)
                Text(verbatim: artist.shownName).font(.body.weight(.semibold)).lineLimit(1)
                Spacer(minLength: PD.tight)
                Text(T("{0} год", Int(month.ms / 3_600_000))).font(.subheadline).foregroundStyle(palette.secondaryText)
                    .fixedSize()
            }
            .padding(.horizontal, 14).frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhoneRowStyle())
    }
}
