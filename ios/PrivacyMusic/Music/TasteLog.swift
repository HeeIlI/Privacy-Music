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

    /// The main profile takes over the journal of earlier builds once; the update leaves the old file, clearing the
    /// history removes it. Other profiles start empty.
    static func local(to directory: URL, main: URL = Storage.root) -> TasteLog {
        let file = directory.appendingPathComponent("taste-log-v2.json")
        let old = directory.appendingPathComponent("taste-log.json")
        let files = FileManager.default
        let isMain = directory.standardizedFileURL.path == main.standardizedFileURL.path
        if isMain, !files.fileExists(atPath: file.path), files.fileExists(atPath: old.path) {
            try? files.copyItem(at: old, to: file)
        }
        return TasteLog(file: file, legacy: isMain ? old : nil)
    }

    static let limit = 3000
    static let lifetime: Int64 = 90 * 86_400_000

    private let file: URL
    /// The journal of earlier builds this one was taken over from.
    private let legacy: URL?
    private let lock = NSLock()
    /// Writing up to 3000 entries took place on the main thread just as the next song's cover moved (P2).
    private let disk = DispatchQueue(label: "taste-log", qos: .utility)
    private var entries: [Entry]

    init(file: URL, legacy: URL? = nil) {
        self.file = file
        self.legacy = legacy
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
        entries = []
        let destination = file, old = legacy
        disk.async {
            // The old one first: left behind alone, it would be copied over again at the next launch.
            if let old { try? FileManager.default.removeItem(at: old) }
            try? FileManager.default.removeItem(at: destination)
        }
        lock.unlock()
        flush()
    }

    /// Returns once everything recorded so far is on disk (tests).
    func flush() { disk.sync {} }

    private func save() {
        let snapshot = entries, file = file
        disk.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Storage.write(data, to: file)
        }
    }
}
