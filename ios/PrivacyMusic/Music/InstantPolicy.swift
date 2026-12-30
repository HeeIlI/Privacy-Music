import Foundation

/// Sizes and gates of the instant start, from the measured speed (`rate`, bytes/s) and the audio bitrate
/// (`audio`, bytes/s). Mirrors plans/instant/adaptive_start_sim.py.
enum InstantPolicy {
    /// Seconds a seam needs before the end of what plays (target 0.3 s + preroll).
    static let seamNeed = 0.45
    /// A longer file is asked for when less than this is left.
    static let seamAt = 2.5
    /// How early before the prefix's end the next player is prepared: opening, the EQ tap, seek and preroll.
    static let seamPrepare = 5.0
    static let minStep = 48 * 1024, maxStep = 480 * 1024

    /// Seconds of sound in the head.
    nonisolated static func headSeconds(rate: Double?, audio: Double) -> Double {
        guard let rate else { return 2 }
        return rate >= 6 * audio ? 2 : rate >= 3 * audio ? 4 : 6
    }

    /// Bytes of the next part when `left` seconds of sound are ahead.
    nonisolated static func step(rate: Double, left: Double, rtt: Double) -> Int {
        Int(min(Double(maxStep), max(Double(minStep), 0.8 * rate * (left - seamNeed - rtt))))
    }

    /// Whether the head may sound now: the first part can be here before the head runs out.
    nonisolated static func mayStart(rate: Double, headLeft: Double, rtt: Double) -> Bool {
        rtt + Double(minStep) / max(1, rate) <= headLeft - seamNeed
    }

    /// After a stop: sound again only with this much ahead.
    nonisolated static func resumeAhead(rate: Double, rtt: Double) -> Double {
        max(4, 2 * (rtt + Double(step(rate: rate, left: 6, rtt: rtt)) / max(1, rate)))
    }

    /// The rest of the file in one go, at full width: it lands before what is ahead runs out, with 30 % to spare
    /// for a link that wavers.
    nonisolated static func takeAll(remaining: Int, rate: Double, left: Double, rtt: Double) -> Bool {
        rtt + Double(remaining) / max(1, 0.7 * rate) <= left - seamNeed
    }

    /// A model of one load on a steady link (the plan's `adaptive`): seconds from the tap to the first sound, stops
    /// while playing, and parts after the start. `inFlight` parts are asked together, share the link and land
    /// together. `fullRate`: each is sized as if it were alone (the old mistake, for a test).
    nonisolated static func simulate(rate: Double, total: Int, audio: Double, rtt: Double, index: Int = 1312,
                                     inFlight: Int = 1,
                                     fullRate: Bool = false) -> (start: Double, stalls: Int, seams: Int) {
        func landed(_ from: Double, _ bytes: Int) -> Double { from + rtt + Double(bytes) / rate }
        let seconds = headSeconds(rate: rate, audio: audio)
        let head = index + Int(seconds * audio)
        var net = landed(0, head), have = head, playable = seconds, start = 0.0
        let first = step(rate: rate, left: seconds, rtt: rtt)
        if landed(net, first) <= net + 0.15 + seconds - seamNeed {
            start = net + 0.15
        } else {
            net = landed(net, first)
            have += first
            playable = Double(have - index) / audio
            start = net + 0.15
        }
        var clock = start, position = 0.0, stalls = 0, seams = 0
        while have < total {
            let left = playable - position
            let remaining = total - have
            let each = step(rate: fullRate ? rate : rate / Double(inFlight), left: left, rtt: rtt)
            let size = takeAll(remaining: remaining, rate: rate, left: clock + left - net, rtt: rtt)
                ? remaining : min(remaining, inFlight * each)
            let arrives = landed(net, size)
            if arrives > clock + left - seamNeed {
                stalls += 1
                position = playable
                clock = arrives + 0.15
            } else {
                position += arrives - clock
                clock = arrives
            }
            have += size
            playable = Double(have - index) / audio
            net = arrives
            seams += 1
        }
        return (start, stalls, seams)
    }
}
