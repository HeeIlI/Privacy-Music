import Foundation

/// A daily copy of likes and playlists inside the app, in the same format as "Export unencrypted" (.json).
/// It protects against a damaged library file or a mistaken delete, not against losing the phone.
enum LibrarySnapshots {
    static let keep = 5
    static var directory: URL { PhoneProfile.currentDirectory.appendingPathComponent("Snapshots", isDirectory: true) }

    struct Entry: Identifiable {
        let url: URL
        let date: Date
        var id: URL { url }
    }

    /// Newest first. File names are "library-<unix seconds>.json".
    static func list(in folder: URL = directory) -> [Entry] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> Entry? in
            guard name.hasPrefix("library-"), name.hasSuffix(".json"),
                  let seconds = Double(name.dropFirst(8).dropLast(5)) else { return nil }
            return Entry(url: folder.appendingPathComponent(name), date: Date(timeIntervalSince1970: seconds))
        }.sorted { $0.date > $1.date }
    }

    static func isDue(last: Date?, now: Date) -> Bool { last.map { now.timeIntervalSince($0) >= 86_400 } ?? true }

    @MainActor static func saveIfDue(_ music: MusicLibrary, now: Date = Date()) {
        let folder = directory
        guard music.libraryWritable, !(music.liked.isEmpty && music.playlists.isEmpty),
              isDue(last: list(in: folder).first?.date, now: now) else { return }
        let snapshot = BackupLibrary(music)
        Task.detached(priority: .utility) {
            guard let data = try? Backup.export(snapshot, protection: .plain) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("library-\(Int(now.timeIntervalSince1970)).json")
            try? Storage.write(data, to: file)
            for old in list(in: folder).dropFirst(keep) { try? FileManager.default.removeItem(at: old.url) }
        }
    }
}
