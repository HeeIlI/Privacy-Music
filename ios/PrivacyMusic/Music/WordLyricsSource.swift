import Foundation

/// Lyrics timed word by word from Better Lyrics (api.betterlyrics.org) and NetEase (music.163.com), opt-in like on
/// Android (LyricsRepo.kt): sends only the song's title, artists, album and length. No account, no identifiers.
actor WordLyricsSource {
    static let shared = WordLyricsSource()
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "phone.wordLyrics") }

    private var cache: [String: PhoneLyrics] = [:]
    private var misses = Set<String>()

    func lyrics(id: String, title: String, artists: [String], album: String?, duration: Double?) async -> PhoneLyrics? {
        if let hit = cache[id] { return hit }
        if misses.contains(id) { return nil }
        guard let first = artists.first, !first.isEmpty else { return nil }
        async let better = betterLyrics(title: title, artists: artists, album: album ?? "", duration: duration)
        async let other = netease(title: title, artist: first, duration: duration)
        var found = await better
        if found?.hasWords != true { found = await other }
        if let found, found.hasWords {
            if cache.count >= 60 { cache.removeAll() }
            cache[id] = found
            return found
        }
        // A panel closed in the middle is not an answer: ask again next time.
        if !Task.isCancelled {
            if misses.count >= 500 { misses.removeAll() }
            misses.insert(id)
        }
        return nil
    }

    func clear() { cache.removeAll(); misses.removeAll() }

    /// Better Lyrics keeps what its YouTube Music extension has played, under the title, artist, album and length
    /// YouTube Music shows — which is what we have, so the first question usually hits.
    private func betterLyrics(title: String, artists: [String], album: String, duration: Double?) async -> PhoneLyrics? {
        guard let first = artists.first else { return nil }
        let all = artists.joined(separator: ", ")
        var asks = [(all, album)]
        if !album.isEmpty { asks.append((all, "")) }
        if first != all { asks.append((first, album)) }
        for (artist, name) in asks {
            var items = [URLQueryItem(name: "s", value: title.trimmingCharacters(in: .whitespaces)),
                         URLQueryItem(name: "a", value: artist), URLQueryItem(name: "al", value: name)]
            if let duration, duration > 0, let whole = Int(exactly: duration.rounded()) { items.append(URLQueryItem(name: "d", value: String(whole))) }
            let answer: [String: Any]
            do { answer = try await ask("https://api.betterlyrics.org/getLyrics", items) }
            catch let error as Net.HTTPError where error.code == 401 || error.code == 404 { continue } // not under this name
            catch { return nil } // busy or down: the next service
            if let score = (answer["score"] as? NSNumber)?.doubleValue, score < 0.6 { continue }
            let rows = WordLyricsFormat.ttmlToLRC(answer["ttml"] as? String ?? "")
            if let found = Self.timed(rows, source: "Better Lyrics") { return found }
        }
        return nil
    }

    /// NetEase Cloud Music: the song with this title, by this artist, of this length (±3 s), and its word timing.
    private func netease(title: String, artist: String, duration: Double?) async -> PhoneLyrics? {
        let name = LRCLib.clean(title)
        let search = [URLQueryItem(name: "type", value: "1"), URLQueryItem(name: "offset", value: "0"),
                      URLQueryItem(name: "limit", value: "10"), URLQueryItem(name: "s", value: artist + " " + name)]
        guard let answer = try? await ask("https://music.163.com/api/cloudsearch/pc", search, netease: true),
              let songs = (answer["result"] as? [String: Any])?["songs"] as? [[String: Any]] else { return nil }
        let want = Self.squash(name)
        let who = Self.squash(artist)
        func off(_ song: [String: Any]) -> Double {
            guard let duration, duration > 0 else { return 0 }
            return abs(((song["dt"] as? NSNumber)?.doubleValue ?? 0) / 1000 - duration)
        }
        let best = songs.filter { song in
            Self.squash(song["name"] as? String ?? "") == want && off(song) <= 3
                && (song["ar"] as? [[String: Any]] ?? []).contains { Self.squash($0["name"] as? String ?? "") == who }
        }.min { off($0) < off($1) }
        guard let id = (best?["id"] as? NSNumber)?.int64Value else { return nil }
        var items = [URLQueryItem(name: "id", value: String(id))]
        items += ["lv", "kv", "tv", "rv", "yv", "ytv", "yrv"].map { URLQueryItem(name: $0, value: "-1") }
        guard let lyric = try? await ask("https://music.163.com/api/song/lyric/v1", items, netease: true),
              let yrc = (lyric["yrc"] as? [String: Any])?["lyric"] as? String, !WordLyricsFormat.rushed(yrc),
              let found = Self.timed(WordLyricsFormat.yrcToLRC(yrc), source: "NetEase") else { return nil }
        // A row that only names the song ("Обійми - Океан Ельзи") is not sung.
        let sung = found.lines.filter { Self.squash($0.text) != want + who && Self.squash($0.text) != who + want }
        return sung.isEmpty ? nil : PhoneLyrics(lines: sung, source: found.source)
    }

    private func ask(_ address: String, _ items: [URLQueryItem], netease: Bool = false) async throws -> [String: Any] {
        guard var parts = URLComponents(string: address) else { throw URLError(.badURL) }
        parts.queryItems = items
        // URLComponents leaves "+" as it is, and a server reads it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("PrivacyMusic (iOS)", forHTTPHeaderField: "User-Agent")
        if netease { request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer") }
        let data = try await Net.data(request, for: .wordLyrics)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return object
    }

    /// Timed rows (word by word where the service has it), three or more.
    private static func timed(_ lrc: String, source: String) -> PhoneLyrics? {
        let rows = lrc.components(separatedBy: "\n").filter { !$0.isEmpty }
        guard let lines = PhoneLyrics.stamped(rows), lines.count >= 3 else { return nil }
        return PhoneLyrics(lines: lines, source: source)
    }

    /// Letters and digits only, lower case: "Don't Stop (Remastered)" and "dont stop" compare equal.
    private static func squash(_ s: String) -> String {
        LRCLib.clean(s).filter { $0.isLetter || $0.isNumber }.lowercased()
    }
}
