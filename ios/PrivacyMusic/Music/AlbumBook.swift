import Foundation

/// Which album a song belongs to, learned from every YouTube page that says so. A song played from a list that
/// does not name the album (a shelf, Downloads, a radio) still joins its neighbour without a gap or a fade.
final class AlbumBook: @unchecked Sendable {
    static let shared = AlbumBook()
    static let limit = 5000
    private static let key = "album.book"
    static let orderLimit = 400
    private static let orderKey = "album.order"

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var albums: [String: [String]]
    /// The track order of albums whose page was read, the oldest first: each is the album's key, then its songs.
    private var orders: [[String]]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        albums = defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
        orders = defaults.array(forKey: Self.orderKey) as? [[String]] ?? []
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

    func learnOrder(albumID: String, ids: [String]) {
        guard !albumID.isEmpty, ids.count > 1 else { return }
        let entry = ["i:" + albumID] + ids
        lock.lock()
        defer { lock.unlock() }
        guard !orders.contains(entry) else { return }
        orders.removeAll { $0.first == entry[0] }
        orders.append(entry)
        if orders.count > Self.orderLimit { orders.removeFirst(orders.count - Self.orderLimit) }
        defaults.set(orders, forKey: Self.orderKey)
    }

    /// Whether `b` is the song right after `a` on the album both belong to; false when the order is known and it
    /// is not; nil when no order is known. Albums count by id only: names like "Greatest Hits" are shared.
    func neighbours(_ a: Track, _ b: Track) -> Bool? {
        guard let first = a.videoId, let second = b.videoId else { return nil }
        let shared = keys(for: a).intersection(keys(for: b)).filter { $0.hasPrefix("i:") }
        lock.lock()
        defer { lock.unlock() }
        var known = false
        for entry in orders where shared.contains(entry.first ?? "") {
            known = true
            let songs = entry.dropFirst()
            if zip(songs, songs.dropFirst()).contains(where: { $0 == first && $1 == second }) { return true }
        }
        return known ? false : nil
    }

    /// The id of an album both songs belong to whose order has not been read yet.
    func unreadAlbum(_ a: Track, _ b: Track) -> String? {
        let shared = keys(for: a).intersection(keys(for: b)).filter { $0.hasPrefix("i:") }
        lock.lock()
        defer { lock.unlock() }
        return shared.sorted().first { key in !orders.contains { $0.first == key } }.map { String($0.dropFirst(2)) }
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
