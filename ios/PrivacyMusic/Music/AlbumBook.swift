import Foundation

/// Which album a song belongs to, learned from every YouTube page that says so. A song played from a list that
/// does not name the album (a shelf, Downloads, a radio) still joins its neighbour without a gap or a fade.
final class AlbumBook: @unchecked Sendable {
    static let shared = AlbumBook()
    static let limit = 5000
    private static let key = "album.book"

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var albums: [String: [String]]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        albums = defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
    }

    private static func keys(id: String?, name: String?) -> [String] {
        var keys: [String] = []
        if let id, !id.isEmpty { keys.append("i:" + id) }
        if let name, !name.isEmpty { keys.append("n:" + name.lowercased()) }
        return keys
    }

    func learn(_ songs: [Song]) {
        lock.lock()
        defer { lock.unlock() }
        var changed = false
        for song in songs {
            let found = Self.keys(id: song.album?.id, name: song.album?.name)
            guard !found.isEmpty, albums[song.id] != found else { continue }
            if albums.count >= Self.limit, albums[song.id] == nil, let any = albums.keys.first { albums[any] = nil }
            albums[song.id] = found
            changed = true
        }
        if changed { defaults.set(albums, forKey: Self.key) }
    }

    /// Everything that names this track's album; empty = unknown.
    func keys(for track: Track) -> Set<String> {
        var keys = Set(Self.keys(id: track.albumID, name: track.album))
        if let id = track.videoId {
            lock.lock()
            keys.formUnion(albums[id] ?? [])
            lock.unlock()
        }
        return keys
    }

    func same(_ a: Track, _ b: Track) -> Bool { !keys(for: a).isDisjoint(with: keys(for: b)) }
}
