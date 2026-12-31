import Foundation

/// Finds the words of one song at a time, off the main thread, and keeps them.
actor WordAlignQueue {
    static let shared = WordAlignQueue()
    private struct Job {
        let task: Task<WordTimes?, Never>
        /// The recording being heard and the id it is listed under.
        let videoId: String
        let listed: String
        var progress = 0.0
    }

    private let store: WordTimeStore
    private var running: [String: Job] = [:]
    private var last: Task<WordTimes?, Never>?
    private var skipped: Set<String> = []

    init(store: WordTimeStore = WordTimeStore()) { self.store = store }

    static let enabledKey = "phone.wordAlign"
    static let unfinishedKey = "phone.wordAlign.unfinished"

    /// A crash inside the model cannot be caught. After two runs in a row that never came back the switch turns
    /// itself off, so that opening a song's words does not close the app again and again.
    static func mayRun(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.integer(forKey: unfinishedKey) < 2 { return true }
        defaults.set(false, forKey: enabledKey)
        defaults.set(0, forKey: unfinishedKey)
        Diag.log("wordAlign", ["off": "unfinished"])
        return false
    }

    /// Before the person turns the switch on. «Рядками» chosen earlier would hide every word that is found, so the
    /// text goes back to choosing by itself; old unfinished runs do not count against the new try.
    static func prepareSwitchOn(_ defaults: UserDefaults = .standard) {
        let lighting = "phone.lyrics.progressive"
        if defaults.object(forKey: lighting) != nil, !defaults.bool(forKey: lighting) {
            defaults.removeObject(forKey: lighting)
        }
        defaults.set(0, forKey: unfinishedKey)
    }

    enum Gate: Equatable {
        case go
        case wait(String)
        case stop(String)
    }

    static func gate(lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
                     thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
                     inactive: Bool = PhoneResources.shared.inactive) -> Gate {
        if lowPower { return .stop("lowPower") }
        // Waiting would keep the model and the song's sound in memory under music playing in the background, and iOS
        // ends such an app first. The song is heard again when its words are next opened.
        if inactive { return .stop("background") }
        if thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue { return .wait("heat") }
        return .go
    }

    /// nil: nothing was found, or the work was stopped; the reason goes to the diagnostics.
    func times(for key: String, videoId: String, listed: String, lines: [PhoneLyrics.Line], file: URL,
               expectedLength: Double?) async -> WordTimes? {
        if let known = store.times(for: key) { return known }
        if Task.isCancelled { return nil }
        if let job = running[key] { return await wait(for: job.task, key: key) }
        let previous = last, store = store
        let task = Task.detached(priority: .utility) { () -> WordTimes? in
            _ = await previous?.value
            let began = Date()
            let pace = WordPace()
            // Also before the model is loaded.
            if let why = await pace.pass() {
                Self.report(key, lines: lines, why: why, stats: AlignStats(), pace: pace, began: began)
                return nil
            }
            guard Self.mayRun() else {
                Self.report(key, lines: lines, why: "crashGuard", stats: AlignStats(), pace: pace, began: began)
                return nil
            }
            let defaults = UserDefaults.standard
            let before = defaults.integer(forKey: Self.unfinishedKey)
            defaults.set(before + 1, forKey: Self.unfinishedKey)
            pace.counted = before
            let result = await WordAligner.shared.align(
                lines: lines, file: file, expectedLength: expectedLength,
                wait: { await pace.pass() },
                progress: { done in Task { await self.note(key, progress: done) } })
            defaults.set(0, forKey: Self.unfinishedKey)
            let stats = await WordAligner.shared.stats
            var times: WordTimes?
            var why = "-"
            switch result {
            case .found(let found):
                let new = WordTimes(lines: found.map { $0?.starts }, ends: found.map { $0?.ends })
                if WordAlignMath.lines(lines, with: new.lines, ends: new.ends) == nil { why = "fewLines" }
                times = new
            case .none(let reason):
                why = reason
                // Words that are not heard are a matter of the song: it is not worked through again.
                if reason == "notHeard" {
                    let none = [[Double]?](repeating: nil, count: lines.count)
                    store.save(WordTimes(lines: none, ends: none), for: key)
                }
            }
            if let times { store.save(times, for: key) }
            Diag.model(since: began)
            Self.report(key, lines: lines, why: why, stats: stats, pace: pace, began: began,
                        done: times != nil)
            return times
        }
        running[key] = Job(task: task, videoId: videoId, listed: listed)
        last = task
        return await wait(for: task, key: key)
    }

    /// The work goes on when the panel closes, and is saved.
    private func wait(for task: Task<WordTimes?, Never>, key: String) async -> WordTimes? {
        let times = await task.value
        if running[key]?.task == task { running[key] = nil }
        return times
    }

    /// Another song plays: the work on others stops, unless it is half done or more.
    func songChanged(to videoId: String?) {
        for (key, job) in running where job.videoId != videoId && job.listed != videoId && job.progress < 0.5 {
            job.task.cancel()
            running[key] = nil
        }
    }

    var jobs: Int { running.count }

    /// On a memory warning, or when the switch goes off: every job stops after the stretch it is
    /// on, and the model can leave memory.
    func cancelAll(why: String = "memory") {
        guard !running.isEmpty else { return }
        for job in running.values { job.task.cancel() }
        running = [:]
        Diag.log("wordAlign", ["off": why])
    }

    private func note(_ key: String, progress: Double) {
        running[key]?.progress = progress
    }

    /// Why a song was never asked for, once per song.
    func noteSkipped(_ videoId: String, why: String) {
        guard skipped.insert(videoId + why).inserted else { return }
        Diag.log("wordAlign", ["tag": Diag.tag(videoId), "done": "no", "why": why])
    }

    private static func report(_ key: String, lines: [PhoneLyrics.Line], why: String, stats: AlignStats,
                               pace: WordPace, began: Date, done: Bool = false) {
        var report: [String: String] = [:]
        report["tag"] = Diag.tag(key)
        report["ms"] = "\(Int(Date().timeIntervalSince(began) * 1000))"
        report["done"] = done ? "yes" : "no"
        report["why"] = why
        report["lines"] = "\(lines.count)"
        report["tried"] = "\(stats.tried)"
        report["accepted"] = "\(stats.accepted)"
        report["share"] = "\(stats.tried > 0 ? stats.accepted * 100 / stats.tried : 0)"
        report["nan"] = "\(stats.stepsWithNaN)"
        report["lang"] = stats.language
        report["load"] = "\(stats.loadMilliseconds)"
        report["mem"] = "\(Diag.footprintMB())"
        report["encMs"] = "\(Int(stats.encodeMs))"
        report["decMs"] = "\(Int(stats.decodeMs))"
        report["settleMs"] = "\(stats.settleMs)"
        report["stretches"] = "\(stats.stretches)"
        report["sure"] = "\(stats.sure)"
        report["peakMem"] = "\(stats.peakMB)"
        report["waitMs"] = "\(pace.waitedMs)"
        report["waited"] = pace.reason
        report["thermal"] = ["n", "f", "s", "c"][min(max(ProcessInfo.processInfo.thermalState.rawValue, 0), 3)]
        Diag.log("wordAlign", report)
    }
}

/// Waits while the phone is hot; ends the job in the background. One job uses it, one step after another.
private final class WordPace: @unchecked Sendable {
    var waitedMs = 0
    var reason = "-"
    /// The unfinished runs before this one, once this one is counted.
    var counted: Int?

    /// nil: go on. Otherwise why the job ends.
    func pass() async -> String? {
        var paused = false
        while true {
            if Task.isCancelled { return "songChanged" }
            switch WordAlignQueue.gate() {
            case .go:
                if paused, let counted { UserDefaults.standard.set(counted + 1, forKey: WordAlignQueue.unfinishedKey) }
                return nil
            case .stop(let why):
                return why
            case .wait(let why):
                reason = why
                // An app that iOS ends while it waits is not a crash in the model.
                if !paused, let counted {
                    UserDefaults.standard.set(counted, forKey: WordAlignQueue.unfinishedKey)
                    paused = true
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                waitedMs += 2000
            }
        }
    }
}
