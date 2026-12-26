import Foundation

/// When the parts of a bridge's playing happen, in seconds from the bridge's start.
enum BridgeTiming {
    /// B is started, silent, at the moment the names change, from the place that brings it to `bTo` just as the
    /// bridge ends. nil: B would have to start before its own beginning.
    static func comingStart(bTo: Double, length: Double, handOver: Double) -> Double? {
        guard handOver >= 0, handOver < length else { return nil }
        let start = bTo - (length - handOver)
        return start >= 0 ? start : nil
    }

    /// How far B is behind the place it should be, `sinceStart` seconds after it was started at `comingStart`.
    static func late(itemTime: Double, comingStart: Double, sinceStart: Double) -> Double {
        comingStart + sinceStart - itemTime
    }

    /// How long the songs and the bridge cross at both joints.
    static let fade = 0.01

    /// A's curve, in its own seconds: gone over the bridge's first 10 ms, which are A's own samples.
    static func leaving(aFrom: Double) -> MixAutomation {
        MixAutomation(points: [.init(time: aFrom, params: MixParams(gain: 1)),
                               .init(time: aFrom + fade, params: MixParams(gain: 0))])
    }

    /// B's curve, in its own seconds: full again at `bTo`, over the bridge's last 10 ms, which are B's own samples.
    static func coming(bTo: Double) -> MixAutomation {
        MixAutomation(points: [.init(time: bTo - fade, params: MixParams(gain: 0)),
                               .init(time: bTo, params: MixParams(gain: 1))])
    }

    /// The switch from the bridge to B: inside its last 20 ms, which are B's own samples.
    static func switchAt(length: Double) -> Double { max(0, length - 0.01) }
}
