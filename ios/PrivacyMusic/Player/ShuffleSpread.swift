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
        // Artists as numbers: the passes below only index arrays, so a queue of thousands stays quick.
        var numbers: [String: Int] = [:]
        let artists = keys.map { key -> Int in
            if let known = numbers[key] { return known }
            numbers[key] = numbers.count
            return numbers.count - 1
        }
        // One artist only: there is nothing to spread.
        if numbers.count == 1 {
            return [first] + tracks.indices.filter { $0 != first }.shuffled(using: &generator)
        }
        let heard = Set(recent)
        let old = tracks.map { heard.contains($0.videoId ?? $0.id) }
        // A greedy pass can paint itself into a corner at the end of a queue: a few more tries for short ones.
        let attempts = tracks.count > 300 ? 1 : max(1, min(12, 2400 / tracks.count))
        var best: [Int] = []
        var fewest = Int.max
        for _ in 0..<attempts {
            let candidate = pass(artists: artists, count: numbers.count, old: old, first: first, using: &generator)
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

    /// Works by artist, not by song: each step looks at every artist's next song only, so a long queue of one or
    /// two artists costs no more than a short one.
    private static func pass<G: RandomNumberGenerator>(artists: [Int], count: Int, old: [Bool], first: Int,
                                                       using generator: inout G) -> [Int] {
        let pool = artists.indices.filter { $0 != first }.shuffled(using: &generator)
        // Each artist's places in the shuffled pool, the earliest one last so it pops cheaply.
        var new = [[Int]](repeating: [], count: count)
        var heard = [[Int]](repeating: [], count: count)
        var fresh = 0
        for place in pool.indices.reversed() {
            let song = pool[place]
            if old[song] {
                heard[artists[song]].append(place)
            } else {
                new[artists[song]].append(place)
                fresh += 1
            }
        }
        var alive = (0..<count).filter { !new[$0].isEmpty || !heard[$0].isEmpty }
        /// Where each artist was last placed in the result.
        var lastAt = [Int?](repeating: nil, count: count)
        lastAt[artists[first]] = 0
        var result = [first]
        while result.count < artists.count {
            let slots = artists.count - result.count
            let late = result.count >= artists.count / 2 || fresh == 0
            var chosen: (artist: Int, place: Int)?
            var urgent = 0
            // Nothing keeps the rule: the allowed artist heard longest ago.
            var fallback: (artist: Int, place: Int, distance: Int)?
            for artist in alive {
                var place = new[artist].last ?? Int.max
                if late, let other = heard[artist].last, other < place { place = other }
                if place == Int.max { continue }
                let distance = lastAt[artist].map { result.count - $0 } ?? result.count + 1
                if distance < window {
                    if let best = fallback, distance < best.distance || (distance == best.distance && place > best.place) { continue }
                    fallback = (artist, place, distance)
                    continue
                }
                let remaining = new[artist].count + heard[artist].count
                // An artist with so many songs left that waiting would force a repeat goes first.
                if (remaining - 1) * window + 1 >= slots,
                   remaining > urgent || (remaining == urgent && place < (chosen?.place ?? Int.max)) {
                    urgent = remaining
                    chosen = (artist, place)
                } else if urgent == 0, place < (chosen?.place ?? Int.max) {
                    chosen = (artist, place)
                }
            }
            guard let next = chosen ?? fallback.map({ (artist: $0.artist, place: $0.place) }) else { break }
            if new[next.artist].last == next.place {
                new[next.artist].removeLast()
                fresh -= 1
            } else {
                heard[next.artist].removeLast()
            }
            if new[next.artist].isEmpty && heard[next.artist].isEmpty { alive.removeAll { $0 == next.artist } }
            lastAt[next.artist] = result.count
            result.append(pool[next.place])
        }
        return result
    }
}
