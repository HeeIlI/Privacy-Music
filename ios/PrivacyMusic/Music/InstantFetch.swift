import Foundation

/// A tapped song with no saved copy: its first seconds as a small playable file at once (Mp4Prefix), a longer one
/// soon after, then the whole file, kept in AheadCache as ColdFetch keeps it. Only the tapped song; the same bytes.
enum InstantFetch {
    /// `audio`: bytes of sound per second of this file.
    struct Head: Sendable { let file: URL; let dir: URL; let seconds: Double; let data: Data; let total: Int; let ms: Int; let cached: Bool; let audio: Double }
    enum Event: Sendable { case progress(bytes: Int), longer(file: URL, seconds: Double), wholeComing(eta: Double), whole(file: URL, bytes: Int, ms: Int) }
    struct Unusable: Error {}

    /// The code switch of the whole instant start (head and seam): off, a tapped song goes the old way.
    static let enabled = true
    static let maxBytes = 12_000_000
    /// The whole file as the seam plays it, in the load's folder (see `wholeCopy`).
    static let fullName = "full.m4a"
    static var folder: URL { AheadCache.directory.appendingPathComponent("Instant", isDirectory: true) }

    /// Seconds of sound in the first `bytes` of a file whose header and index take `header`.
    nonisolated static func loadedSeconds(bytes: Int, header: Int, audio: Double) -> Double {
        audio > 0 ? Double(max(0, bytes - header)) / audio : 0
    }

    nonisolated static func audioRate(_ bitrate: Int?) -> Double { Double(bitrate ?? 130_000) / 8 }

    /// Header and index plus `seconds` of audio (two, unless the link is slow).
    nonisolated static func headBytes(indexEnd: Int?, bitrate: Int?, seconds: Double = 2) -> Int {
        let audio = min(112 * 1024, max(24 * 1024, Int(audioRate(bitrate) * seconds)))
        return (indexEnd.map { $0 + 1 } ?? 4096) + audio
    }

    /// What the player tells the load: where it is in the song, and that it waits for bytes.
    final class Pace: @unchecked Sendable {
        private let lock = NSLock()
        private var rushed = false
        private var at = 0.0
        var hurried: Bool { lock.lock(); defer { lock.unlock() }; return rushed }
        var position: Double { lock.lock(); defer { lock.unlock() }; return at }
        func hurry() { lock.lock(); rushed = true; lock.unlock() }
        func setPosition(_ seconds: Double) { lock.lock(); at = seconds; lock.unlock() }
    }

    /// Another client's address serves the very file the head came from, so its bytes can go on from where ours end.
    nonisolated static func sameFile(head total: Int, headURL: URL, other: StreamResolver.Resolved) -> Bool {
        guard let itag = StreamResolver.itag(of: headURL) else { return false }
        return other.contentLength == total && StreamResolver.itag(of: other.url) == itag
    }

    /// The end of the bytes present without a gap from the start.
    nonisolated static func contiguous(_ done: [ClosedRange<Int>]) -> Int {
        var end = 0
        for r in done.sorted(by: { $0.lowerBound < $1.lowerBound }) where r.lowerBound <= end { end = max(end, r.upperBound + 1) }
        return end
    }

    static func head(_ source: StreamResolver.Resolved, id: String) async throws -> Head {
        let started = ProcessInfo.processInfo.systemUptime
        sweep()
        NetPace.shared.startSong()
        let audio = audioRate(source.bitrate)
        let wanted = headBytes(indexEnd: source.indexEnd, bitrate: source.bitrate,
                               seconds: InstantPolicy.headSeconds(rate: NetPace.shared.rate, audio: audio))
        var data: Data, total: Int, cached = false
        if let hit = await HeadCache.shared.take(id, url: source.url) { data = hit.data; total = hit.total; cached = true }
        else { (data, total) = try await ColdFetch.part(source.url, 0...(wanted - 1), previous: nil, lane: "instant") }
        guard total <= maxBytes else { throw ColdFetch.TooLarge() }
        guard let made = Mp4Prefix.make([UInt8](data)) else { throw Unusable() }
        let dir = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("head.m4a")
        try Data(made.bytes).write(to: file)
        return Head(file: file, dir: dir, seconds: made.seconds, data: data, total: total,
                    ms: Int((ProcessInfo.processInfo.systemUptime - started) * 1000), cached: cached, audio: audio)
    }

