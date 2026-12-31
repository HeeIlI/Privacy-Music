import CoreML
import Foundation
import UIKit

/// PLAN-ios-mix4: the two small networks of the mixer, loaded once, lazily, off the main thread.
enum MixModels {
    /// Both run on the processor. The GPU heats more for networks of this size, and compiling for the Neural Engine
    /// takes minutes that nothing can interrupt.
    private static var configuration: MLModelConfiguration {
        let c = MLModelConfiguration()
        c.computeUnits = .cpuOnly
        return c
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var beatsModel: MLModel?
    nonisolated(unsafe) private static var vocalsModel: MLModel?
    nonisolated(unsafe) private static var failed = false

    static func url(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "mlmodelc") }

    /// nil when the model is missing or cannot be loaded: the mixer then uses its old analysis.
    static func beats() -> MLModel? { load(&beatsModel, "BeatThisSmall") }
    static func vocals() -> MLModel? { load(&vocalsModel, "VocalsUMXHQ") }

    private static func load(_ slot: inout MLModel?, _ name: String) -> MLModel? {
        lock.lock()
        defer { lock.unlock() }
        if let slot { return slot }
        // Beside music only a load known to be short: it cannot be interrupted (`ModelCost`).
        guard !failed, !besideMusic || ModelCost.fits(name + ".load"), let url = url(name) else { return nil }
        do {
            slot = try ModelCost.step(name + ".load") { try MLModel(contentsOf: url, configuration: configuration) }
        } catch {
            failed = true
            return nil
        }
        return slot
    }

    /// Gives the memory back (a memory warning, or the mixer switched off); the next use loads them again.
    /// Never waits: a model being loaded stays.
    static func unload() {
        guard lock.try() else { return }
        defer { lock.unlock() }
        beatsModel = nil
        vocalsModel = nil
    }

    /// Whether the learned analysis can run at all (both models present).
    static var available: Bool { url("BeatThisSmall") != nil && url("VocalsUMXHQ") != nil }

