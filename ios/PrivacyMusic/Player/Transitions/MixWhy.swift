import Foundation

/// Why a pair got the transition it got, as diagnostics lines. A line is written when the answer changes, so a
/// plan made again for the same pair adds nothing. No titles, only tags.
enum MixWhy: String, Sendable, CaseIterable {
    case mixOff, notEligible, albumNeighbours, sameAlbumNotNeighbours, noFileA, noFileB, mobileBlocked,
         hot, analysisLate, mapDSP, modelsUnhealthy, noPlan4, tooLate, bridgeFailed, noTap, notBuffered,
         onPrefix, mix4, oldMix, noPlan, analysisFailed, modelsWaiting

    private static let lock = NSLock()
    private static var last = ""

    /// Writes the line unless it repeats the last one. Says whether it wrote.
    @discardableResult
    static func log(_ why: MixWhy, tag: String, extra: [String: String] = [:]) -> Bool {
        let line = ([tag, why.rawValue] + extra.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
            .joined(separator: " ")
        lock.lock()
        let repeated = line == last
        last = line
        lock.unlock()
        guard !repeated else { return false }
        Diag.log("mixWhy", ["tag": tag, "why": why.rawValue].merging(extra) { a, _ in a })
        return true
    }
}