    /// The head plus the first part, as one longer head: for a link too slow to bring that part while the head
    /// alone plays. Better a moment later than a stop a second into the song.
    static func extended(_ head: Head, url: URL, rate: Double) async throws -> Head {
        let size = InstantPolicy.step(rate: rate, left: head.seconds, rtt: NetPace.shared.rtt)
        let end = min(head.total, head.data.count + size)
        guard end > head.data.count else { return head }
        let part = try await ColdFetch.part(url, head.data.count...(end - 1), previous: head.total, lane: "instant").0
        guard part.count == end - head.data.count else { throw URLError(.badServerResponse) }
        let data = head.data + part
        guard let made = Mp4Prefix.make([UInt8](data)) else { throw Unusable() }
        let file = head.dir.appendingPathComponent("first.m4a")
        try Data(made.bytes).write(to: file)
        return Head(file: file, dir: head.dir, seconds: made.seconds, data: data, total: head.total, ms: head.ms,
                    cached: head.cached, audio: head.audio)
    }

    /// The rest of the file. While it cannot all land before what is here runs out, it comes in parts sized by the
    /// link's speed, two on the way at once, so that a longer prefix can be made after each; then at full width.
    static func rest(_ url: URL, id: String, head: Head, store: InstantStore, energySaving: Bool, pace: Pace,
                     emit: @escaping @Sendable (Event) -> Void) async throws {
        guard let target = AheadCache.file(id) else { throw URLError(.badURL) }
        let started = ProcessInfo.processInfo.systemUptime
        let total = head.total
        let keep = max(0, AheadCache.limit - total - 20_000_000)
        await Task.detached(priority: .utility) { AheadCache.trim(to: keep, keeping: [id]) }.value
        let width = ColdFetch.parallel(energySaving: energySaving)
        let headRate = Double(head.data.count) / max(0.05, Double(head.ms) / 1000)
        try await withThrowingTaskGroup(of: (Int, Data, Int, Bool).self, returning: Void.self) { group in
            var parts = 0
            let here = await store.contiguous // more than the head when an earlier address was refused part way
            var offset = max(head.data.count, here) // the first byte not asked for yet
            var whole: [ClosedRange<Int>] = [] // the parts of "the rest in one go", once that is decided
            var running = 0
            while true {
                let contiguous = await store.contiguous
                let buffered = head.seconds + Double(contiguous - head.data.count) / head.audio
                let rate = NetPace.shared.rate ?? headRate
                let rtt = NetPace.shared.rtt
                let left = buffered - pace.position
                // Far behind the playhead (a seek past what is here): small parts would only be slower.
                if whole.isEmpty, offset < total,
                   left < -1 || InstantPolicy.takeAll(remaining: total - offset, rate: rate, left: left, rtt: rtt) {
                    // With little ahead the parts are small: the bytes without a gap then grow as it goes, not at the end.
                    whole = ColdFetch.ranges(total: total, after: offset,
                                             part: left < 20 ? 256 * 1024 : ColdFetch.partSize)
                    emit(.wholeComing(eta: rtt + Double(total - contiguous) / max(1, rate)))
                    offset = total
                }
                while running < (whole.isEmpty ? 2 : width), !whole.isEmpty || offset < total {
                    let range: ClosedRange<Int>
                    let sharing: Int
                    let inOne = !whole.isEmpty
                    if whole.isEmpty {
                        // Two parts on the way share the link: each is sized for its half, or the first lands after the
                        // prefix ends.
                        let size = InstantPolicy.step(rate: rate / 2, left: left, rtt: rtt)
                        range = offset...(min(total, offset + size) - 1)
                        offset = range.upperBound + 1
                        sharing = running > 0 || offset < total ? 2 : 1
                    } else {
                        sharing = min(width, running + whole.count)
                        range = whole.removeFirst()
                    }
                    running += 1
                    group.addTask {
                        let asked = ProcessInfo.processInfo.systemUptime
                        let data = try await piece(url, range, total: total, pace: pace, sharing: sharing)
                        return (range.lowerBound, data, Int((ProcessInfo.processInfo.systemUptime - asked) * 1000), inOne)
                    }
                }
                guard let landed = try await group.next() else { break }
                let (at, data, ms, inOne) = landed
                let inFlight = running // with this one
                running -= 1
                try await store.write(data, at: at)
                emit(.progress(bytes: await store.contiguous))
                if parts < 12 {
                    parts += 1
                    Diag.log("instant", ["tag": Diag.tag(id), "step": "part", "kb": "\(data.count / 1024)", "ms": "\(ms)",
                                         "left": String(format: "%.1f", left),
                                         "rate": "\(Int((NetPace.shared.rate ?? 0) / 1024))",
                                         "inflight": "\(inFlight)", "whole": "\(inOne)"])
                }
            }
        }
        try Task.checkCancellation()
        await store.close()
        // A file that fails the check still plays out, from a place the cache does not read.
        let sound = Mp4Check.passes(store.file, total: total, id: id, lane: "instant")
        let kept = sound ? target : FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".m4a")
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.moveItem(at: store.file, to: kept)
        if sound { OfflineAudio.mark(kept, recording: id) }
        Diag.count("bytes.cold", total)
        let full = sound ? wholeCopy(of: kept, total: total, in: head.dir) : nil
        Diag.log("instant", ["tag": Diag.tag(id), "step": "full", "ok": "\(full != nil)"])
        emit(.whole(file: full ?? kept, bytes: total, ms: Int((ProcessInfo.processInfo.systemUptime - started) * 1000)))
    }

    /// The whole file made the way the prefixes are (Mp4Prefix renames its `sidx` index). The seam to the file as
    /// YouTube sends it, with the index, started the second player ~0.22 s late on the phone (diagnostics 1408), a
    /// hole in the middle of the song; seams to a longer prefix were exact. The original goes to the cache untouched.
    /// nil: not all of the file came through the parser, so the original is played.
    static func wholeCopy(of file: URL, total: Int, in dir: URL) -> URL? {
        guard let data = try? Data(contentsOf: file), let made = Mp4Prefix.make([UInt8](data)),
              made.bytes.count >= total - 64 * 1024 else { return nil } // only a trailing index may be left out
        let copy = dir.appendingPathComponent(fullName)
        do { try Data(made.bytes).write(to: copy) } catch { return nil }
        return copy
    }
    }

    /// A part is asked again (0.5, 1.5 s, and unhurried also 4 and 8 s: a tunnel, a lift) before the load gives up;
    /// a refused address is not asked again.
    private static func piece(_ url: URL, _ range: ClosedRange<Int>, total: Int, pace: Pace,
                              sharing: Int) async throws -> Data {
        var attempt = 0
        while true {
            do {
                let (data, _) = try await ColdFetch.part(url, range, previous: total, sharing: sharing, lane: "instant")
                guard data.count == range.count else { throw URLError(.badServerResponse) }
                return data
            } catch {
                let attempts = pace.hurried ? 2 : 4
                if error is CancellationError || StreamResolver.isForbidden(error) || attempt >= attempts { throw error }
                attempt += 1
                try await Task.sleep(nanoseconds: [500, 1_500, 4_000, 8_000][attempt - 1] * 1_000_000)
            }
        }
    }

    /// Folders of loads the app was killed in the middle of.
    static func sweep() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for dir in dirs {
            let date = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if (date ?? .distantPast) < Date().addingTimeInterval(-10 * 60) { try? FileManager.default.removeItem(at: dir) }
        }
    }
}

