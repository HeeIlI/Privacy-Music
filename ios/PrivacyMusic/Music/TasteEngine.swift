import Foundation

/// What the Home recommendations are built from: the artists chosen on the first screen and what was heard since.
struct TasteSignals {
    var seeds: [TasteArtist]
    var plays: [PlayRecord]
    var songs: [String: Song]
    var liked: [Song]
    /// When each like was given (milliseconds); older likes without a date count as 60 days old.
    var likedAt: [String: Int64] = [:]
    var hidden: Set<String>
}

/// Songs the quick picks are drawn from: what the mixes hold near the person's artists, what is new to them, and
/// anything else known (likes, pins, history) to fill a short list.
struct PickPool {
    var near: [Song] = []
    var discoveries: [Song] = []
    var extra: [Song] = []
}

/// Pure ranking of artists and songs. The starter artists only get things going: what is actually heard takes over.
enum TasteEngine {
    static let seedWeight = 3.0
    /// Counted plays in 30 days after which the starter artists no longer add anything.
    static let seedFadePlays = 40.0
    static let playHalfLife = 14.0
    static let likeHalfLife = 60.0
    static let topArtists = 5

    private static func decay(_ ageInDays: Double, halfLife: Double) -> Double {
        pow(0.5, max(0, ageInDays) / halfLife)
    }

    private static func age(_ at: Int64, now: Date) -> Double {
        (now.timeIntervalSince1970 - Double(at) / 1000) / 86_400
    }

    /// Name → channel, learnt from credits that carry one, so «Біллі Ейліш» without a channel and «Billie Eilish»
    /// with one add up to the same artist.
    static func aliases(songs: [Song], seeds: [TasteArtist] = []) -> [String: String] {
        var result: [String: String] = [:]
        for ref in songs.flatMap(\.artists) {
            if let channel = ref.id { result[ArtistName.key(ref.name)] = channel }
        }
        for seed in seeds { if let channel = seed.browseID { result[seed.id] = channel } }
        return result
    }

    /// The artist of a song: the channel when known, otherwise the name.
    static func key(of song: Song, aliases: [String: String] = [:]) -> String? {
        guard let first = song.artists.first else { return nil }
        if let channel = first.id { return channel }
        let name = ArtistName.key(first.name)
        return name.isEmpty ? nil : aliases[name] ?? name
    }

    /// A play as the ranking sees it.
    struct Listen {
        var song: Song
        var at: Int64
        /// 1 finished (80 % or more, or length unknown), 0.5 partly, -0.6 skipped early.
        var value: Double
        var counts: Bool { value > 0 }
    }

    /// Plays with their value; one song counts at most twice a day, so repeats don't inflate a weight.
    static func listens(_ s: TasteSignals) -> [Listen] {
        var counted: [String: Int] = [:]
        var result: [Listen] = []
        for play in s.plays.sorted(by: { $0.at < $1.at }) {
            guard let song = s.songs[play.song], play.ms > 0 else { continue }      // 0 = still playing
            let value: Double
            let length = LengthBook.shared.seconds(for: song).map { Int($0) }
            if let seconds = length, seconds > 0, play.ms >= Int64(seconds) * 800 { value = 1 }
            else if play.ms >= 30_000 { value = (length ?? 0) > 0 ? 0.5 : 1 }
            else if play.ms < 20_000 { value = -0.6 }
            else { continue }
            if value > 0 {
                let day = "\(play.song)|\(play.at / 86_400_000)"
                guard counted[day, default: 0] < 2 else { continue }
                counted[day, default: 0] += 1
            }
            result.append(Listen(song: song, at: play.at, value: value))
        }
        return result
    }

    static func heardCount(_ listens: [Listen], now: Date) -> Int {
        listens.filter { $0.counts && age($0.at, now: now) <= 30 }.count
    }

    /// What a starter artist still adds: 3 at first, nothing after about a week of normal listening.
    static func seedShare(heard: Int) -> Double { seedWeight * max(0, 1 - Double(heard) / seedFadePlays) }

    static func aliases(of s: TasteSignals) -> [String: String] {
        aliases(songs: Array(s.songs.values) + s.liked, seeds: s.seeds)
    }

