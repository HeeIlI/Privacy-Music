import Foundation

/// A saved copy of a YouTube Music song, wherever it is: downloads, then the trip cache, then songs saved ahead.
enum OfflineAudio {
    nonisolated static func file(_ id: String) -> URL? {
        Downloads.localFile(id) ?? TripCache.local(id) ?? AheadCache.local(id)
    }

    private nonisolated static let mark = "phone.recording"

    /// Says whose audio the bytes of this file are.
    nonisolated static func mark(_ file: URL, recording id: String) {
        let bytes = Array(id.utf8)
        _ = setxattr(file.path, mark, bytes, bytes.count, 0, 0)
    }

    nonisolated static func recording(of file: URL) -> String? {
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = getxattr(file.path, mark, &bytes, bytes.count, 0, 0)
        return count > 0 ? String(decoding: bytes.prefix(count), as: UTF8.self) : nil
    }

    /// A file under a clip's id that may hold the clip's own sound: saved before files were marked, or marked so.
    nonisolated static func isClipStandIn(file: URL, videoId: String) -> Bool {
        let held = recording(of: file)
        return held == nil || held == videoId
    }
}

/// The next songs of the queue, saved whole while on Wi‑Fi (with «Із запасом» on mobile data too): they start at once, mix without the network and
/// survive a short loss of connection. Evictable (Caches), least recently used first, at most the chosen cache limit
/// (300 MB unless changed).
/// How many is the person's «Завантажувати наперед»; it stops under any energy saving.
@MainActor
final class AheadCache {
    static let shared = AheadCache()
    nonisolated static let directory = Storage.imageCache.deletingLastPathComponent()
        .appendingPathComponent("Ahead", isDirectory: true)
    nonisolated static var limit: Int { CacheSettings.audioLimit() }
    private var job: Task<Void, Never>?
    private var wanted: [String] = []
    /// A song has been saved whole.
    nonisolated static let saved = Notification.Name("AheadCacheSaved")

    nonisolated static func file(_ id: String) -> URL? {
        guard PlaylistShare.isID(id) else { return nil }
        return directory.appendingPathComponent(id + ".m4a")
    }

    nonisolated static func local(_ id: String) -> URL? {
        guard let url = file(id), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Files saved before lengths were kept may hold a container twice as long as the song and have no number to
    /// cut it by. They are only a cache: delete them once, they are fetched again.
    nonisolated static func dropUnmeasured(in folder: URL = AheadCache.directory, book: LengthBook = .shared,
                                           defaults: UserDefaults = .standard) {
        let flag = "phone.aheadLengthsV2"
        guard !defaults.bool(forKey: flag) else { return }
        defaults.set(true, forKey: flag)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "m4a" && book.trusted(file.deletingPathExtension().lastPathComponent) == nil {
            try? FileManager.default.removeItem(at: file)
        }
    }

    nonisolated static var allowed: Bool {
        PhonePolicy.canBufferAhead && PhoneResources.shared.unmetered
            && WorkBudget.allowed(.bulk, .now, started: true)
    }

    /// The songs of a mix may also come over mobile data, when the person allowed that.
    nonisolated static func allowed(mix: Bool) -> Bool {
        allowed || mix && MixSource.mayFetch(mobile: MixSettings.mobile, state: .now,
                                             canBuffer: PhonePolicy.canBufferAhead)
    }

    /// The reserve («Із запасом») is chosen to outlive a lost connection, so it also comes over mobile data.
    nonisolated static func allowed(mix: Bool, reserve: Bool) -> Bool {
        allowed(mix: mix) || reserve && PhonePolicy.canBufferAhead && PhoneResources.shared.online
    }

    /// The ids that may be fetched now: those the general rule lets through, and the one coming song let through
    /// on its own.
    nonisolated static func picked(_ ids: [String], nextWhole: String?, allowed: (String) -> Bool) -> [String] {
        ids.filter { $0 == nextWhole || allowed($0) }
    }

    /// Whether the coming song's file may still be fetched over this network (asked again as the job runs).
    nonisolated static var allowedNext: Bool {
        MixSettings.nextOnMobile && PhonePolicy.canBufferAhead && WorkBudget.allowed(.mixFetchNext, .now)
    }

    /// `nextWhole`: the coming song, already checked with `MixSource.mayFetchNext`.
    func prefetch(_ ids: [String], mix: Set<String> = [], reserve: Bool = false, settle: Double = 5,
                  nextWhole: String? = nil) {
        let ids = Self.picked(ids.filter { PlaylistShare.isID($0) && OfflineAudio.file($0) == nil },
                              nextWhole: nextWhole) { Self.allowed(mix: mix.contains($0), reserve: reserve) }
        guard ids != wanted else { return }
        job?.cancel()
        guard !ids.isEmpty else { job = nil; wanted = []; return }
        wanted = ids
        job = Task(priority: .utility) { [weak self] in
            // What could not be fetched may be asked for again: the same list used to count as already wanted.
            defer { if !Task.isCancelled, let self, self.wanted == ids { self.wanted = [] } }
            // Only once the place in the queue has stood still: skipping through songs fetched ones never heard.
            try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
            for id in ids {
                guard !Task.isCancelled, Self.allowed(mix: mix.contains(id), reserve: reserve)
                        || id == nextWhole && Self.allowedNext else { return }
                guard OfflineAudio.file(id) == nil, let file = Self.file(id) else { continue }
                do {
                    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                    let keeping = Set(ids)
                    await Task.detached(priority: .utility) { AheadCache.trim(to: AheadCache.limit - 40_000_000, keeping: keeping) }.value
                    guard await StreamResolver.shared.preparationAllowed() else { return }
                    let source = try await StreamResolver.shared.stream(for: id, lane: .bulk)
                    try await TripCache.fetch(source.url, to: file, directory: Self.directory, cap: Self.limit)
                    LengthBook.shared.note(id, source.duration, .stated) // length-ok: YouTube states it
                    Diag.count("bytes.ahead", (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    NotificationCenter.default.post(name: Self.saved, object: nil)
                } catch is CancellationError {
                    return
                } catch {
                    continue
                }
            }
        }
    }

    func cancel() {
        job?.cancel()
        job = nil
        wanted = []
    }

    /// Playing a saved song keeps it longer: the least recently used files go first.
    nonisolated static func touch(_ file: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    /// Marks a song heard long enough: a later short skip does not delete it. The mark goes with the file.
    nonisolated static func keep(_ file: URL) {
        var one: UInt8 = 1
        _ = setxattr(file.path, "phone.kept", &one, 1, 0, 0)
    }

    nonisolated static func kept(_ file: URL) -> Bool { getxattr(file.path, "phone.kept", nil, 0, 0, 0) >= 0 }

    /// Deletes the least recently used songs until the folder holds at most `limit` bytes.
    nonisolated static func trim(in folder: URL = AheadCache.directory, to limit: Int, keeping: Set<String> = []) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.pathExtension == "m4a" }
        var entries = files.map { url -> (url: URL, size: Int, date: Date) in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return (url, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
        }.sorted { $0.date < $1.date }
        var total = entries.reduce(0) { $0 + $1.size }
        entries.removeAll { keeping.contains($0.url.deletingPathExtension().lastPathComponent) }
        while total > limit, !entries.isEmpty {
            let oldest = entries.removeFirst()
            try? FileManager.default.removeItem(at: oldest.url)
            total -= oldest.size
        }
    }
}
