import Foundation

/// What was heard lately, for recommendations only: it does not depend on the encrypted statistics, so the Home
/// screen keeps following the person's taste while those are locked. Kept on this iPhone only: not in the backup
/// or in the computer sync, at most 90 days and 3000 entries. Nothing is written with statistics off or in private
/// mode (the callers never record then), and clearing history clears it.
final class TasteLog: @unchecked Sendable {
    struct Entry: Codable {
        var song: Song
        var at: Int64
        var ms: Int64
    }

    static let shared = TasteLog(file: Storage.root.appendingPathComponent("taste-log.json"))

    static let limit = 3000
    static let lifetime: Int64 = 90 * 86_400_000

    private let file: URL
    private let lock = NSLock()
    private var entries: [Entry]

    init(file: URL) {
        self.file = file
        entries = ((try? Storage.read([Entry].self, from: file)) ?? nil) ?? []
    }

    var all: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    /// The play records and songs in the form the ranking reads.
    var history: (plays: [PlayRecord], songs: [String: Song]) {
        let entries = all
        let songs = Dictionary(entries.map { ($0.song.id, $0.song) }, uniquingKeysWith: { _, new in new })
        return (entries.map { PlayRecord(song: $0.song.id, at: $0.at, ms: $0.ms) }, songs)
    }

    /// One entry per listen: a later call for the same start time replaces the length heard.
    func record(_ song: Song, at: Int64, ms: Int64) {
        lock.lock()
        defer { lock.unlock() }
        if let i = entries.lastIndex(where: { $0.at == at && $0.song.id == song.id }) {
            guard entries[i].ms < ms else { return }
            entries[i].ms = ms
        } else {
            entries.append(Entry(song: song, at: at, ms: ms))
        }
        let cutoff = at - Self.lifetime
        entries.removeAll { $0.at < cutoff }
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        save()
    }

    /// FIX-lengths: the lengths kept here were the player's numbers; only YouTube's stay.
    func cleanLengths() {
        lock.lock()
        defer { lock.unlock() }
        guard !entries.isEmpty else { return }
        for i in entries.indices {
            entries[i].song.duration = LengthBook.shared.trusted(entries[i].song.id).map { Int($0.shown.rounded()) } // length-ok: the book's number
        }
        save()
    }

    func remove(_ songID: String) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll { $0.song.id == songID }
        save()
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries = []
        try? FileManager.default.removeItem(at: file)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Storage.write(data, to: file)
    }
}
