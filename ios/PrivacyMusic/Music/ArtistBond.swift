import Foundation

/// How long this person has listened to one artist, from this iPhone's own plays only. Never sent anywhere.
struct ArtistBond: Equatable, Sendable {
    enum Ring: Int, Comparable, CaseIterable, Sendable {
        case none = 0, steady, devoted, loyal
        static func < (a: Ring, b: Ring) -> Bool { a.rawValue < b.rawValue }
    }
    /// steady, devoted, loyal
    static let hours: [Int64] = [10, 50, 150]

    let key: String
    let name: String
    let ms: Int64
    /// Counted plays, by the same rule as the statistics.
    let plays: Int
    /// Different calendar days with this artist.
    let days: Int
    /// The first play, ms.
    let since: Int64
    let topSongID: String?
    let topSongPlays: Int

    var ring: Ring { Ring(rawValue: Self.hours.filter { ms >= $0 * 3_600_000 }.count) ?? .none }
    /// 0…1 towards the next ring within the current segment; 1 once all three are closed.
    var progress: Double {
        let closed = ring.rawValue
        guard closed < Self.hours.count else { return 1 }
        let from = closed == 0 ? 0 : Self.hours[closed - 1] * 3_600_000
        let to = Self.hours[closed] * 3_600_000
        return min(1, max(0, Double(ms - from) / Double(to - from)))
    }
    var hoursHeard: Int { Int(ms / 3_600_000) }
}

struct MonthTop: Equatable, Sendable {
    let year: Int
    let month: Int
    let key: String
    let name: String
    let ms: Int64
}

/// Who a song's credit belongs to, the same everywhere statistics are counted. One artist per channel when YouTube
/// gives one (a localised channel name is the same artist), else per name.
struct ArtistCredits {
    /// Name as written → the artist's key.
    private(set) var keys: [String: String] = [:]
    private var channels: [String: String] = [:]
    private(set) var channelKeys: [String: String] = [:]
    /// Compared form of every name that has a channel → the artist's key.
    private var known: [String: String] = [:]
    /// A label without a channel is looked into once, not on every play of its song.
    private var labels: [String: [String]] = [:]

    init(songs: [String: Song]) {
        // A fixed order, so that the chosen spelling does not change between runs.
        for id in songs.keys.sorted() {
            for ref in songs[id]?.artists ?? [] {
                guard let channel = ref.id, !channel.isEmpty else { continue }
                let compared = ArtistName.key(ref.name)
                let key = channels[channel] ?? known[compared] ?? compared
                channels[channel] = key
                channelKeys[channel] = key
                keys[ref.name] = key
                known[compared] = key
            }
        }
        // The spelling shown for a channel is that artist too, though no song may carry its id under it.
        for (channel, key) in channelKeys.sorted(by: { $0.key < $1.key }) {
            guard let shown = ArtistNames.shared.name(channel) ?? SeedArtists.name(of: channel) else { continue }
            let compared = ArtistName.key(shown)
            if known[compared] == nil { known[compared] = key }
        }
    }

    /// The artists one credit stands for. A name with its own channel is one artist, whatever it is made of
    /// («Nico & Vinz»). A joined label without one is taken apart only when it plainly names artists already known:
    /// after a comma or «feat.» the first is enough, around «&» both sides must be.
    mutating func people(_ ref: NameRef) -> [(key: String, name: String)] {
        var names = [ref.name]
        if ref.id?.isEmpty != false { names = parts(ref.name) }
        return names.compactMap { name in
            let key = self.key(name)
            return key.isEmpty ? nil : (key, name)
        }
    }

    private mutating func parts(_ label: String) -> [String] {
        if let found = labels[label] { return found }
        var names = [label]
        if known[ArtistName.key(label)] == nil {
            let listed = label.replacingOccurrences(of: #"\s*,\s+|\s+(feat|ft)\.\s+"#, with: "\n",
                                                    options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: "\n").filter { !$0.isEmpty }
            let paired = label.components(separatedBy: " & ")
            if listed.count > 1, known[ArtistName.key(listed[0])] != nil {
                names = listed
            } else if paired.count > 1, paired.allSatisfy({ known[ArtistName.key($0)] != nil }) {
                names = paired
            }
        }
        labels[label] = names
        return names
    }

