import Foundation

/// How fast audio bytes arrive on the current network, from the last transfers (bytes per second),
/// forgotten when the network moves. Read before a tap (head size) and during a load (part sizes).
final class NetPace: @unchecked Sendable {
    static let shared = NetPace()
    private let lock = NSLock()
    private var samples: [Double] = []
    private var rtts: [Double] = []
    private var low: Double?

    /// One media transfer: `bytes` in `seconds` from request to last byte. `sharing`: requests that ran side by
    /// side with it, itself included, so that the estimate is the link's speed and not one request's part of it.
    func note(bytes: Int, seconds: Double, sharing: Int = 1) {
        guard bytes >= 16_384, seconds > 0.02 else { return }
        lock.lock(); defer { lock.unlock() }
        samples.append(Double(bytes) * Double(max(1, sharing)) / seconds)
        low = min(low ?? .infinity, samples[samples.count - 1])
        if samples.count > 8 { samples.removeFirst() }
    }

    func noteRTT(_ seconds: Double) {
        guard seconds > 0, seconds < 3 else { return }
        lock.lock(); defer { lock.unlock() }
        rtts.append(seconds)
        if rtts.count > 8 { rtts.removeFirst() }
    }

    /// Down fast, up slowly: a link that dropped shows after two transfers, one quick one does not swell the parts.
    var rate: Double? { lock.lock(); defer { lock.unlock() }; return Self.estimate(samples) }

    nonisolated static func estimate(_ samples: [Double]) -> Double? {
        guard let middle = median(samples) else { return nil }
        guard samples.count >= 2 else { return middle }
        return min(middle, (samples[samples.count - 1] + samples[samples.count - 2]) / 2)
    }
    var rtt: Double { lock.lock(); defer { lock.unlock() }; return Self.median(rtts) ?? 0.12 }
    /// The smallest measurement since the last tapped song began to load, for the report.
    var lowest: Double? { lock.lock(); defer { lock.unlock() }; return low }
    func startSong() { lock.lock(); low = nil; lock.unlock() }
    func networkMoved() { lock.lock(); samples = []; rtts = []; lock.unlock() }

    nonisolated static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
