import Foundation

/// A tapped song with no saved copy: its first seconds as a small playable file at once (Mp4Prefix), a longer one
/// soon after, then the whole file, kept in AheadCache as ColdFetch keeps it. Only the tapped song; the same bytes.
enum InstantFetch {
    struct Head: Sendable { let file: URL; let dir: URL; let seconds: Double; let data: Data; let total: Int; let ms: Int; let cached: Bool }
    enum Event: Sendable { case longer(file: URL, seconds: Double), whole(file: URL, bytes: Int, ms: Int) }
    struct Unusable: Error {}

    /// The code switch of the whole instant start (head and seam): off, a tapped song goes the old way.
    static let enabled = true
    static let maxBytes = 12_000_000
    /// The longer file is the head plus this: about half a minute of sound, while the rest arrives unhurried.
    static let firstStep = 480 * 1024
    static var folder: URL { AheadCache.directory.appendingPathComponent("Instant", isDirectory: true) }

    /// Header and index plus about two seconds of audio.
    nonisolated static func headBytes(indexEnd: Int?, bitrate: Int?) -> Int {
        let audio = min(64 * 1024, max(24 * 1024, (bitrate ?? 130_000) / 8 * 2))
        return (indexEnd.map { $0 + 1 } ?? 4096) + audio
    }

