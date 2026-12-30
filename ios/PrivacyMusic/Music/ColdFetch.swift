import Foundation

/// A tapped song with no saved copy: its whole audio file is fetched in a few parallel parts and played from disk.
/// AVPlayer on a streamed fragmented MP4 seems to walk the whole file in small requests before it is ready (24.12,
/// LTE: 2.3–6.4 s, growing with the song); a file starts in ~0.15 s. The file stays in AheadCache: the next play
/// is instant. Only the tapped song, never ahead.
enum ColdFetch {
    static let firstPart = 512 * 1024
    static let partSize = 1_000_000
    static let maxBytes = 12_000_000
    /// Silence is worse than the stream's usual 3–6 s: the whole fetch gets this long, and it is given up early
    /// when the first part shows that the rest would take more than `maxRest`.
    static let deadline: Double = 4
    static let maxRest: Double = 3

    struct Fetched: Sendable { let file: URL; let bytes: Int; let parts: Int; let ms: Int }
    struct TooLarge: Error {}
    struct TooSlow: Error {}

    /// Seconds the rest of the file would take. The first part's time holds the connection setup too, and the other
    /// parts run side by side on an open one: taken as twice its speed (not four times, they share the radio).
    nonisolated static func restSeconds(head: Int, seconds: Double, total: Int) -> Double {
        guard head > 0, total > head else { return 0 }
        return seconds * Double(total - head) / Double(head) / 2
    }

    /// Byte ranges after the first part (inclusive bounds), each at most `part` bytes.
    nonisolated static func ranges(total: Int, after first: Int, part: Int = partSize) -> [ClosedRange<Int>] {
        guard total > first, part > 0 else { return [] }
        return stride(from: first, to: total, by: part).map { $0...(min($0 + part, total) - 1) }
    }

    /// Parts in flight at once: fewer while the phone saves energy or is warm.
    nonisolated static func parallel(energySaving: Bool) -> Int { energySaving ? 2 : 4 }

    /// Cancelling the task (another song was tapped) stops the requests and leaves nothing behind.
    static func fetch(_ url: URL, id: String, energySaving: Bool) async throws -> Fetched {
        try await withThrowingTaskGroup(of: Fetched.self, returning: Fetched.self) { group in
            group.addTask { try await download(url, id: id, energySaving: energySaving) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(deadline * 1e9))
                throw TooSlow()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw TooSlow() }
            return first
        }
    }

    private static func download(_ url: URL, id: String, energySaving: Bool) async throws -> Fetched {
        guard let file = AheadCache.file(id) else { throw URLError(.badURL) }
        let started = ProcessInfo.processInfo.systemUptime
        let fm = FileManager.default
        try fm.createDirectory(at: AheadCache.directory, withIntermediateDirectories: true)
        dropAbandoned()
        // A name of its own: a cancelled fetch of the same song cleans up only after itself.
        let tmp = file.appendingPathExtension(UUID().uuidString + ".cold")
        var finished = false
        defer { if !finished { try? fm.removeItem(at: tmp) } }

        let (head, total) = try await part(url, 0...(firstPart - 1), previous: nil)
        guard total <= maxBytes else { throw TooLarge() }
        let headSeconds = ProcessInfo.processInfo.systemUptime - started
        guard restSeconds(head: head.count, seconds: headSeconds, total: total) <= maxRest else { throw TooSlow() }
        let keep = max(0, AheadCache.limit - total - 20_000_000)
        await Task.detached(priority: .utility) { AheadCache.trim(to: keep, keeping: [id]) }.value

        guard fm.createFile(atPath: tmp.path, contents: nil,
                            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }
        try handle.write(contentsOf: head)
        let rest = head.count >= total ? [] : ranges(total: total, after: head.count)
        let width = parallel(energySaving: energySaving)
        try await withThrowingTaskGroup(of: (Int, Data).self, returning: Void.self) { group in
            var next = 0
            while next < min(width, rest.count) {
                let range = rest[next]
                group.addTask { try await piece(url, range, total: total) }
                next += 1
            }
            // Writes happen here, one at a time, on this task.
            while let done = try await group.next() {
                let (offset, data) = done
                try handle.seek(toOffset: UInt64(offset))
                try handle.write(contentsOf: data)
                if next < rest.count {
                    let range = rest[next]
                    group.addTask { try await piece(url, range, total: total) }
                    next += 1
                }
            }
        }
        try Task.checkCancellation()
        try handle.close()
        guard Mp4Check.passes(tmp, total: total, id: id, lane: "cold") else { throw URLError(.cannotDecodeContentData) }
        try? fm.removeItem(at: file)
        try fm.moveItem(at: tmp, to: file)
        finished = true
        OfflineAudio.mark(file, recording: id)
        Diag.count("bytes.cold", total)
        return Fetched(file: file, bytes: total, parts: 1 + rest.count,
                       ms: Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
    }

    /// Half files of a fetch the system killed the app in the middle of (the cache trim counts only .m4a).
    private static func dropAbandoned() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: AheadCache.directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "cold" {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if (date ?? .distantPast) < Date().addingTimeInterval(-10 * 60) { try? FileManager.default.removeItem(at: file) }
        }
    }

    private static func piece(_ url: URL, _ range: ClosedRange<Int>, total: Int) async throws -> (Int, Data) {
        let (data, _) = try await part(url, range, previous: total)
        guard data.count == range.count else { throw URLError(.badServerResponse) }
        return (range.lowerBound, data)
    }

    static func part(_ url: URL, _ range: ClosedRange<Int>, previous: Int?, sharing: Int = 1,
                     lane: String = "cold") async throws -> (Data, Int) {
        var request = URLRequest(url: url, timeoutInterval: 8)
        for (k, v) in StreamResolver.mediaHeaders(for: url) { request.setValue(v, forHTTPHeaderField: k) }
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        let asked = ProcessInfo.processInfo.systemUptime
        let data: Data, http: HTTPURLResponse
        do { (data, http) = try await Net.response(request, for: .media) }
        catch let error as Net.HTTPError where error.code == 403 {
            var fields = StreamResolver.mediaReport(url, lane: lane, refreshed: false)
            fields["at"] = "\(range.lowerBound)"
            fields["family"] = error.family ?? "?"
            fields["okFamily"] = Net.lastMedia?.family ?? "?"
            fields["proto"] = error.proto ?? "?"
            Diag.log("media403", fields)
            throw error
        }
        let took = ProcessInfo.processInfo.systemUptime - asked
        NetPace.shared.note(bytes: data.count, seconds: took, sharing: sharing)
        if data.count < 8_192 { NetPace.shared.noteRTT(took) }
        guard ["audio/mp4", "video/mp4", "application/octet-stream"].contains(http.mimeType ?? "") else {
            throw URLError(.badServerResponse)
        }
        let total = try Downloads.checkedTotal(status: http.statusCode, range: http.value(forHTTPHeaderField: "Content-Range"),
                                               count: data.count, offset: range.lowerBound, previous: previous)
        return (data, total)
    }
}
