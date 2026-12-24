import CryptoKit
import Foundation

/// The maps of analysed songs, one small file each. They stay on this phone: not backed up, not synced.
struct TrackMapStore: Sendable {
    static let limit = 2000
    let folder: URL
    let limit: Int

    init(folder: URL = URL.applicationSupportDirectory.appendingPathComponent("MixMaps", isDirectory: true),
         limit: Int = TrackMapStore.limit) {
        self.folder = folder
        self.limit = limit
    }

    /// `key`: the video id, or the path of an imported file.
    func url(for key: String) -> URL {
        let plain = !key.isEmpty && key.count <= 64 && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        let name = plain ? key : Insecure.SHA1.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".json")
    }

    /// nil when there is none, it cannot be read, or an older analysis made it.
    func map(for key: String) -> TrackMap? {
        let file = url(for: key)
        guard let data = try? Data(contentsOf: file), let map = try? JSONDecoder().decode(TrackMap.self, from: data),
              map.version == TrackMap.version else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return map
    }

    func save(_ map: TrackMap, for key: String) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            var excluded = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
            try JSONEncoder().encode(map).write(to: url(for: key), options: .atomic)
        } catch { return }
        evict()
    }

    /// The least recently used maps go first.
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
