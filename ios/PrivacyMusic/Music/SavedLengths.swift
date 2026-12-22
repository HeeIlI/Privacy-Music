import Foundation

/// The true length of songs by video id, as YouTube stated it for the audio format that was fetched. A file saved
/// for offline use carries a container that can claim twice this length, so the number must travel with the id.
/// Kept when the file is removed (it stays true for the video id). The oldest entries go first.
final class LengthStore: @unchecked Sendable {
    private struct Entry: Codable { var id: String; var seconds: Double }

    private let file: URL
    private let limit: Int
    private let lock = NSLock()
    private var entries: [Entry]
    private var index: [String: Double]

    init(file: URL, limit: Int = 3000) {
        self.file = file
        self.limit = limit
        let loaded = ((try? Storage.read([Entry].self, from: file)) ?? nil) ?? []
        entries = loaded
        index = Dictionary(loaded.map { ($0.id, $0.seconds) }, uniquingKeysWith: { _, new in new })
    }

    func get(_ id: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return index[id]
    }

    func set(_ id: String, _ seconds: Double) {
        guard !id.isEmpty, seconds.isFinite, seconds > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        guard index[id] != seconds else { return }
        entries.removeAll { $0.id == id }
        entries.append(Entry(id: id, seconds: seconds))
        index[id] = seconds
        while entries.count > limit { index[entries.removeFirst().id] = nil }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Storage.write(data, to: file)
    }
}

enum SavedLengths {
    static let store = LengthStore(file: Storage.root.appendingPathComponent("lengths.json"))
    static func get(_ id: String) -> Double? { store.get(id) }
    static func set(_ id: String, _ seconds: Double?) { if let seconds { store.set(id, seconds) } }

    /// The number a list row shows: the measured length when it is close to the catalogue's (the same recording),
    /// otherwise the catalogue's.
    static func shown(_ id: String?, catalogue: Double?, measured: Double? = nil) -> Double? {
        guard let saved = measured ?? id.flatMap(get) else { return catalogue }
        guard let catalogue, catalogue > 0 else { return saved }
        // A number about twice the measured one is the file's container, not the song (F10).
        if catalogue >= saved * 1.8 && catalogue <= saved * 2.6 { return saved }
        return abs(saved - catalogue) <= catalogue * 0.25 ? saved : catalogue
    }
}
