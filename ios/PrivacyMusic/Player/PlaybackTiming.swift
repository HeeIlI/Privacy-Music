import Foundation

/// Independent of periodic media callbacks, which may stop entirely when a stream stalls.
struct PlaybackTiming {
    enum Action { case play, buffer, retry, fail }
    private var lastProgress = 0.0
    private var lastPosition = 0.0

    mutating func reset(now: Double, position: Double) {
        lastProgress = now
        lastPosition = position
    }

    mutating func check(now: Double, position: Double, resolving: Bool, retried: Bool) -> Action {
        let idle = now - lastProgress
        // A fresh address can include up to 60 seconds of initial server wait.
        if resolving { return idle >= 75 ? .fail : .buffer }
        if position.isFinite, abs(position - lastPosition) >= 0.05 {
            reset(now: now, position: position)
            return .play
        }
        if idle >= 15 { return retried ? .fail : .retry }
        return idle >= 3 ? .buffer : .play
    }

    /// The one source of truth for where a song ends, when the player's clock claims more than the song is.
    /// The stream's own length wins, then the length saved with the file, then a catalogue length the container
    /// overshoots by 1.5–3 times (the known inflated AAC containers), then the end of the audio track.
    /// Returns a limit only when there is something to cut (more than a second).
    static func trueLength(container: Double, source: Double?, saved: Double?, catalogue: Double?,
                           audioEnd: Double?) -> Double? {
        var candidate = source ?? saved
        if candidate == nil, let catalogue, catalogue >= 10, (1.5...3.0).contains(container / catalogue) {
            candidate = catalogue
        }
        guard let end = candidate ?? audioEnd else { return nil }
        return audioLimit(container: container, audioEnd: end)
    }

    /// The length the song should have, when it is known from YouTube itself (never from the file).
    static func expectedLength(source: Double?, saved: Double?) -> Double? { source ?? saved }

    /// The safety net against minutes of silence: the container is inflated (1.5 times or more) and the position
    /// has passed the expected end. A song that is only a bit longer than its catalogue length is never cut.
    static func overran(position: Double, duration: Double, expected: Double) -> Bool {
        expected >= 10 && duration >= expected * 1.5 && position > expected + 3
    }

    /// Use only the actual audio track's end. Search results are often for a different cut.
    static func audioLimit(container: Double, audioEnd: Double) -> Double? {
        guard container.isFinite, audioEnd.isFinite, audioEnd > 0, container - audioEnd > 1 else { return nil }
        return audioEnd
    }
}
