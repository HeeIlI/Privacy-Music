import Foundation

/// Synced lyrics from LRCLIB (lrclib.net), opt-in like on Android (LyricsRepo.kt): sends only the song's
/// title, artist, album and length. No account, no identifiers.
actor LRCLib {
    static let shared = LRCLib()
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "phone.lrclib") }

    private struct Hit: Decodable {
        let duration: Double?
        let syncedLyrics: String?
        let plainLyrics: String?
    }
    private var cache: [String: PhoneLyrics] = [:]
    private var misses = Set<String>()

    func lyrics(id: String, title: String, artist: String, album: String?, duration: Double?) async -> PhoneLyrics? {
        if let hit = cache[id] { return hit }
        if misses.contains(id) { return nil }
        let name = Self.clean(title)
        var get = URLComponents(string: "https://lrclib.net/api/get")!
        get.queryItems = [URLQueryItem(name: "track_name", value: name), URLQueryItem(name: "artist_name", value: artist)]
        if let duration, duration > 0 { get.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        var found: PhoneLyrics?
        var plain: PhoneLyrics?
        if let url = get.url, let hit: Hit = await fetch(url) { found = Self.synced(hit); plain = Self.plain(hit) }
        if found == nil {
            var search = URLComponents(string: "https://lrclib.net/api/search")!
            search.queryItems = [URLQueryItem(name: "q", value: artist + " " + name)]
            if let url = search.url, let hits: [Hit] = await fetch(url) {
                let length = duration ?? 0
                let near = hits.filter { length <= 0 || abs(($0.duration ?? 0) - length) <= Self.tolerance } // length-ok: LRCLib hit length
                    .sorted { abs(($0.duration ?? 0) - length) < abs(($1.duration ?? 0) - length) } // length-ok: LRCLib hit length
                found = near.lazy.compactMap(Self.synced).first
                if plain == nil { plain = near.lazy.compactMap(Self.plain).first }
            }
        }
        // Plain text is a fallback: it is returned only when there is nothing synced.
        if let found = found ?? plain {
            if cache.count >= 60 { cache.removeAll() }
            cache[id] = found
        } else { misses.insert(id) }
        return found
    }

    func clear() { cache.removeAll(); misses.removeAll() }

    private func fetch<T: Decodable>(_ url: URL) async -> T? {
        var request = URLRequest(url: url)
        request.setValue("PrivacyMusic (iOS)", forHTTPHeaderField: "User-Agent")
        guard let data = try? await Net.data(request, for: .lyrics) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func synced(_ hit: Hit) -> PhoneLyrics? {
        guard let text = hit.syncedLyrics, !text.isEmpty else { return nil }
        let rows = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let lines = PhoneLyrics.stamped(rows), lines.count >= 2 else { return nil }
        return PhoneLyrics(lines: lines, source: "LRCLIB")
    }

    private static func plain(_ hit: Hit) -> PhoneLyrics? {
        let rows = (hit.plainLyrics ?? "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard rows.count >= 2 else { return nil }
        return PhoneLyrics(lines: rows.map { PhoneLyrics.Line(text: $0, start: nil) }, source: "LRCLIB")
    }

    /// Another recording of the song is usually timed differently.
    private static let tolerance = 2.0

    /// Same cleanup as Android: drop (feat. …), [Remastered], " - Live" etc.
    static func clean(_ title: String) -> String {
        let pattern = #"\(.*?\)|\[.*?\]|\s-\s.*(remaster|version|live|edit|mix).*"#
        let stripped = title.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        return stripped.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
