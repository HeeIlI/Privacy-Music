#if PM_DIAGNOSTICS
import Foundation

/// The log on disk, so that what happened before a restart is still in the report. Lines are written by a
/// background queue in batches; never titles, addresses or ids (the lines are already cleaned by DiagLog).
/// `current.log` holds this launch; at the next launch it moves into `previous.log`, which keeps the newest part.
final class DiagJournal: @unchecked Sendable {
    static let limit = 600_000

    static var standardFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "music.diag", qos: .utility)
    private let folder: URL
    private let current: URL
    private let previous: URL
    private let stamp = DateFormatter()
    // Touched on `queue` only.
    private var pending: [String] = []
    private var scheduled = false
    private var heldUntil = Date.distantPast

    init(folder: URL = DiagJournal.standardFolder) {
        self.folder = folder
        current = folder.appendingPathComponent("current.log")
        previous = folder.appendingPathComponent("previous.log")
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "MM-dd HH:mm:ss"
        queue.async { self.rotate() }
    }

    /// `line` is "kind key=value …"; the wall-clock time is added here.
    func append(_ line: String, at date: Date, urgent: Bool) {
        queue.async {
            self.pending.append(self.stamp.string(from: date) + " " + line)
            if urgent {
                self.write()
            } else if !self.scheduled {
                self.scheduled = true
                self.writeLater()
            }
        }
    }

    private func writeLater() {
        queue.asyncAfter(deadline: .now() + 1) {
            if Date() < self.heldUntil { self.writeLater() } else { self.write() }
        }
    }

    /// No writing of ordinary lines for up to `seconds` (a song is starting); zero ends the wait.
    func hold(_ seconds: Double) {
        queue.async { self.heldUntil = Date().addingTimeInterval(seconds) }
    }

    func flush() {
        queue.sync { write() }
    }

    /// What earlier launches recorded, oldest first.
    func earlier() -> [String] {
        queue.sync { Self.lines(previous) }
    }

    func clear() {
        queue.sync {
            pending = []
            try? FileManager.default.removeItem(at: current)
            try? FileManager.default.removeItem(at: previous)
        }
    }

    private func rotate() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = folder
        try? url.setResourceValues(values)
        let last = Self.lines(current)
        guard !last.isEmpty else { return }
        save(Self.newest(Self.lines(previous) + last), to: previous)
        try? FileManager.default.removeItem(at: current)
    }

    private func write() {
        scheduled = false
        guard !pending.isEmpty else { return }
        let data = Data((pending.joined(separator: "\n") + "\n").utf8)
        pending = []
        guard let handle = try? FileHandle(forWritingTo: current) else {
            // The first write creates the file; it stays writable while the phone is locked and music plays.
            try? data.write(to: current, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return
        }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return }
        try? handle.write(contentsOf: data)
        if size > UInt64(Self.limit * 2) { save(Self.newest(Self.lines(current)), to: current) }
    }

    private func save(_ lines: [String], to file: URL) {
        try? Data((lines.joined(separator: "\n") + "\n").utf8)
            .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func lines(_ file: URL) -> [String] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// The last lines that fit into `limit` bytes.
    static func newest(_ lines: [String], limit: Int = DiagJournal.limit) -> [String] {
        var bytes = 0
        var first = lines.count
        while first > 0 {
            bytes += lines[first - 1].utf8.count + 1
            if bytes > limit { break }
            first -= 1
        }
        let kept = Array(lines[first...])
        // The cut must not leave a launch without its build.
        func opens(_ line: String) -> Bool { line.contains(" session build=") || line.contains(" launch build=") }
        if first > 0, let head = lines[..<first].last(where: opens), !(kept.first.map(opens) ?? false) {
            return [head] + kept
        }
        return kept
    }
}
#endif
