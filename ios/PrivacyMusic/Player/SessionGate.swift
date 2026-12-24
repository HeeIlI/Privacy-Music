import Foundation

/// Whether the audio session is known to be active, so that a song following another one does not ask again:
/// each `setActive` is a call to the system's audio server, and one on the main thread costs a frame.
struct SessionGate {
    private(set) var active = false
    /// An activation is running off the main thread.
    private(set) var activating = false
    private var epoch = 0

    /// A pause, a call or an unplugged output: ask again next time.
    mutating func reset() {
        active = false
        epoch += 1
    }

    /// The token for an activation to start now; nil when none is needed.
    mutating func begin() -> Int? {
        guard !active, !activating else { return nil }
        activating = true
        return epoch
    }

    /// An activation that a reset overtook says nothing.
    mutating func finish(_ token: Int, succeeded: Bool) {
        activating = false
        if succeeded && token == epoch { active = true }
    }

    mutating func confirm() { active = true }
}
