#if DEBUG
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
