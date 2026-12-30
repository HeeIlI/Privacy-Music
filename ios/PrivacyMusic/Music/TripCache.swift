import Foundation

/// A user-initiated, evictable cache, separate from permanent downloads.
@MainActor
final class TripCache: ObservableObject {
    static let shared = TripCache()
    nonisolated static let directory = Storage.imageCache.deletingLastPathComponent().appendingPathComponent("Trip", isDirectory: true)
    nonisolated static let maxSongs = 50
    nonisolated static let limit = 400_000_000
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    /// The last preparation stopped by an error: the button offers a retry.
    @Published private(set) var failed = false
    private var job: Task<Void, Never>?

    nonisolated static func file(_ id: String) -> URL? {
        guard PlaylistShare.isID(id) else { return nil }
        return directory.appendingPathComponent(id + ".m4a")
    }

    nonisolated static func local(_ id: String) -> URL? {
        guard let url = file(id), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func cancel() { job?.cancel() }

    func prepare(_ tracks: [Track], count: Int) {
        guard !busy, !PhonePolicy.offline else { return }
        var seen = Set<String>()
        let ids = tracks.compactMap(\.videoId).filter { PlaylistShare.isID($0) && seen.insert($0).inserted }
            .prefix(min(Self.maxSongs, max(0, count)))
        guard !ids.isEmpty else { message = T("Додайте пісні в чергу"); return }
        busy = true
        failed = false
        job = Task {
            defer { busy = false }
            do {
                try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                var ready = 0
                for id in ids {
                    try Task.checkCancellation()
                    guard !PhonePolicy.offline else { throw CancellationError() }
                    message = T("Готово {0} з {1}", ready, ids.count)
                    if Downloads.localFile(id) == nil, Self.local(id) == nil, let file = Self.file(id) {
                        let source = try await StreamResolver.shared.stream(for: id, remember: false, lane: .bulk,
                                                                            quality: StreamQuality.download(expensive: PhoneResources.shared.expensiveNetwork))
                        try await Self.fetch(source.url, to: file, cap: Self.limit)
                        LengthBook.shared.note(id, source.duration, .stated) // length-ok: YouTube states it
                    }
                    ready += 1
                }
                message = T("Готово до прослуховування · {0}", ready)
            } catch is CancellationError { message = T("Зупинено") }
            catch {
                if Task.isCancelled { message = T("Зупинено"); return }
                failed = true
                message = (error as? URLError)?.code == .cancelled
                    ? T("Завантаження перервано. Спробуйте ще раз.") : error.userMessage
            }
        }
    }

    nonisolated static func bytes(_ directory: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    nonisolated static func temporary(for file: URL) -> URL {
        file.appendingPathExtension(UUID().uuidString + ".part")
    }

    /// Half files of a fetch the system killed the app in the middle of.
    private nonisolated static func dropAbandoned(in directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "part" {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if (date ?? .distantPast) < Date().addingTimeInterval(-10 * 60) { try? FileManager.default.removeItem(at: file) }
        }
    }

    nonisolated static func fetch(_ url: URL, to file: URL, directory: URL = TripCache.directory,
                                  cap: Int = TripCache.limit) async throws {
        dropAbandoned(in: directory)
        // A name of its own: two fetches of one song must not write into, or delete, each other's file.
        let tmp = temporary(for: file)
        let room = min(40_000_000, cap - bytes(directory))
        guard room > 0 else { throw CocoaError(.fileWriteOutOfSpace) }
        try Data().write(to: tmp, options: .completeFileProtectionUntilFirstUserAuthentication)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }
        var offset = 0, total = 0
        repeat {
            try Task.checkCancellation()
            guard !PhonePolicy.offline else { throw CancellationError() }
            var request = URLRequest(url: url)
            for (k, v) in StreamResolver.mediaHeaders(for: url) { request.setValue(v, forHTTPHeaderField: k) }
            request.setValue("bytes=\(offset)-\(offset + 999999)", forHTTPHeaderField: "Range")
            // The song that is starting has the link first.
            await MediaFirst.wait()
            let (data, http) = try await Net.response(request, for: .media)
            guard http.statusCode == 206, data.count <= 1_000_000,
                  ["audio/mp4", "video/mp4", "application/octet-stream"].contains(http.mimeType ?? "") else {
                throw URLError(.badServerResponse)
            }
            let value = try Downloads.checkedTotal(status: http.statusCode,
                range: http.value(forHTTPHeaderField: "Content-Range"), count: data.count,
                offset: offset, previous: total == 0 ? nil : total)
            guard value <= room else { throw CocoaError(.fileWriteOutOfSpace) }
            total = value
            try handle.write(contentsOf: data)
            Diag.count("bytes.cache", data.count)
            offset += data.count
        } while offset < total
        try Task.checkCancellation()
        try handle.close()
        let id = file.deletingPathExtension().lastPathComponent
        guard Mp4Check.passes(tmp, total: total, id: id, lane: "trip") else { throw URLError(.cannotDecodeContentData) }
        try FileManager.default.moveItem(at: tmp, to: file)
        OfflineAudio.mark(file, recording: file.deletingPathExtension().lastPathComponent)
    }
}