    /// Which models these are, by their size on disk: the same after an update that did not change them.
    static let modelsKey: String = ["BeatThisSmall", "VocalsUMXHQ"].map { name in
        guard let folder = url(name), let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        else { return "0" }
        var total = 0
        for case let file as URL in files { total += (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        return String(total)
    }.joined(separator: "-")

    /// The first load of an installed build compiles the networks (hot, and nothing can interrupt it): never during
    /// music. Until `prewarmIfIdle` has been through it, the mixer uses its plain analysis.
    static func isReady(available: Bool, good: Bool, fast: Bool, cheap: Bool) -> Bool {
        !available || (good && fast && cheap)
    }
    static var ready: Bool {
        isReady(available: available, good: MixHealth.known == true, fast: processorFast, cheap: ModelCost.allFit)
    }

    /// The most seconds six seconds of a song may take the voice model on the processor for it to be used there.
    static let pieceLimit = 1.0
    static let processorKey = "mix.cpu.fast"
    /// Measured by the check, kept by the models.
    static var processorFast: Bool { UserDefaults.standard.string(forKey: processorKey) == modelsKey }
    static func noteProcessor(seconds: Double) {
        UserDefaults.standard.set(modelsKey + (seconds <= pieceLimit ? "" : " slow"), forKey: processorKey)
    }
    static var processorMeasured: Bool {
        UserDefaults.standard.string(forKey: processorKey)?.hasPrefix(modelsKey) == true
    }

    // MARK: - The warm-up

    /// Whether music plays, as the player last said (`prewarmIfIdle`).
    nonisolated(unsafe) private static var musicOn = false
    static var besideMusic: Bool {
        warmLock.lock(); defer { warmLock.unlock() }
        return musicOn
    }
    static func noteMusic(_ on: Bool) {
        warmLock.lock(); defer { warmLock.unlock() }
        musicOn = on
    }

    /// The warm-up's stop order. A step that is already running cannot be interrupted; nothing starts after it.
    final class WarmToken: @unchecked Sendable {
        private let lock = NSLock()
        private var order: String?

        /// The first reason given stays.
        func stop(_ why: String) {
            lock.lock(); defer { lock.unlock() }
            if order == nil { order = why }
        }

        /// Why it has to stop now; nil: it may go on.
        var why: String? {
            lock.lock()
            let given = order
            lock.unlock()
            return given ?? (MixModels.besideMusic ? "music" : nil)
                ?? MixModels.heatReason(ProcessInfo.processInfo.thermalState,
                                        lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        }

        var goOn: Bool { why == nil }
    }

    /// "lowPower", "heat", or nil when warm-up work may run. It takes seconds, so a slightly warm phone will do.
    static func heatReason(_ thermal: ProcessInfo.ThermalState, lowPower: Bool) -> String? {
        if lowPower { return "lowPower" }
        return thermal == .nominal || thermal == .fair ? nil : "heat"
    }

    /// Why the warm-up may not start now; nil: it may. Never off the screen: iOS froze it there in the middle of a
    /// step, and the step went on two hours later beside music until iOS closed the app (1.01, build 1418).
    static func waitReason(playing: Bool, thermal: ProcessInfo.ThermalState, lowPower: Bool, background: Bool) -> String? {
        if playing { return "playing" }
        if background { return "background" }
        return heatReason(thermal, lowPower: lowPower)
    }

    @MainActor private static func waitReasonNow() -> String? {
        waitReason(playing: besideMusic || PlayerController.shared?.isPlaying == true,
                   thermal: ProcessInfo.processInfo.thermalState,
                   lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                   background: UIApplication.shared.applicationState != .active)
    }

    /// Why the last needed warm-up did not start, for the report.
    @MainActor private(set) static var lastWait = ""
    @MainActor private static var waitLogged = Date.distantPast
    @MainActor private static func noteWait(_ why: String) {
        lastWait = why
        guard Date().timeIntervalSince(waitLogged) >= 600 else { return }
        waitLogged = Date()
        Diag.log("mixModel", ["name": "prewarm", "step": "wait", "why": why])
    }

    /// Steps of a warm-up: each model loaded and asked once.
    static let steps = 4
    nonisolated(unsafe) private static var done = 0
    nonisolated(unsafe) private static var startedAt = Date()
    static func advance() {
        warmLock.lock(); defer { warmLock.unlock() }
        done = min(steps - 1, done + 1)
    }
    /// Percent done, and the seconds left once a step is there to judge by.
    static func progress(now: Date = Date()) -> (percent: Int, left: Int?) {
        warmLock.lock(); defer { warmLock.unlock() }
        let left = done > 0 ? Int(now.timeIntervalSince(startedAt) / Double(done) * Double(steps - done)) : nil
        return (done * 100 / steps, left)
    }

    static var cool: Bool {
        ProcessInfo.processInfo.thermalState == .nominal && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// A pause becomes an idle only after this long.
    static let idleDelay: Double = 4

    private static let warmLock = NSLock()
    nonisolated(unsafe) private static var running: WarmToken?
    static var warming: Bool {
        warmLock.lock(); defer { warmLock.unlock() }
        return running != nil
    }
    private static func setRunning(_ token: WarmToken?) {
        warmLock.lock(); defer { warmLock.unlock() }
        running = token
        if token != nil {
            done = 0
            startedAt = Date()
        }
    }

    @MainActor private static var idleWait: Task<Void, Never>?
    /// How many warm-ups were begun; for tests.
    @MainActor static var warmStarts = 0
    /// A phone on which it never gets to its end is not asked again and again; the button is left.
    static let mostTries = 20
    private static var triesKey: String { "mix.warm.tries." + ModelCost.stamp }
    /// Whether there is anything to warm up for. Tests replace these three.
    @MainActor static var warmNeeded: @MainActor () -> Bool = {
        #if targetEnvironment(simulator)
        return false // its answer is known to be wrong (`MixHealth.check`)
        #else
        return MixSettings.on && useful && !ModelCost.gaveUp && UserDefaults.standard.integer(forKey: triesKey) < mostTries
        #endif
    }
    /// Whether a warm-up could still make the models usable.
    private static var useful: Bool {
        available && !ready && !MixHealth.gaveUp && MixHealth.known != false
            && !(processorMeasured && !processorFast)
    }
    /// Only with the app on screen, nothing playing and the phone not hot.
    @MainActor static var warmAllowed: @MainActor () -> Bool = { waitReasonNow() == nil }
    /// The work itself; nil: stopped, or no answer.
    nonisolated(unsafe) static var warmWork: @Sendable (WarmToken) -> Bool? = { token in
        // Found good by an earlier build: what this one costs is still to be measured.
        let good = MixHealth.known == true ? MixHealth.again(token) : MixHealth.verify(token)
        // The first load compiles, and only the later ones happen beside music: a dear one is measured once more.
        for name in ["BeatThisSmall", "VocalsUMXHQ"] where good == true && ModelCost.tooDear(name + ".load") {
            unload()
            guard token.goOn else { return nil }
            _ = name == "BeatThisSmall" ? beats() : vocals()
        }
        // Dear every time: not on this phone, however fast a piece of sound is.
        if good == false || (good == true && ModelCost.steps.contains { ModelCost.tooDear($0) }) {
            noteProcessor(seconds: .infinity)
        }
        return good
    }

    /// Call with false at every pause and return to the app: the warm-up starts only if nothing plays for `delay`
    /// seconds after it. With true (music starts) a waiting one is dropped and a running one told to stop.
    @MainActor static func prewarmIfIdle(playing: Bool, delay: Double = idleDelay) {
        noteMusic(playing)
        let waited = idleWait != nil
        idleWait?.cancel()
        idleWait = nil
        guard !playing else {
            // A pause shorter than the wait is told apart from music that never paused.
            if !warming && warmNeeded() { noteWait(waited ? "recent" : "playing") }
            return stopWarm("music")
        }
        guard warmNeeded() else { return }
        idleWait = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) } catch { return }
            idleWait = nil
            startWarm()
        }
    }

    static func stopWarm(_ why: String) {
        warmLock.lock()
        let token = running
        warmLock.unlock()
        token?.stop(why)
    }

    @MainActor private static func startWarm() {
        // Asked again here: playback may have started by a way that dropped no wait.
        guard !warming, warmNeeded() else { return }
        guard warmAllowed() else {
            if let why = waitReasonNow() { noteWait(why) }
            return
        }
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: triesKey) + 1, forKey: triesKey)
        run()
    }

    /// The app left the screen: a waiting warm-up is dropped, and a running one starts no further step. Coming back
    /// asks again (`prewarmIfIdle`).
    @MainActor static func enteredBackground() {
        idleWait?.cancel()
        idleWait = nil
        stopWarm("background")
    }

    /// From the button: also after the tries are used up, but not beside music and not on a hot phone.
    @MainActor static func startNow() {
        guard !warming, available, !ready else { return }
        if let why = waitReasonNow() { return noteWait(why) }
        run()
    }

    /// Lets a step that is running when the app leaves the screen come to its end, so that iOS does not freeze it
    /// half done.
    @MainActor private final class BackgroundTime {
        private var id = UIBackgroundTaskIdentifier.invalid

        init() {
            id = UIApplication.shared.beginBackgroundTask(withName: "mix.warm") { [weak self] in
                MainActor.assumeIsolated {
                    MixModels.stopWarm("expired")
                    self?.end()
                }
            }
        }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    @MainActor private static func run() {
        let token = WarmToken(), time = BackgroundTime()
        lastWait = ""
        setRunning(token)
        warmStarts += 1
        let work = warmWork
        // Not at background priority: there a step of seconds ran for minutes, long enough for music to start beside it.
        Task.detached(priority: .userInitiated) {
            await ModelGate.shared.enter()
            let began = Date()
            Diag.log("mixModel", ["name": "prewarm", "step": "start"])
            let verdict = await MixMemory.track(.warm) { token.goOn ? work(token) : nil }
            unload()
            let why = token.why
            await ModelGate.shared.leave()
            var fields = ["name": "prewarm", "step": verdict != nil ? "done" : "stop", "ready": ready ? "1" : "0",
                          "ms": "\(Int(Date().timeIntervalSince(began) * 1000))"]
            if let why { fields["why"] = why }
            Diag.log("mixModel", fields)
            setRunning(nil)
            await time.end()
        }
    }
}