    /// Artist identity → weight.
    static func weights(_ s: TasteSignals, now: Date = Date()) -> [String: Double] {
        let aliases = TasteEngine.aliases(of: s)
        let listens = TasteEngine.listens(s)
        var result: [String: Double] = [:]
        let seed = seedShare(heard: heardCount(listens, now: now))
        if seed > 0 {
            for artist in s.seeds where !artist.id.isEmpty {
                result[aliases[artist.id] ?? artist.identity, default: 0] += seed
            }
        }
        var lastWeek: [String: [Listen]] = [:]
        for listen in listens {
            guard let artist = key(of: listen.song, aliases: aliases) else { continue }
            result[artist, default: 0] += listen.value * decay(age(listen.at, now: now), halfLife: playHalfLife)
            if age(listen.at, now: now) <= 7 { lastWeek[artist, default: []].append(listen) }
        }
        for song in s.liked {
            guard let artist = key(of: song, aliases: aliases) else { continue }
            let days = s.likedAt[song.id].map { age($0, now: now) } ?? likeHalfLife
            result[artist, default: 0] += 1.5 * decay(days, halfLife: likeHalfLife)
        }
        for (artist, value) in result where value < 0 { result[artist] = 0 }
        // Skipped twice in a row this week and nothing finished: left alone for a while.
        for (artist, week) in lastWeek where week.count >= 2 && !week.contains(where: \.counts) {
            result[artist] = 0
        }
        return result
    }