    private mutating func key(_ name: String) -> String {
        if let found = keys[name] { return found }
        let compared = ArtistName.key(name)
        let key = known[compared] ?? compared
        keys[name] = key
        return key
    }

    /// The most listened spelling.
    static func shownName(_ names: [String: Int64]) -> String {
        names.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? ""
    }
}

enum ArtistBonds {
    static let monthMinimum: Int64 = 5 * 3_600_000

    private struct Sum {
        var ms: Int64 = 0
        var plays = 0
        var days = Set<Int>()
        var since = Int64.max
        var names: [String: Int64] = [:]
        var songs: [String: (plays: Int, ms: Int64)] = [:]
    }

    /// Looked up by every name's key and by "channel:<id>". A song of several artists counts for each of them.
    static func compute(plays: [PlayRecord], songs: [String: Song], now: Int64,
                        calendar: Calendar = .current) -> [String: ArtistBond] {
        var credits = ArtistCredits(songs: songs)
        var sums: [String: Sum] = [:]
        /// The ends of the day last seen: history is in order, so most plays fall on it and skip the calendar.
        var day = (start: Int64(1), end: Int64(0), number: 0)
        for play in plays where play.at <= now && play.ms > 0 {
            guard let song = songs[play.song] else { continue }
            if play.at < day.start || play.at >= day.end {
                let date = Date(timeIntervalSince1970: Double(play.at) / 1000)
                if let interval = calendar.dateInterval(of: .day, for: date) {
                    day = (Int64(interval.start.timeIntervalSince1970 * 1000),
                           Int64(interval.end.timeIntervalSince1970 * 1000),
                           calendar.ordinality(of: .day, in: .era, for: date) ?? 0)
                }
            }
            var counted = play.ms >= 30_000
            if !counted {
                let length = Int64(min(30, max(0, LengthBook.shared.seconds(for: song) ?? 0))) * 1000
                counted = length > 0 && length < 30_000 && play.ms >= length * 9 / 10
            }
            var done = Set<String>()
            for (key, name) in song.artists.flatMap({ credits.people($0) }) {
                guard done.insert(key).inserted else { continue }
                var sum = sums[key] ?? Sum()
                sum.ms += play.ms
                sum.days.insert(day.number)
                sum.since = min(sum.since, play.at)
                sum.names[name, default: 0] += play.ms
                var top = sum.songs[play.song] ?? (0, 0)
                top.ms += play.ms
                if counted { sum.plays += 1; top.plays += 1 }
                sum.songs[play.song] = top
                sums[key] = sum
            }
        }
        var result: [String: ArtistBond] = [:]
        for (key, sum) in sums {
            let top = sum.songs.max { a, b in
                (a.value.plays, a.value.ms, b.key) < (b.value.plays, b.value.ms, a.key)
            }
            result[key] = ArtistBond(key: key, name: ArtistCredits.shownName(sum.names), ms: sum.ms, plays: sum.plays,
                                     days: sum.days.count, since: sum.since, topSongID: top?.key,
                                     topSongPlays: top?.value.plays ?? 0)
        }
        for (name, key) in credits.keys { if let bond = result[key] { result[ArtistName.key(name)] = bond } }
        for (channel, key) in credits.channelKeys { if let bond = result[key] { result["channel:" + channel] = bond } }
        return result
    }

