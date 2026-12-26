import Foundation

/// The last safety net: a song that is said to be playing and stands still (build 1375 was silent 18 s before an
/// end). The stream monitor watches streams only, and the start watch the first seconds only.
struct SoundGuard {
    enum Action: Equatable { case wait, finish, nudge, reload }

    private var item: ObjectIdentifier?
    private var last = 0.0
    private var since: Double?
    private var nudged = false
    /// The song already loaded again once: never in a loop.
    private var reloaded: String?

    /// The song is loading, seeking or paused: standing still is expected.
    mutating func rest() {
        since = nil
        nudged = false
    }

    /// Asked once a second while music should be heard. `end`: where the song's sound ends, 0 if unknown.
    /// `local`: a file on the phone; a stream that waits for the network is left to its own monitor.
    mutating func check(now: Double, item: ObjectIdentifier, song: String, time: Double, end: Double,
                        playing: Bool, local: Bool) -> Action {
        let moved = item != self.item || abs(time - last) > 0.05
        self.item = item
        last = time
        if moved, playing {
            rest()
            return .wait
        }
        let start = since ?? now
        since = start
        let still = now - start
        guard still >= 3 else { return .wait }
        if end > 0, time >= end - 1 {
            rest()
            return .finish
        }
        guard local else { return .wait }
        if !nudged {
            nudged = true
            return .nudge
        }
        if still >= 6, reloaded != song {
            reloaded = song
            rest()
            return .reload
        }
        return .wait
    }
}
