import Foundation

/// What the Home recommendations are built from: the artists chosen on the first screen and what was heard since.
struct TasteSignals {
    var seeds: [TasteArtist]
    /// When the seeds were chosen.
    var seededAt: Date
    var plays: [PlayRecord]
    var songs: [String: Song]
    var liked: [Song]
    var hidden: Set<String>
}

/// Pure ranking of artists and songs. The chosen artists are the starting point and fade slowly, so that listening
/// takes over.
enum TasteEngine {
    static let seedWeight = 6.0
    static let seedHalfLife = 60.0
    static let playHalfLife = 21.0
    static let topArtists = 5

    /// Artist name (lowercased) → weight. A play of 30 s or more adds 1, a like adds 3, a skip under 20 s takes 0.5.
    static func weights(_ s: TasteSignals, now: Date = Date()) -> [String: Double] {
        var result: [String: Double] = [:]
        func decayed(_ value: Double, since date: Date, halfLife: Double) -> Double {
            value * pow(0.5, max(0, now.timeIntervalSince(date) / 86_400) / halfLife)
        }
        for seed in s.seeds where !seed.id.isEmpty {
            result[seed.id, default: 0] += decayed(seedWeight, since: s.seededAt, halfLife: seedHalfLife)
        }
        for play in s.plays {
            guard let song = s.songs[play.song], let artist = key(of: song) else { continue }
            let value: Double
            if play.ms >= 30_000 { value = 1 }
            else if play.ms > 0, play.ms < 20_000 { value = -0.5 }      // 0 = still playing, not a skip
            else { continue }
            let date = Date(timeIntervalSince1970: Double(play.at) / 1000)
            result[artist, default: 0] += decayed(value, since: date, halfLife: playHalfLife)
        }
        for song in s.liked {
            if let artist = key(of: song) { result[artist, default: 0] += 3 }
        }
        return result
    }

    static func key(of song: Song) -> String? {
        let name = song.artists.first?.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name?.isEmpty == false ? name : nil
    }

    /// Top artists to build mixes from: the 5 heaviest plus 1 "discovery" slot (a related artist not yet heard),
    /// rotated by `round` so Refresh brings a different discovery. `known` supplies the properly written name and
    /// channel of an artist who is not one of the seeds.
    static func sources(weights: [String: Double], seeds: [TasteArtist], related: [TasteArtist], round: Int,
                        known: [String: TasteArtist] = [:]) -> [TasteArtist] {
        var order: [String: Int] = [:]
        for (index, seed) in seeds.enumerated() where order[seed.id] == nil { order[seed.id] = index }
        let top = weights.filter { $0.value > 0 }.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            let left = order[a.key] ?? Int.max, right = order[b.key] ?? Int.max
            return left != right ? left < right : a.key < b.key
        }.prefix(topArtists)
        var result = top.map { entry in
            seeds.first { $0.id == entry.key } ?? known[entry.key] ?? TasteArtist(name: entry.key.capitalized)
        }
        let unheard = TasteArtist.unique(related).filter { artist in
            weights[artist.id] == nil && !result.contains { $0.matches(artist) }
        }
        if !unheard.isEmpty { result.append(unheard[((round % unheard.count) + unheard.count) % unheard.count]) }
        return result
    }

    /// Score = weight of the artist × novelty (0.3 if played in the last 3 days), at most 2 per artist, the same
    /// for the same (day, round).
    static func quickPicks(_ candidates: [Song], weights: [String: Double], recent: Set<String>, day: Int, round: Int,
                           limit: Int, hidden: Set<String> = []) -> [Song] {
        guard limit > 0 else { return [] }
        var seen = hidden
        let scored = candidates.compactMap { song -> (song: Song, score: Double, tie: UInt64)? in
            guard !song.isVideo, !song.id.isEmpty, !song.id.hasPrefix("local:"), seen.insert(song.id).inserted else { return nil }
            let weight = key(of: song).flatMap { weights[$0] } ?? 0
            let novelty = weight > 0 && recent.contains(song.id) ? 0.3 : 1
            return (song, weight * novelty, tie(song.id, day: day, round: round))
        }.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.tie != b.tie ? a.tie < b.tie : a.song.id < b.song.id
        }
        var perArtist: [String: Int] = [:]
        var result: [Song] = []
        for entry in scored {
            let artist = key(of: entry.song) ?? entry.song.id
            guard perArtist[artist, default: 0] < 2 else { continue }
            perArtist[artist, default: 0] += 1
            result.append(entry.song)
            if result.count == limit { break }
        }
        return result
    }

    /// Stable between launches (unlike `hashValue`).
    private static func tie(_ id: String, day: Int, round: Int) -> UInt64 {
        id.utf8.reduce(UInt64(bitPattern: Int64(day &* 31 &+ round))) { $0 &* 1_099_511_628_211 ^ UInt64($1) }
    }
}
