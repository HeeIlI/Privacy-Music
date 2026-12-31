#if DEBUG
import CoreMedia
import Foundation
import QuartzCore

/// What every tapped item rendered: song time, level and length of each tap block. Only for tests.
final class SoundTrace: @unchecked Sendable {
    static let shared = SoundTrace()
    struct Block: Sendable { let item: ObjectIdentifier; let at: Double; let seconds: Double; let db: Float }

    private let lock = NSLock()
    private var blocks: [Block] = []
    private var marked: [(name: String, host: Double)] = []
    var enabled = false

    func add(item: ObjectIdentifier, rms: Float, at: Double, seconds: Double) {
        let block = Block(item: item, at: at, seconds: seconds, db: 20 * log10(max(rms, 1e-9)))
        lock.lock()
        defer { lock.unlock() }
        blocks.append(block)
        if blocks.count > 200_000 { blocks.removeFirst(50_000) }
    }

    func mark(_ name: String) {
        guard enabled else { return }
        lock.lock()
        defer { lock.unlock() }
        marked.append((name, CACurrentMediaTime()))
    }

    func snapshot() -> [Block] { lock.lock(); defer { lock.unlock() }; return blocks }
    func marks() -> [(name: String, host: Double)] { lock.lock(); defer { lock.unlock() }; return marked }
    func host(of name: String) -> Double? { lock.lock(); defer { lock.unlock() }; return marked.first { $0.name == name }?.host }

    /// What one run of the album renderer was handed, on its own timeline.
    struct Fed: Sendable {
        let at: Double
        let seconds: Double
        let db: Float
        /// Where the run's clock stood when it was handed over: sound whose moment had passed was not heard.
        let fed: Double
    }
    struct Album {
        let timebase: CMTimebase
        var blocks: [Fed] = []
        /// Where the second song begins.
        var joint: Double?
    }
    private var albums: [ObjectIdentifier: Album] = [:]

    func add(album timebase: CMTimebase, block: Fed) {
        lock.lock()
        defer { lock.unlock() }
        let key = ObjectIdentifier(timebase)
        albums[key, default: Album(timebase: timebase)].blocks.append(block)
    }

    func joint(album timebase: CMTimebase, at: Double) {
        lock.lock()
        defer { lock.unlock() }
        let key = ObjectIdentifier(timebase)
        if albums[key, default: Album(timebase: timebase)].joint == nil { albums[key]?.joint = at }
    }

    func albumRuns() -> [ObjectIdentifier: Album] { lock.lock(); defer { lock.unlock() }; return albums }

    /// The holes of a run between `from` and `to` of its timeline: in what it was handed (silence, or handed over
    /// too late), and in its clock (time that passed while the timeline stood). Nothing heard: all of it.
    static func albumSilence(_ blocks: [Fed], clock: [(at: Double, host: Double)], from: Double,
                             to: Double) -> (pcm: Double, stall: Double) {
        let reached = clock.map(\.at).max() ?? from
        let end = max(from, min(to, reached))
        let heard = blocks.filter { $0.db > -50 }.map { (max($0.at, $0.fed), $0.at + $0.seconds) }
            .filter { $0.1 > $0.0 }
        // A clock that did not get to the end of the window leaves the rest unheard.
        let pcm = max(longestSilence(heard, from: from, to: end), to - end)
        var stall = 0.0
        for (a, b) in zip(clock, clock.dropFirst()) where b.at >= from && a.at <= to {
            stall = max(stall, (b.host - a.host) - (b.at - a.at))
        }
        return (pcm, stall)
    }

    /// Longest stretch between `from` and `to` (host seconds) that none of the heard spans covers.
    static func longestSilence(_ heard: [(Double, Double)], from: Double, to: Double) -> Double {
        var worst = 0.0, end = from
        for (start, stop) in heard.sorted(by: { $0.0 < $1.0 }) where stop > from && start < to {
            worst = max(worst, start - end)
            end = max(end, stop)
        }
        return max(worst, to - end)
    }
}
#endif
