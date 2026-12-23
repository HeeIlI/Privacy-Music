import Foundation

/// F38: where an artist's photo is, kept on disk. The address of an artist who was not chosen at the start lived
/// only in memory, so after a restart the circles showed initials until YouTube was asked again.
final class ArtistPortraits: @unchecked Sendable {
    private struct Entry: Codable { var key: String; var url: String }

    static let shared = ArtistPortraits(file: Storage.root.appendingPathComponent("portraits.json"))

    private let file: URL
    private let limit: Int
    private let lock = NSLock()
    /// Oldest first: what is shown moves to the end.
    private var entries: [Entry]
    private let writes = DispatchQueue(label: "music.portraits.writes", qos: .utility)
    private var pending = false

    init(file: URL, limit: Int = 2000) {
        self.file = file
        self.limit = limit
        entries = ((try? Storage.read([Entry].self, from: file)) ?? nil) ?? []
    }

    func url(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return entries.last { $0.key == key }?.url
    }

    /// Called for every circle that appears, so the file is written later, off the main thread, and only when an
    /// address is new: the order alone is not worth a write.
    func set(_ url: String, for key: String) {
        guard !key.isEmpty, !url.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard entries.last?.key != key || entries.last?.url != url else { return }
        let known = entries.last { $0.key == key }?.url == url
        entries.removeAll { $0.key == key }
        entries.append(Entry(key: key, url: url))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        guard !known, !pending else { return }
        pending = true
        writes.asyncAfter(deadline: .now() + 1) { [weak self] in self?.write() }
    }

    /// Writes what is waiting now (leaving the app, tests).
    func flush() { writes.sync { write() } }

    private func write() {
        lock.lock()
        let snapshot = pending ? entries : nil
        pending = false
        lock.unlock()
        guard let snapshot, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Storage.write(data, to: file)
    }
}
