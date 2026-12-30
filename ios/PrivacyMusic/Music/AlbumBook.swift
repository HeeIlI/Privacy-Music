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
    /// Saves run here, never under `lock`: a write to UserDefaults wakes SwiftUI's observers on the writing thread,
    /// and a view body reading this book waits on `lock` while it holds SwiftUI's own lock (build 1375 hung).
    private let saves = DispatchQueue(label: "AlbumBook.saves", qos: .utility)
    private var revision = 0          // under `lock`
    private var savedAlbums = 0       // only on `saves`
    private var savedOrders = 0       // only on `saves`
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
        var changed = false
        for song in songs {
            let found = Self.keys(id: song.album?.id, name: song.album?.name)
            guard !found.isEmpty, albums[song.id] != found else { continue }
            if albums.count >= Self.limit, albums[song.id] == nil, let any = albums.keys.first { albums[any] = nil }
            albums[song.id] = found
            changed = true
        }
        revision += 1
        let number = revision, snapshot = changed ? albums : nil
        lock.unlock()
        guard let snapshot else { return }
        saves.async { [self] in
            guard number > savedAlbums else { return }   // an older snapshot never replaces a newer one
            savedAlbums = number
            defaults.set(snapshot, forKey: Self.key)
        }
    }

    func learnOrder(albumID: String, ids: [String]) {
        guard !albumID.isEmpty, ids.count > 1 else { return }
        let entry = ["i:" + albumID] + ids
        lock.lock()
        guard !orders.contains(entry) else {
            lock.unlock()
            return
        }
        orders.removeAll { $0.first == entry[0] }
        orders.append(entry)
        if orders.count > Self.orderLimit { orders.removeFirst(orders.count - Self.orderLimit) }
        revision += 1
        let number = revision, snapshot = orders
        lock.unlock()
        saves.async { [self] in
            guard number > savedOrders else { return }
            savedOrders = number
            defaults.set(snapshot, forKey: Self.orderKey)
        }
    }

    /// For tests: the saves asked for so far are in the defaults. Never call it while drawing a view.
    func flush() { saves.sync {} }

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

    /// Whether `b`, following `a` in the queue, runs on from it: the read order decides; before it is read,
    /// `unknownOrder` lets two songs of one album id join.
    func joins(_ a: Track, _ b: Track, unknownOrder: Bool) -> Bool {
        neighbours(a, b) ?? (unknownOrder && keys(for: a).intersection(keys(for: b)).contains { $0.hasPrefix("i:") })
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
