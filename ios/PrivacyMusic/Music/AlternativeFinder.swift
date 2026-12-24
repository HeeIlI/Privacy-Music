import Foundation

/// Another upload of a song YouTube will not serve without signing in (age check, "confirm you're not a bot").
/// The check itself is never bypassed: a different public version is searched for by title, artist and length.
/// Found versions are remembered, so the next time there is no wait.
actor AlternativeFinder {
    static let shared = AlternativeFinder(file: Storage.root.appendingPathComponent("alternatives.json"))
    static let limit = 300

    private struct Entry: Codable { var id: String; var song: Song }
    private let file: URL
    private var entries: [Entry]
    /// Versions that asked for a sign-in in this launch: never offered as a replacement (A↔B, 24.12).
    private var restricted: Set<String> = []

    init(file: URL) {
        self.file = file
        entries = ((try? Storage.read([Entry].self, from: file)) ?? nil) ?? []
    }

    /// The same title by one of the same artists, about as long. Audio versions first; a video only when the
    /// length differs by 5 s at most.
    static func pick(_ candidates: [Song], for track: Track, excluding: Set<String> = []) -> Song? {
        let title = LRCLib.clean(track.title).lowercased()
        let artists = ArtistName.key(track.displayArtist)
        func seconds(_ song: Song) -> Double? { LengthBook.shared.seconds(for: song) }
        func distance(_ song: Song) -> Double? {
            guard let a = seconds(song), let b = LengthBook.shared.seconds(for: track) else { return nil }
            return abs(a - b)
        }
        // A replacement nobody chose must pass the filter, unless the song itself was chosen despite it.
        let choice = RussianFilter.shared.blocks(track) ? candidates : RussianFilter.shared.allowed(candidates)
        let matching = choice.filter { song in
            song.id != track.videoId && !excluding.contains(song.id) && LRCLib.clean(song.title).lowercased() == title
                && song.artists.contains { artists.contains(ArtistName.key($0.name)) }
        }
        if let audio = matching.first(where: { !$0.isVideo && (distance($0) ?? 0) <= 8 }) { return audio }
        return matching.first { $0.isVideo && distance($0).map { $0 <= 5 } == true }
    }

    func cached(_ id: String) -> Song? { entries.first { $0.id == id }?.song }

    func remember(_ song: Song, for id: String) {
        entries.removeAll { $0.id == id }
        entries.append(Entry(id: id, song: song))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Storage.write(data, to: file)
    }

    /// A version YouTube would not serve without a sign-in: it is dropped from the remembered replacements and
    /// is never picked again in this launch.
    func noteRestricted(_ id: String) {
        guard restricted.insert(id).inserted else { return }
        let before = entries.count
        entries.removeAll { $0.song.id == id }
        guard entries.count != before, let data = try? JSONEncoder().encode(entries) else { return }
        try? Storage.write(data, to: file)
    }

    /// `excluding`: versions already tried for this place in the queue; they are never returned.
    func find(_ track: Track, excluding tried: Set<String> = []) async -> Song? {
        guard let id = track.videoId else { return nil }
        let excluded = tried.union(restricted).union([id])
        if let hit = cached(id), !excluded.contains(hit.id),
           RussianFilter.shared.blocks(track) || !RussianFilter.shared.blocks(hit) { return hit }
        guard !PhonePolicy.offline else { return nil }
        let query = [track.artist, track.title].compactMap { $0 }.joined(separator: " ")
        guard let shelves = try? await YTMusic.shared.search(query),
              let found = Self.pick(shelves.flatMap(\.items).compactMap(\.song), for: track, excluding: excluded)
        else { return nil }
        remember(found, for: id)
        return found
    }
}
