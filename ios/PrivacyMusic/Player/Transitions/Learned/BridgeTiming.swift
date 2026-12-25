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

    /// The switch from the bridge to B: inside its last 20 ms, which are B's own samples.
    static func switchAt(length: Double) -> Double { max(0, length - 0.01) }
}
