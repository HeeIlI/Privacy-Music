import Foundation

/// Shuffle with fewer repeats (0.7.3, N2): no artist twice among any four songs in a row where the queue allows it,
/// and what was just listened to waits for the second half.
enum ShuffleSpread {
    static let key = "phone.shuffle.spread"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static let window = 4

    /// The order of indices; `first` stays first. `recent` holds the song ids of the latest plays.
    static func order(_ tracks: [Track], first: Int, recent: [String]) -> [Int] {
        var generator = SystemRandomNumberGenerator()
        return order(tracks, first: first, recent: recent, using: &generator)
    }

    static func order<G: RandomNumberGenerator>(_ tracks: [Track], first: Int, recent: [String], using generator: inout G) -> [Int] {
        guard tracks.indices.contains(first), tracks.count > 1 else { return Array(tracks.indices) }
        let keys = tracks.map(artistKey)
        let heard = Set(recent)
        let old = tracks.map { heard.contains($0.videoId ?? $0.id) }
        // A greedy pass can paint itself into a corner at the end of a queue: a few more tries for short ones.
        let attempts = max(1, min(12, 2400 / tracks.count))
        var best: [Int] = []
        var fewest = Int.max
        for _ in 0..<attempts {
            let candidate = pass(keys: keys, old: old, first: first, using: &generator)
            let bad = violations(candidate, keys: keys)
            if bad < fewest { best = candidate; fewest = bad }
            if bad == 0 { break }
        }
        return best
    }

    /// Where a shuffled list starts: a song not heard lately, if there is one.
    static func start(_ tracks: [Track], recent: [String]) -> Int {
        let heard = Set(recent)
        let fresh = tracks.indices.filter { !heard.contains(tracks[$0].videoId ?? tracks[$0].id) }
        return fresh.randomElement() ?? tracks.indices.randomElement() ?? 0
    }

    static func artistKey(_ track: Track) -> String {
        if let name = track.artists?.first?.name, !name.isEmpty { return ArtistName.key(name) }
        if let name = track.artist, !name.isEmpty { return ArtistName.key(name) }
        // An unknown artist is not the same artist as another unknown one.
        return "\u{0}" + track.id
    }

    static func violations(_ order: [Int], keys: [String]) -> Int {
        var count = 0
        for i in order.indices {
            let from = max(order.startIndex, i - (window - 1))
            if order[from..<i].contains(where: { keys[$0] == keys[order[i]] }) { count += 1 }
        }
        return count
    }

    private static func pass<G: RandomNumberGenerator>(keys: [String], old: [Bool], first: Int, using generator: inout G) -> [Int] {
        var pool = keys.indices.filter { $0 != first }.shuffled(using: &generator)
        var left: [String: Int] = [:]
        for i in pool { left[keys[i], default: 0] += 1 }
        var result = [first]
        var fresh = pool.filter { !old[$0] }.count
        while !pool.isEmpty {
            let slots = pool.count
            let late = result.count >= keys.count / 2 || fresh == 0
            let near = Set(result.suffix(window - 1).map { keys[$0] })
            var chosen: Int?
            // An artist with so many songs left that waiting would force a repeat goes first.
            var urgent = 0
            for (position, i) in pool.enumerated() where (late || !old[i]) && !near.contains(keys[i]) {
                let remaining = left[keys[i]] ?? 0
                if (remaining - 1) * window + 1 >= slots, remaining > urgent {
                    urgent = remaining
                    chosen = position
                }
                if chosen == nil && urgent == 0 { chosen = position }
            }
            // Nothing keeps the rule: take an allowed song whose artist was heard longest ago.
            if chosen == nil {
                var farthest = -1
                for (position, i) in pool.enumerated() where late || !old[i] {
                    let distance = result.lastIndex { keys[$0] == keys[i] }.map { result.count - $0 } ?? result.count + 1
                    if distance > farthest { farthest = distance; chosen = position }
                }
            }
            let picked = pool.remove(at: chosen ?? 0)
            left[keys[picked], default: 1] -= 1
            if !old[picked] { fresh -= 1 }
            result.append(picked)
        }
        return result
    }
}
