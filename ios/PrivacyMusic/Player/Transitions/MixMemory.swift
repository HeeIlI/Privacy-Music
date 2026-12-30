import Foundation

/// How much memory the mix takes on this phone: the highest rise of the app's footprint while a song is analysed
/// or a bridge is rendered. Numbers only; the highest of each build is kept for the diagnostics.
enum MixMemory {
    enum Kind: String {
        case analysis, bridge, editor, warm
    }

    /// What the mix may take on top of the app, in MB.
    static let limit = 100

    static func key(_ kind: Kind) -> String {
        "diag.mixMem.\(kind.rawValue).\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")"
    }

    static func saved(_ kind: Kind, _ defaults: UserDefaults = .standard) -> Int? {
        defaults.object(forKey: key(kind)) as? Int
    }

    /// Keeps the highest.
    static func record(_ kind: Kind, peak: Int, _ defaults: UserDefaults = .standard) {
        if let old = saved(kind, defaults), old >= peak { return }
        defaults.set(peak, forKey: key(kind))
    }

    private final class Peak: @unchecked Sendable {
        private let lock = NSLock()
        private var highest = 0

        func take(_ value: Int) {
            lock.lock(); defer { lock.unlock() }
            highest = max(highest, value)
        }

        var value: Int {
            lock.lock(); defer { lock.unlock() }
            return highest
        }
    }

    /// Runs the work, watching the footprint twenty times a second.
    static func track<T>(_ kind: Kind, defaults: UserDefaults = .standard, _ work: () async -> T) async -> T {
        let base = Diag.footprintMB()
        let peak = Peak()
        peak.take(base)
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50))
        timer.setEventHandler { peak.take(Diag.footprintMB()) }
        timer.resume()
        let result = await work()
        peak.take(Diag.footprintMB())
        timer.cancel()
        let more = max(0, peak.value - base)
        record(kind, peak: more, defaults)
        Diag.log("mixMem", ["kind": kind.rawValue, "base": "\(base)", "peak": "+\(more)"])
        return result
    }
}
