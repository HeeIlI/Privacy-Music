import SwiftUI

extension ArtistBond: Identifiable {
    var id: String { key }
}

extension ArtistBond.Ring {
    /// Without a gender: the app does not know one.
    var title: String? {
        switch self {
        case .none: return nil
        case .steady: return T("Постійність")
        case .devoted: return T("Відданість")
        case .loyal: return T("Вірність")
        }
    }

    /// "Until <the next ring>", as whole sentences because of the case of the name.
    var untilNext: String? {
        switch self {
        case .none: return T("До «Постійності»")
        case .steady: return T("До «Відданості»")
        case .devoted: return T("До «Вірності»")
        case .loyal: return nil
        }
    }
}

/// One third of the ring: 112° of arc, 8° between the thirds, the first starting at the top.
struct BondArc: Shape {
    let index: Int
    var share: Double
    let line: CGFloat

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard share > 0 else { return path }
        let start = -90 + 4 + Double(index) * 120
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: (min(rect.width, rect.height) - line) / 2,
                    startAngle: .degrees(start), endAngle: .degrees(start + 112 * min(1, share)), clockwise: false)
        return path
    }
}

/// Three segments: closed rings are solid, the one being filled is in the theme's colour.
struct BondRing: View {
    let ring: ArtistBond.Ring
    let progress: Double
    var size: CGFloat = 88
    var line: CGFloat = 2.5
    /// How much of the newest closed segment is drawn (the moment of a new ring).
    var reveal: Double = 1
    /// White on photographs.
    var tone: Color = .primary
    var palette = PhonePalette()

    var body: some View {
        let style = StrokeStyle(lineWidth: line, lineCap: .round)
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                BondArc(index: i, share: 1, line: line).stroke(tone.opacity(0.18), style: style)
                if i < ring.rawValue {
                    BondArc(index: i, share: i == ring.rawValue - 1 ? reveal : 1, line: line)
                        .stroke(tone.opacity(0.95), style: style)
                } else if i == ring.rawValue {
                    BondArc(index: i, share: progress, line: line).stroke(palette.tint, style: style)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The artist's photo inside their ring. Without a bond (statistics off) the photo stands alone.
struct BondPortrait: View {
    let artist: TasteArtist
    let bond: ArtistBond?
    var size: CGFloat = 88
    var line: CGFloat = 2.5
    var photo: CGFloat = 76
    var reveal: Double = 1
    var tone: Color = .primary

    var body: some View {
        ZStack {
            TastePortrait(artist: artist).frame(width: photo, height: photo)
            if let bond {
                BondRing(ring: bond.ring, progress: bond.progress, size: size, line: line, reveal: reveal, tone: tone)
            }
        }
        .frame(width: size, height: size)
    }
}

enum Bonds {
    /// The chosen artist when there is one, else the channel their songs carry, for the photo and the page.
    @MainActor static func artist(named name: String, music: MusicLibrary) -> TasteArtist {
        let key = ArtistName.key(name)
        if let chosen = PhoneTaste.shared.artists.first(where: { $0.id == key }) { return chosen }
        let refs = music.songs.values.lazy.flatMap(\.artists)
        let credit = refs.first { $0.name == name && $0.id != nil }
            ?? refs.first { $0.id != nil && ArtistName.key($0.name) == key }
        return TasteArtist(name: name, browseID: credit?.id).withSeedChannel
    }

    /// Time with an artist who has no ring yet: hours, under an hour minutes.
    static func heard(_ ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        return ms >= 3_600_000 ? T("{0} год", Int(ms / 3_600_000)) : T("{0} хв", max(1, Int(ms / 60_000)))
    }

    @MainActor static func picture(_ artist: TasteArtist, side: Int) async -> UIImage? {
        var address = artist.thumbnail ?? ArtistPortraits.shared.url(for: artist.id)
        if address == nil { address = await PortraitLookup.shared.lookup(artist)?.thumbnail }
        return await image(address, side: side)
    }

    static func image(_ address: String?, side: Int) async -> UIImage? {
        guard let url = YTParser.resize(address, side), let file = await ImageCache.shared.load(url) else { return nil }
        return UIImage(contentsOfFile: file.path)
    }

    /// The month alone ("грудень"); the year is added when it is not this one.
    static func monthName(_ month: MonthTop, capital: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: I18n.current)
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "LLLL"
        let date = formatter.calendar.date(from: DateComponents(year: month.year, month: month.month, day: 15)) ?? Date()
        var name = formatter.string(from: date)
        name = capital ? name.prefix(1).capitalized + name.dropFirst() : name.lowercased()
        if month.year != formatter.calendar.component(.year, from: Date()) { name += " \(month.year)" }
        return name
    }

    /// "in December", for the card.
    static func inMonth(_ month: Int) -> String {
        switch month {
        case 1: return T("у січні")
        case 2: return T("у лютому")
        case 3: return T("у березні")
        case 4: return T("у квітні")
        case 5: return T("у травні")
        case 6: return T("у червні")
        case 7: return T("у липні")
        case 8: return T("у серпні")
        case 9: return T("у вересні")
        case 10: return T("у жовтні")
        case 11: return T("у листопаді")
        default: return T("у грудні")
        }
    }

    static func date(_ ms: Int64, year: Bool) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.wide)
        if year { style = style.year() }
        return Date(timeIntervalSince1970: Double(ms) / 1000).formatted(style.locale(Locale(identifier: I18n.current)))
    }

    static func timesLabel(_ n: Int) -> String {
        plural(n, one: T("раз"), few: T("рази"), many: T("разів"))
    }

    static func daysLabel(_ n: Int) -> String {
        plural(n, one: T("день слухання"), few: T("дні слухання"), many: T("днів слухання"))
    }

    static func topSongLine(_ plays: Int) -> String {
        plural(plays, one: T("Ваша пісня №1 · {0} раз", plays), few: T("Ваша пісня №1 · {0} рази", plays),
               many: T("Ваша пісня №1 · {0} разів", plays))
    }
}
