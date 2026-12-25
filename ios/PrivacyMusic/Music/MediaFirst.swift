import Foundation

/// While a song plays from a short prefix with little ahead, pictures and lyrics wait (at most 4 s): on a slow
/// network the next part of the song comes first.
enum MediaFirst {
    private static let lock = NSLock()
    private static var until = 0.0
    private static var prefix = false

    /// A song is loading from a prefix of its file: heads for other songs are not fetched.
    static var busy: Bool { lock.lock(); defer { lock.unlock() }; return prefix }

    /// `ahead`: seconds of sound here beyond the playhead.
    static func playing(prefixWithAhead ahead: Double) {
        lock.lock(); defer { lock.unlock() }
        prefix = true
        until = ahead < 12 ? ProcessInfo.processInfo.systemUptime + 4 : 0
    }

    static func done() {
        lock.lock(); defer { lock.unlock() }
        prefix = false
        until = 0
    }

    private static func left() -> Double {
        lock.lock(); defer { lock.unlock() }
        return until - ProcessInfo.processInfo.systemUptime
    }

    /// Returns the milliseconds waited. A cancelled request stops waiting at once.
    @discardableResult
    static func wait() async -> Int {
        let started = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            // `playing` keeps moving the end on: one request never waits more than 4 s in all.
            let now = ProcessInfo.processInfo.systemUptime
            let remaining = min(left(), started + 4 - now)
            guard remaining > 0 else { break }
            try? await Task.sleep(nanoseconds: UInt64(min(remaining, 0.2) * 1e9))
        }
        return Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
    }
}