    /// Newest first. A month counts only when its first artist has at least five hours in it.
    static func monthly(plays: [PlayRecord], songs: [String: Song], calendar: Calendar = .current) -> [MonthTop] {
        var credits = ArtistCredits(songs: songs)
        var sums: [Int: [String: Int64]] = [:]
        var names: [String: [String: Int64]] = [:]
        var month = (start: Int64(1), end: Int64(0), number: 0)
        for play in plays where play.ms > 0 {
            guard let song = songs[play.song] else { continue }
            if play.at < month.start || play.at >= month.end {
                let date = Date(timeIntervalSince1970: Double(play.at) / 1000)
                if let interval = calendar.dateInterval(of: .month, for: date) {
                    let parts = calendar.dateComponents([.year, .month], from: date)
                    month = (Int64(interval.start.timeIntervalSince1970 * 1000),
                             Int64(interval.end.timeIntervalSince1970 * 1000),
                             (parts.year ?? 0) * 100 + (parts.month ?? 0))
                }
            }
            var done = Set<String>()
            for (key, name) in song.artists.flatMap({ credits.people($0) }) {
                guard done.insert(key).inserted else { continue }
                sums[month.number, default: [:]][key, default: 0] += play.ms
                names[key, default: [:]][name, default: 0] += play.ms
            }
        }
        return sums.keys.sorted(by: >).compactMap { number in
            guard let top = sums[number]?.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }),
                  top.value >= monthMinimum else { return nil }
            return MonthTop(year: number / 100, month: number % 100, key: top.key,
                            name: ArtistCredits.shownName(names[top.key] ?? [:]), ms: top.value)
        }
    }
}

enum BondMoments {
    /// `seen` is nil on the first run: the rings of the past are recorded without a moment. Several new rings give
    /// one moment (the highest ring, then the most hours) and all are recorded.
    static func check(bonds: [ArtistBond], seen: [String: Int]?) -> (moment: ArtistBond?, seen: [String: Int]) {
        var next = seen ?? [:]
        var new: [ArtistBond] = []
        for bond in bonds where bond.ring != .none {
            if bond.ring.rawValue > next[bond.key] ?? 0 {
                new.append(bond)
                next[bond.key] = bond.ring.rawValue
            }
        }
        let moment = seen == nil ? nil : new.max { ($0.ring.rawValue, $0.ms, $1.key) < ($1.ring.rawValue, $1.ms, $0.key) }
        return (moment, next)
    }
}

/// The bonds of the open profile, counted away from the main thread, once per change of the history.
@MainActor
final class ArtistBondStore: ObservableObject {
    static let shared = ArtistBondStore()

    private struct Stamp: Equatable { let library: ObjectIdentifier; let count: Int }

    @Published private(set) var bonds: [String: ArtistBond] = [:]
    @Published private(set) var months: [MonthTop] = []
    private var stamp: Stamp?

    func refresh(_ music: MusicLibrary) async {
        guard music.statsOn, !music.statsUnavailable else {
            stamp = nil
            bonds = [:]
            months = []
            return
        }
        let wanted = Stamp(library: ObjectIdentifier(music), count: music.plays.count)
        guard wanted != stamp else { return }
        let plays = music.plays, songs = music.songs, now = MusicLibrary.now()
        let result = await Task.detached(priority: .utility) {
            (ArtistBonds.compute(plays: plays, songs: songs, now: now), ArtistBonds.monthly(plays: plays, songs: songs))
        }.value
        guard !Task.isCancelled else { return }
        stamp = wanted
        bonds = result.0
        months = result.1
    }

    func bond(_ name: String, channel: String? = nil) -> ArtistBond? {
        channel.flatMap { bonds["channel:" + $0] } ?? bonds[ArtistName.key(name)]
    }

    /// Records the rings closed by now and returns the one to celebrate, if any. Local only, not in a backup.
    func moment(profile: String, defaults: UserDefaults = .standard) -> ArtistBond? {
        // Before the first count there is nothing to compare: writing then would celebrate the whole past.
        guard stamp != nil else { return nil }
        let key = "phone.bonds.seen." + profile
        let unique = Array(Dictionary(bonds.values.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }).values)
        let result = BondMoments.check(bonds: unique, seen: defaults.dictionary(forKey: key) as? [String: Int])
        defaults.set(result.seen, forKey: key)
        return result.moment
    }
}
