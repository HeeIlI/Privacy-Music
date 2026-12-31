import Foundation

/// What each step of the mixer's models takes of the processor on this phone. A step (a load, one piece computed)
/// cannot be interrupted, and iOS ends an app that takes 80 % of a core for a minute behind a locked screen, music
/// included (27.12, 29.12, 1.01). So beside music runs only what was measured to be short, and in the background
/// with rests in between.
enum ModelCost {
    /// Seconds of the processor one step beside music may take: half of what `CPUStrain` allows in its window.
    static let most = 5.0
    static let steps = ["BeatThisSmall.load", "BeatThisSmall.run", "VocalsUMXHQ.load", "VocalsUMXHQ.run"]

    private static let lock = NSLock()
    /// By build and system: either may throw away what iOS compiled, and the first load is dear again.
    static let stamp = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") + ":"
        + MixModels.modelsKey + ":" + ProcessInfo.processInfo.operatingSystemVersionString
    private static func key(_ step: String) -> String { "mix.cost." + step }

    /// Seconds of the processor the step took last time; nil: never run to its end on this build.
    static func known(_ step: String, _ defaults: UserDefaults = .standard) -> Double? {
        guard let kept = defaults.dictionary(forKey: key(step)), kept["stamp"] as? String == stamp else { return nil }
        return kept["cpu"] as? Double
    }

    static func note(_ step: String, cpu: Double, _ defaults: UserDefaults = .standard) {
        defaults.set(["stamp": stamp, "cpu": cpu] as [String: Any], forKey: key(step))
    }

    static func fits(_ step: String, _ defaults: UserDefaults = .standard) -> Bool {
        known(step, defaults).map { $0 <= most } ?? false
    }
    static func tooDear(_ step: String, _ defaults: UserDefaults = .standard) -> Bool {
        known(step, defaults).map { $0 > most } ?? false
    }
    static var allFit: Bool { steps.allSatisfy { fits($0) } }

    // MARK: a step that never came to its end

    static let openKey = "mix.cost.open"
    private static var endedKey: String { "mix.cost.ended." + stamp }
    static let mostEnded = 2

    /// The app was closed inside a step: said once, at the next start.
    static func takeStock(_ defaults: UserDefaults = .standard) {
        guard let step = defaults.string(forKey: openKey) else { return }
        defaults.removeObject(forKey: openKey)
        defaults.set(defaults.integer(forKey: endedKey) + 1, forKey: endedKey)
        Diag.log("mixModel", ["name": step, "step": "unfinished"])
    }

    /// Twice closed inside a step: the warm-up no longer starts by itself on this build.
    static func endedTooOften(_ defaults: UserDefaults) -> Bool { defaults.integer(forKey: endedKey) >= mostEnded }
    static var gaveUp: Bool { endedTooOften(.standard) }

    /// Runs one step, written down before and after: one that never ends is then seen in the report.
    static func step<T>(_ name: String, _ defaults: UserDefaults = .standard, _ work: () throws -> T) rethrows -> T {
        defaults.set(name, forKey: openKey)
        Diag.log("mixModel", ["name": name, "step": "begin"])
        let mark = ModelPace.Mark.now
        defer { defaults.removeObject(forKey: openKey) }
        let result = try work()
        let spent = ModelPace.Mark.now.since(mark)
        note(name, cpu: spent.cpu, defaults)
        Diag.log("mixModel", ["name": name, "step": "end", "ms": "\(Int(spent.wall * 1000))",
                              "cpuMs": "\(Int(spent.cpu * 1000))"])
        return result
    }
}

/// Rests between the pieces a model computes in the background, so that the app stays well under what iOS allows.
enum ModelPace {
    /// The share of one core the models may take behind a locked screen, with room left for the music itself.
    static let share = 0.3

    struct Mark {
        var wall: Double, cpu: Double
        static var now: Mark { Mark(wall: ProcessInfo.processInfo.systemUptime, cpu: CPUGuard.cpuSeconds()) }
        func since(_ from: Mark) -> Mark { Mark(wall: wall - from.wall, cpu: cpu - from.cpu) }
    }

    /// Seconds to rest after a piece that took `spent`.
    static func rest(after spent: Mark, background: Bool) -> Double {
        background ? max(0, spent.cpu / share - spent.wall) : 0
    }

    /// Rests after the piece begun at `mark`; coming back to the screen ends the rest, and so does a cancelled task.
    static func rest(since mark: Mark, background: () -> Bool = { WorkState.now.background }) throws {
        let until = Mark.now.wall + rest(after: Mark.now.since(mark), background: background())
        while Mark.now.wall < until, background() {
            try Task.checkCancellation()
            Thread.sleep(forTimeInterval: min(0.25, max(0.01, until - Mark.now.wall)))
        }
    }
}
