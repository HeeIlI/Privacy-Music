import Foundation

/// One start of a song, from the tap (or the queue's own step) to the first sound. Every start ends in exactly one
/// "song" line of the diagnostics: heard, failed, skipped or stopped before it was heard.
struct StartTrace {
    enum Result: String { case ok, fail, skipped, stopped }

    /// What asked for the song: tap, next, auto, repeat, resume, crossfade.
    let by: String
    var began: Double
    let tag: String
    /// The place in the song where it starts; sound is the clock moving past it.
    var from: Double
    /// Where the sound comes from: ready (buffered ahead), file, fetched, stream (the instant start adds "instant").
    var source = "-"
    /// A call held the audio: the wait is not the app's.
    var held = false

    /// `played`: how much of the song has already sounded when the clock is read.
    func fields(_ result: Result, at now: Double, played: Double = 0) -> [String: String] {
        var fields = ["by": by, "src": source, "result": result.rawValue, "tag": tag,
                      "ms": "\(Int((max(0, now - began - played) * 1000).rounded()))"]
        if held { fields["held"] = "true" }
        return fields
    }
}
