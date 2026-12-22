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

    func set(_ url: String, for key: String) {
        guard !key.isEmpty, !url.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard entries.last?.key != key || entries.last?.url != url else { return }
        entries.removeAll { $0.key == key }
        entries.append(Entry(key: key, url: url))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Storage.write(data, to: file)
    }
}
