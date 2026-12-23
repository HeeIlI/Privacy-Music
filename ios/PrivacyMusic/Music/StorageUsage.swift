import Foundation

/// What the app's space is made of. Each folder is counted on its own, so no number holds another (SG2).
enum StorageCategory: String, CaseIterable, Identifiable {
    case downloads, trip, audio, covers, temporary
    var id: String { rawValue }
    /// Cleared by default: caches only, never what the person chose to keep.
    static let preselected: Set<StorageCategory> = [.audio, .covers, .temporary]

    var title: String {
        switch self {
        case .downloads: return T("Завантажені пісні")
        case .trip: return T("У дорогу")
        case .audio: return T("Кеш аудіо")
        case .covers: return T("Обкладинки")
        case .temporary: return T("Тимчасові файли")
        }
    }
}

struct StorageFolders {
    var downloads = Storage.downloads
    var trip = TripCache.directory
    var audio = AheadCache.directory
    var covers = Storage.imageCache
    var pinned = Storage.pinnedCovers
    var temporary: [URL] = [
        Storage.playerJSCache,
        FileManager.default.temporaryDirectory,
        Storage.imageCache.deletingLastPathComponent().appendingPathComponent("home-snapshot.json"),
        Storage.imageCache.deletingLastPathComponent().appendingPathComponent("home-shelves.json"),
    ]
    /// Automatic cleaning leaves the pinned covers, which only the person may remove (N1).
    var keepsPinned = false
    /// Automatic cleaning leaves temporary files changed after this: one may still be being written (N2).
    var sparesNewerThan: Date?

    func urls(_ category: StorageCategory) -> [URL] {
        switch category {
        case .downloads: return [downloads]
        case .trip: return [trip]
        case .audio: return [audio]
        case .covers: return keepsPinned ? [covers] : [covers, pinned]
        case .temporary: return temporary
        }
    }
}

enum StorageUsage {
    /// The bytes of a file, or of everything in a folder.
    static func bytes(_ url: URL) -> Int {
        let fm = FileManager.default
        var folder: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &folder) else { return 0 }
        guard folder.boolValue else {
            return (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        let children = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return children.reduce(0) { $0 + bytes($1) }
    }

    static func measure(_ folders: StorageFolders = StorageFolders()) -> [StorageCategory: Int] {
        var result: [StorageCategory: Int] = [:]
        for category in StorageCategory.allCases {
            result[category] = folders.urls(category).reduce(0) { $0 + bytes($1) }
        }
        return result
    }

    /// Deletes a cache category's files. Files of the songs in `keeping` (the playing and next ones) stay.
    /// Downloads are not handled here: their catalogue belongs to `Downloads`.
    static func clean(_ category: StorageCategory, keeping: Set<String>, folders: StorageFolders = StorageFolders()) throws {
        guard category != .downloads else { return }
        let fm = FileManager.default
        for url in folders.urls(category) {
            var folder: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &folder) else { continue }
            guard folder.boolValue else { try fm.removeItem(at: url); continue }
            for file in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                if keeping.contains(file.deletingPathExtension().lastPathComponent) { continue }
                if category == .temporary, let cut = folders.sparesNewerThan,
                   let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   changed > cut { continue }
                try? fm.removeItem(at: file)
            }
        }
    }
}

/// The cache limit and automatic cleaning (SG3). Without a choice everything behaves as before.
enum CacheSettings {
    static let limitKey = "phone.cacheLimit"
    static let autoKey = "phone.cacheAutoClean"
    static let stampKey = "phone.lastAutoClean"
    /// In MB; 0 = no limit.
    static let choices = [430, 1000, 2000, 5000, 0]

    static func limit(_ defaults: UserDefaults = .standard) -> Int {
        defaults.object(forKey: limitKey) as? Int ?? 430
    }

    /// What songs saved ahead may take; covers keep their own 128 MiB.
    static func audioLimit(_ defaults: UserDefaults = .standard) -> Int {
        let chosen = limit(defaults)
        if chosen == 0 { return Int.max / 2 }
        return chosen == 430 ? 300_000_000 : chosen * 1_000_000 - 134_000_000
    }

    /// Days between cleanings: 0 = never.
    static func autoDays(_ defaults: UserDefaults = .standard) -> Int { defaults.integer(forKey: autoKey) }

    /// The first check only starts the count.
    static func autoCleanDue(_ defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let days = autoDays(defaults)
        guard days > 0 else { return false }
        guard let last = defaults.object(forKey: stampKey) as? Date else {
            defaults.set(now, forKey: stampKey)
            return false
        }
        return now.timeIntervalSince(last) >= Double(days) * 86_400
    }
}