    /// Top artists to build mixes from: the 5 heaviest plus 1 "discovery" slot (a related artist not yet heard),
    /// rotated by `round` so Refresh brings a different discovery. `known` supplies the properly written name and
    /// channel of an artist who is not one of the seeds.
    static func sources(weights: [String: Double], seeds: [TasteArtist], related: [TasteArtist], round: Int,
                        known: [String: TasteArtist] = [:]) -> [TasteArtist] {
        var order: [String: Int] = [:]
        for (index, seed) in seeds.enumerated() where order[seed.identity] == nil { order[seed.identity] = index }
        var top = weights.filter { $0.value > 0 }.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            let left = order[a.key] ?? Int.max, right = order[b.key] ?? Int.max
            return left != right ? left < right : a.key < b.key
        }.prefix(topArtists).map(\.key)
        // Nothing weighs anything yet: the chosen artists are still the starting point.
        if top.isEmpty { top = seeds.prefix(topArtists).map(\.identity) }
        var result = top.map { key in
            seeds.first { $0.identity == key || $0.id == key } ?? known[key] ?? TasteArtist(name: key.capitalized)
        }
        let unheard = TasteArtist.unique(related).filter { artist in
            weights[artist.identity] == nil && !result.contains { $0.matches(artist) }
        }
        if !unheard.isEmpty { result.append(unheard[((round % unheard.count) + unheard.count) % unheard.count]) }
        return result
    }

    private struct Scored {
        var song: Song
        var score: Double
        var tie: UInt64
    }

    /// The quick picks: loved songs that have rested, unheard songs near the heaviest artists and new ones. At most
    /// 2 per artist, no artist twice in the first 8, what was shown lately (`memory`) comes back less, and the same
    /// arguments give the same list. `day` is a time slot; `playable` limits the list (offline: the downloads).
    static func quickPicks(_ pool: PickPool, signals s: TasteSignals, now: Date = Date(), day: Int, round: Int,
                           limit: Int, memory: PicksMemory = PicksMemory(), playable: Set<String>? = nil) -> [Song] {
        guard limit > 0 else { return [] }
        let aliases = TasteEngine.aliases(of: s)
        let weights = TasteEngine.weights(s, now: now)
        let listens = TasteEngine.listens(s)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let justPlayed = Set(s.plays.filter { nowMs - $0.at < 24 * 3_600_000 }.map(\.song))
        let lately = Set(s.plays.filter { nowMs - $0.at < 3 * 86_400_000 }.map(\.song))
        var skips: [String: Int] = [:]
        for listen in listens where !listen.counts && age(listen.at, now: now) <= 30 { skips[listen.song.id, default: 0] += 1 }
        var seen = s.hidden.union(justPlayed)
        for (id, count) in skips where count >= 2 { seen.insert(id) }
        let heardSongs = Set(listens.map(\.song.id))

        func usable(_ song: Song) -> Bool {
            !song.isVideo && !song.id.isEmpty && !song.id.hasPrefix("local:") && !seen.contains(song.id)
                && (playable.map { $0.contains(song.id) } ?? true)
        }
        // An artist with two or more songs marked «Не цікавить» is shown less (only songs known here count).
        var hiddenByArtist: [String: Int] = [:]
        for id in s.hidden {
            if let song = s.songs[id], let name = key(of: song, aliases: aliases) { hiddenByArtist[name, default: 0] += 1 }
        }
        func factor(_ song: Song) -> Double {
            var result = 1.0
            if lately.contains(song.id) { result *= 0.3 }
            if let at = memory.shown[song.id] {
                let ago = nowMs - at
                if ago < 86_400_000 { result *= 0.2 } else if ago < 3 * 86_400_000 { result *= 0.5 }
            }
            let name = key(of: song, aliases: aliases) ?? song.id
            if memory.lastArtists.contains(name) { result *= 0.7 }
            if hiddenByArtist[name, default: 0] >= 2 { result *= 0.3 }
            // A stable shake of 0.6...1.4, mixed once more so that similar ids do not move together.
            var hash = tie(song.id, day: day, round: round)
            hash ^= hash >> 33
            hash &*= 0xff51_afd7_ed55_8ccd
            hash ^= hash >> 33
            return result * (0.6 + 0.8 * Double(hash >> 11) / Double(1 << 53))
        }
        func bucket(_ songs: [Song], score: (Song) -> Double) -> [Scored] {
            var own = Set<String>()
            return songs.filter { usable($0) && own.insert($0.id).inserted }.compactMap { song -> Scored? in
                let value = score(song)
                guard value > 0 else { return nil }
                return Scored(song: song, score: value * factor(song),
                              tie: tie(song.id, day: day, round: round))
            }.sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.tie != b.tie ? a.tie < b.tie : a.song.id < b.song.id
            }
        }

        let weight: (Song) -> Double = { key(of: $0, aliases: aliases).flatMap { weights[$0] } ?? 0 }
        // What is familiar: loved over the last 60 days, resting a while after it was heard (the last day is
        // left out altogether).
        var loveScore: [String: Double] = [:]
        var loveSongs: [Song] = []
        var lastPlay: [String: Int64] = [:]
        for listen in listens where age(listen.at, now: now) <= 60 {
            lastPlay[listen.song.id] = max(lastPlay[listen.song.id] ?? 0, listen.at)
            guard listen.counts else { continue }
            if loveScore[listen.song.id] == nil { loveSongs.append(listen.song) }
            loveScore[listen.song.id, default: 0] += listen.value * decay(age(listen.at, now: now), halfLife: 21)
        }
        for song in s.liked where loveScore[song.id] == nil {
            loveSongs.append(song)
            loveScore[song.id] = 0.8
        }
        func rested(_ id: String) -> Double {
            guard let at = lastPlay[id] else { return 1 }
            let days = age(at, now: now)
            return days < 3 ? 0.3 : days < 7 ? 0.7 : 1
        }
        var buckets = [
            bucket(loveSongs) { (loveScore[$0.id] ?? 0) * rested($0.id) },
            bucket(pool.near.filter { !heardSongs.contains($0.id) }, score: weight),
            bucket(pool.discoveries.filter { !heardSongs.contains($0.id) && weight($0) == 0 }) { _ in 1 }
        ]
        let heard = heardCount(listens, now: now)
        let shares = heard < 10 ? [0.2, 0.5, 0.3] : [0.35, 0.40, 0.25]
        var rest = bucket(pool.extra) { max(weight($0), 0.01) }

        var chosen = Set<String>()
        var perArtist: [String: Int] = [:]
        var taken = [0, 0, 0]
        var result: [Song] = []
        var last = ""

        func artist(_ song: Song) -> String { key(of: song, aliases: aliases) ?? song.id }
        // 2: not next to itself and new among the first 8; 1: not next to itself; 0: only the limit of two.
        func allowed(_ song: Song, care: Int) -> Bool {
            let name = artist(song)
            guard !chosen.contains(song.id), perArtist[name, default: 0] < 2 else { return false }
            if care >= 1 && name == last { return false }
            return care < 2 || result.count >= 8 || perArtist[name] == nil
        }
        func take(_ list: inout [Scored], care: Int) -> Song? {
            guard let i = list.firstIndex(where: { allowed($0.song, care: care) }) else { return nil }
            return list.remove(at: i).song
        }

        while result.count < limit {
            // The bucket furthest behind its share goes first; a short one is made up from the next.
            let order = (0..<3).sorted {
                let a = shares[$0] * Double(result.count + 1) - Double(taken[$0])
                let b = shares[$1] * Double(result.count + 1) - Double(taken[$1])
                return a != b ? a > b : $0 < $1
            }
            var next: Song?
            for care in [2, 1, 0] where next == nil {
                for i in order where next == nil {
                    if let song = take(&buckets[i], care: care) { next = song; taken[i] += 1 }
                }
                if next == nil { next = take(&rest, care: care) }
            }
            guard let song = next else { break }
            chosen.insert(song.id)
            last = artist(song)
            perArtist[last, default: 0] += 1
            result.append(song)
        }
        return result
    }

    /// Stable between launches (unlike `hashValue`).
    private static func tie(_ id: String, day: Int, round: Int) -> UInt64 {
        id.utf8.reduce(UInt64(bitPattern: Int64(day &* 31 &+ round))) { $0 &* 1_099_511_628_211 ^ UInt64($1) }
    }
}
