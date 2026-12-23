import Foundation

/// A smooth clock for timed text: anchored to the player's time and advanced by the host clock in between.
struct LyricTime: Equatable {
    private(set) var position = 0.0
    private(set) var host = 0.0
    private(set) var rate = 0.0

    /// A new reading of the player. Readings that differ by less than the jitter keep the old anchor,
    /// so the text never steps backwards.
    mutating func anchor(position new: Double, host now: Double, rate newRate: Double) {
        if newRate == rate && newRate > 0 && abs(new - time(at: now)) < 0.08 { return }
        position = new
        host = now
        rate = newRate
    }

    func time(at now: Double) -> Double { position + max(0, now - host) * rate }
}

/// Whether the lyrics should glide to the new line or be there at once.
enum LyricsScrollPlan: Equatable {
    case animate, jump

    static func decide(from: Int?, to: Int) -> Self {
        guard let from, abs(to - from) <= 4 else { return .jump }
        return .animate
    }
}
