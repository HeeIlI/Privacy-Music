import Foundation

/// F36: a stream that breaks is asked for again quietly, each time a little differently, before the person
/// is told. Pure numbers and choices, so it can be tested.
struct StreamRecovery {
    static let limit = 4
    /// No sound for this long ends the quiet attempts.
    static let deadline: TimeInterval = 45

    private(set) var attempts = 0
    private var began: Double?
    private var brokeAt = 0.0

    var exhausted: Bool { attempts >= Self.limit }

    /// The number of the next attempt, or nil when it is time to tell the person.
    mutating func next(now: Double, position: Double) -> Int? {
        let start = began ?? now
        began = start
        guard attempts < Self.limit, now - start < Self.deadline else { return nil }
        attempts += 1
        brokeAt = position
        return attempts
    }

    /// Five seconds of music after a break: the next one starts counting anew.
    mutating func progressed(_ position: Double) {
        if attempts > 0, position > brokeAt + 5 { self = StreamRecovery() }
    }

    static func delay(_ attempt: Int) -> Double { [0, 0.5, 2, 5][min(max(attempt, 1), limit) - 1] }

    /// The first attempt takes the same address (a short break); the later ones ask YouTube anew. A refused address
    /// (403/410) is never tried again.
    static func fresh(_ attempt: Int, refused: Bool) -> Bool { refused || attempt > 1 }

    /// From the third attempt, or at once after a refusal, the other player client is asked first.
    static func otherClient(_ attempt: Int, refused: Bool) -> Bool { refused || attempt > 2 }

    enum Cause: Equatable { case offline, refused, other }

    static func cause(online: Bool, status: Int?) -> Cause {
        if !online { return .offline }
        return status == 403 || status == 410 ? .refused : .other
    }
}