/// The bytes of one load on disk, and the longest playable prefix of them, made when the player asks.
actor InstantStore {
    /// The whole file, filled part by part.
    nonisolated let file: URL
    private let dir: URL
    private let total: Int
    private let handle: FileHandle
    private var done: [ClosedRange<Int>]
    private var made: Int // contiguous bytes of the last prefix handed out
    private var closed = false

    init(head: InstantFetch.Head) throws {
        let file = head.dir.appendingPathComponent("whole.cold")
        guard FileManager.default.createFile(atPath: file.path, contents: nil,
              attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forUpdating: file)
        try handle.write(contentsOf: head.data)
        self.file = file
        self.handle = handle
        dir = head.dir
        total = head.total
        done = [0...(head.data.count - 1)]
        made = head.data.count
    }

    var contiguous: Int { InstantFetch.contiguous(done) }

    func write(_ data: Data, at offset: Int) throws {
        guard !closed, !data.isEmpty else { return }
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: data)
        done.append(offset...(offset + data.count - 1))
    }

    /// A new longer file when the bytes present reach at least 32 KB beyond the last one, and at least `reaching`
    /// (a shorter one would not be taken); nil otherwise.
    func longest(reaching: Int = 0) throws -> (file: URL, seconds: Double)? {
        let end = contiguous
        guard !closed, end < total, end >= made + 32 * 1024, end >= reaching else { return nil }
        try handle.seek(toOffset: 0)
        guard let bytes = try handle.read(upToCount: end), let prefix = Mp4Prefix.make([UInt8](bytes)) else { return nil }
        let file = dir.appendingPathComponent("longer-\(end).m4a")
        try Data(prefix.bytes).write(to: file)
        made = end
        return (file, prefix.seconds)
    }

    func close() {
        guard !closed else { return }
        closed = true
        try? handle.close()
    }
}
