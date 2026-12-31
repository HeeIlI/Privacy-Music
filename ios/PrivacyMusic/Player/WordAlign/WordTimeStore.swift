import CryptoKit
import Foundation

/// The start and end of every word, line by line; the words themselves come from the text again.
struct WordTimes: Codable, Equatable {
    static let version = 2
    let version: Int
    /// The start of every `SongAlign.units` word; nil: this line was not found.
    let lines: [[Double]?]
    /// The end of every word, the same shape.
    let ends: [[Double]?]

    init(lines: [[Double]?], ends: [[Double]?], version: Int = WordTimes.version) {
        self.version = version
        self.lines = lines
        self.ends = ends
    }
}

/// Word times of songs, one small file each. They stay on this phone: not backed up, not synced.
struct WordTimeStore: Sendable {
    static let limit = 2000
    let folder: URL
    let limit: Int

    init(folder: URL = URL.applicationSupportDirectory.appendingPathComponent("WordTimes", isDirectory: true),
         limit: Int = WordTimeStore.limit) {
        self.folder = folder
        self.limit = limit
    }

    /// A different text or different line times make a different key.
    static func key(videoId: String, lines: [PhoneLyrics.Line]) -> String {
        let text = lines.map { "\($0.start ?? -1)|\($0.text)" }.joined(separator: "\n")
        return videoId + "-" + Insecure.SHA1.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func url(for key: String) -> URL {
        let plain = !key.isEmpty && key.count <= 64 && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        let name = plain ? key : Insecure.SHA1.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".json")
    }

    /// nil when there is none, it cannot be read, or an older way of finding words made it.
    func times(for key: String) -> WordTimes? {
        let file = url(for: key)
        guard let data = try? Data(contentsOf: file), let times = try? JSONDecoder().decode(WordTimes.self, from: data),
              times.version == WordTimes.version else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return times
    }

    func save(_ times: WordTimes, for key: String) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            var excluded = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
            try JSONEncoder().encode(times).write(to: url(for: key), options: .atomic)
        } catch { return }
        evict()
    }

    /// The least recently used go first.
    private func evict() {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > limit else { return }
        let dated = files.map { file -> (URL, Date) in
            (file, (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.sorted { $0.1 < $1.1 }
        for (file, _) in dated.prefix(files.count - limit) { try? manager.removeItem(at: file) }
    }
}