    /// The download's tempo while the longer file plays. `hurry()`: the player needs the whole file now.
    final class Pace: @unchecked Sendable {
        private let lock = NSLock()
        private var rushed = false
        var hurried: Bool { lock.lock(); defer { lock.unlock() }; return rushed }
        func hurry() { lock.lock(); rushed = true; lock.unlock() }
        /// Waits until `uptime`, or no longer than the hurry.
        func wait(until uptime: Double) async throws {
            while !hurried, ProcessInfo.processInfo.systemUptime < uptime {
                try await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    /// When the part at byte `offset` may be asked: the bytes after `from` spread evenly over `window` seconds.
    nonisolated static func due(offset: Int, from: Int, total: Int, window: Double, since: Double) -> Double {
        since + window * Double(max(0, offset - from)) / Double(max(1, total - from))
    }

    /// After the head: one short step (≈ 30 s, for the first longer file), then ColdFetch-sized parts.
    nonisolated static func plan(total: Int, after head: Int) -> [ClosedRange<Int>] {
        guard total > head else { return [] }
        let step = min(total, head + firstStep)
        return [head...(step - 1)] + ColdFetch.ranges(total: total, after: step)
    }

    /// The longer file costs another player swap: it is left out when the whole file is under 3 s away and will be
    /// here while the head still plays (with 0.6 s to spare for the join).
    nonisolated static func offersLonger(wholeIn eta: Double, headLeft: Double) -> Bool {
        !(eta < min(3, headLeft - 0.6))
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
        let wanted = headBytes(indexEnd: source.indexEnd, bitrate: source.bitrate)
        var data: Data, total: Int, cached = false
        if let hit = await HeadCache.shared.take(id, url: source.url) { data = hit.data; total = hit.total; cached = true }
        else { (data, total) = try await ColdFetch.part(source.url, 0...(wanted - 1), previous: nil) }
        guard total <= maxBytes else { throw ColdFetch.TooLarge() }
        guard let made = Mp4Prefix.make([UInt8](data)) else { throw Unusable() }
        let dir = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("head.m4a")
        try Data(made.bytes).write(to: file)
        return Head(file: file, dir: dir, seconds: made.seconds, data: data, total: total,
                    ms: Int((ProcessInfo.processInfo.systemUptime - started) * 1000), cached: cached)
    }

    /// `paced` (mobile data, or saving energy): after the longer file the parts go one at a time, spread so that
    /// the whole file is here 8 s before the longer one runs out; behind that, or hurried, at full width.
    static func rest(_ url: URL, id: String, head: Head, energySaving: Bool, paced: Bool, pace: Pace,
                     emit: @escaping @Sendable (Event) -> Void) async throws {
        guard let target = AheadCache.file(id) else { throw URLError(.badURL) }
        let started = ProcessInfo.processInfo.systemUptime
        let total = head.total
        let keep = max(0, AheadCache.limit - total - 20_000_000)
        await Task.detached(priority: .utility) { AheadCache.trim(to: keep, keeping: [id]) }.value
        let tmp = head.dir.appendingPathComponent("whole.cold")
        guard FileManager.default.createFile(atPath: tmp.path, contents: nil,
              attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forUpdating: tmp)
        defer { try? handle.close() }
        try handle.write(contentsOf: head.data)
        var done: [ClosedRange<Int>] = [0...(head.data.count - 1)]
        let rest = plan(total: total, after: head.data.count)
        let width = ColdFetch.parallel(energySaving: energySaving)
        var offeredLonger = false
        try await withThrowingTaskGroup(of: (Int, Data).self, returning: Void.self) { group in
            var next = 0
            // The short step goes alone: the longer file must not wait behind big parts.
            var landedAny = false
            var running = 0
            // Set once a paced load has its longer file; nil: as fast as the width allows.
            var spread: (from: Int, window: Double, since: Double)?
            while true {
                let due = { (offset: Int) -> Double in
                    guard let spread else { return 0 }
                    return Self.due(offset: offset, from: spread.from, total: total, window: spread.window, since: spread.since)
                }
                let behind = next < rest.count && ProcessInfo.processInfo.systemUptime > due(rest[next].lowerBound) + 1.5
                let wanted = !landedAny ? 1 : spread == nil || behind || pace.hurried ? width : 1
                while running < wanted, next < rest.count {
                    let range = rest[next]
                    next += 1
                    running += 1
                    let start = due(range.lowerBound)
                    group.addTask {
                        try await pace.wait(until: start)
                        let data = try await piece(url, range, total: total, pace: pace)
                        return (range.lowerBound, data)
                    }
                }
                guard let landed = try await group.next() else { break }
                running -= 1
                landedAny = true
                let (offset, data) = landed
                try handle.seek(toOffset: UInt64(offset))
                try handle.write(contentsOf: data)
                done.append(offset...(offset + data.count - 1))
                let end = contiguous(done)
                if !offeredLonger, end < total {
                    offeredLonger = true
                    let spent = max(0.001, ProcessInfo.processInfo.systemUptime - started)
                    let rate = Double(end - head.data.count) / spent
                    // Unpaced, a whole file that is about to land spares a swap; paced, it is not asked that fast.
                    guard paced || rate <= 0
                        || offersLonger(wholeIn: Double(total - end) / rate, headLeft: head.seconds - spent)
                    else { continue }
                    try handle.seek(toOffset: 0)
                    if let prefix = try handle.read(upToCount: end), let made = Mp4Prefix.make([UInt8](prefix)) {
                        let file = head.dir.appendingPathComponent("longer.m4a")
                        try Data(made.bytes).write(to: file)
                        emit(.longer(file: file, seconds: made.seconds))
                        if paced {
                            spread = (from: end, window: max(0, made.seconds - spent - 8),
                                      since: ProcessInfo.processInfo.systemUptime)
                        }
                    }
                }
            }
        }
        try Task.checkCancellation()
        try handle.close()
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: tmp, to: target)
        Diag.count("bytes.cold", total)
        emit(.whole(file: target, bytes: total, ms: Int((ProcessInfo.processInfo.systemUptime - started) * 1000)))
    }

    /// A part is asked again (0.5, 1.5 s, and unhurried also 4 and 8 s: a tunnel, a lift) before the load gives up;
    /// a refused address is not asked again.
    private static func piece(_ url: URL, _ range: ClosedRange<Int>, total: Int, pace: Pace) async throws -> Data {
        var attempt = 0
        while true {
            do {
                let (data, _) = try await ColdFetch.part(url, range, previous: total)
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
