import CoreML
import Foundation
import UIKit

/// PLAN-ios-mix4: the two small networks of the mixer, loaded once, lazily, off the main thread.
enum MixModels {
    /// The GPU is left alone (it heats more for networks of this size). The beat model runs on the processor:
    /// compiling it for the Neural Engine took half a minute, and much of it ran on the processor anyway. The voice
    /// model goes to the Neural Engine unless `prewarmIfIdle` measured the processor nearly as fast.
    /// `warmed`: false until this build's warm-up has been at the voice model. Until then it runs on the processor:
    /// its first load for the Neural Engine compiles it, minutes of heat.
    static func units(_ name: String, stored: String?, stamp: String, warmed: Bool = true) -> MLComputeUnits {
        guard name == "VocalsUMXHQ", warmed else { return .cpuOnly }
        return stored == stamp + " cpu" ? .cpuOnly : .cpuAndNeuralEngine
    }

    static func processorWillDo(processor: Double, engine: Double) -> Bool { processor <= 1.5 * engine }

    private static func unitsKey(_ name: String) -> String { "mix.units." + name }

    private static func units(_ name: String) -> MLComputeUnits {
        let stored = UserDefaults.standard.string(forKey: unitsKey(name))
        return units(name, stored: stored, stamp: stamp,
                     warmed: stored?.hasPrefix(stamp + " ") == true || warmedThisBuild)
    }

    /// The processor unless the Neural Engine is clearly faster, or when only the engine goes over the memory the
    /// mix may take.
    static func vocalsChoice(processor: Double, engine: Double, processorMB: Int, engineMB: Int) -> String {
        if engineMB > MixMemory.limit && processorMB <= MixMemory.limit { return " cpu" }
        return processorWillDo(processor: processor, engine: engine) ? " cpu" : " ane"
    }

    static func unitsName(_ name: String) -> String { units(name) == .cpuOnly ? "cpu" : "ane" }

    private static func configuration(_ units: MLComputeUnits) -> MLModelConfiguration {
        let c = MLModelConfiguration()
        c.computeUnits = units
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
        guard !failed, let url = url(name) else { return nil }
        let began = Date()
        do {
            slot = try MLModel(contentsOf: url, configuration: configuration(units(name)))
        } catch {
            failed = true
            return nil
        }
        Diag.log("mixModel", ["name": name, "ms": "\(Int(Date().timeIntervalSince(began) * 1000))"])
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

    static let readyKey = "mix.models.ready"
    /// The first load of an installed build compiles the networks for the Neural Engine (35 s and more on a phone,
    /// hot): never during music. Until `prewarmIfIdle` has run, the mixer uses its plain analysis.
    private static var stamp: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") + ":" + modelsKey
    }
    static var warmedThisBuild: Bool { UserDefaults.standard.string(forKey: readyKey) == stamp }
    /// A new build with the same models does not wait for the charger again: a good verdict and a choice of where
    /// the voice model runs, made by an earlier build, are enough.
    static func isReady(available: Bool, warmed: Bool, good: Bool, choice: Bool) -> Bool {
        !available || warmed || (good && choice)
    }
    static var ready: Bool {
        isReady(available: available, warmed: warmedThisBuild, good: MixHealth.goodForTheseModels,
                choice: processorFast || UserDefaults.standard.string(forKey: unitsKey("VocalsUMXHQ"))?
                    .contains(":" + modelsKey + " ") == true)
    }

    /// The most seconds six seconds of a song may take the voice model on the processor for it to be used there.
    static let pieceLimit = 1.0
    static let processorKey = "mix.cpu.fast"
    /// Measured by the quick check, kept by the models: the mix then works without the Neural Engine, whose
    /// compiling takes minutes and waits for the charger.
    static var processorFast: Bool { UserDefaults.standard.string(forKey: processorKey) == modelsKey }
    static func noteProcessor(seconds: Double) {
        UserDefaults.standard.set(modelsKey + (seconds <= pieceLimit ? "" : " slow"), forKey: processorKey)
    }
    static var processorMeasured: Bool {
        UserDefaults.standard.string(forKey: processorKey)?.hasPrefix(modelsKey) == true
    }

    // MARK: - The warm-up

    /// One warm-up's stop order. A model that is already loading cannot be interrupted; nothing starts after it.
    final class WarmToken: @unchecked Sendable {
        private let lock = NSLock()
        private var order: String?
        /// A warm-up the person asked for may go on on a slightly warm phone.
        private let fairOK: Bool

        init(fairOK: Bool = false) { self.fairOK = fairOK }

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
            return given ?? (MixModels.heatReason(ProcessInfo.processInfo.thermalState,
                                                  lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                  fairOK: fairOK))
        }

        var goOn: Bool { why == nil }
    }

    /// "lowPower", "heat", or nil when warm-up work may run.
    static func heatReason(_ thermal: ProcessInfo.ThermalState, lowPower: Bool, fairOK: Bool) -> String? {
        if lowPower { return "lowPower" }
        return thermal == .nominal || (fairOK && thermal == .fair) ? nil : "heat"
    }

    /// Why the warm-up may not start now; nil: it may. `asked`: by the button, which needs no charger. `night`:
    /// the background job, which runs off screen.
    static func waitReason(playing: Bool, charging: Bool, thermal: ProcessInfo.ThermalState, lowPower: Bool,
                           background: Bool, asked: Bool = false, night: Bool = false) -> String? {
        if playing { return "playing" }
        if background && !night { return "background" }
        if let heat = heatReason(thermal, lowPower: lowPower, fairOK: asked) { return heat }
        return charging || asked ? nil : "notCharging"
    }

    @MainActor private static func waitReasonNow(asked: Bool = false, night: Bool = false) -> String? {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let battery = UIDevice.current.batteryState
        return waitReason(playing: PlayerController.shared?.isPlaying == true,
                          charging: battery == .charging || battery == .full,
                          thermal: ProcessInfo.processInfo.thermalState,
                          lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                          background: UIApplication.shared.applicationState == .background,
                          asked: asked, night: night)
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

    /// Steps of a warm-up: the voice model timed on the processor and on the engine, the beat model loaded, the check.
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

    /// A pause becomes an idle only after this long: calls, voice messages and Siri pause for seconds.
    static let idleDelay: Double = 120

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
    /// Whether there is anything to warm up for. Tests replace these three.
    @MainActor static var warmNeeded: @MainActor () -> Bool = {
        MixSettings.on && available && !warmedThisBuild && !MixHealth.gaveUp && MixHealth.known != false
    }
    /// Only with the app open, on the charger and cool.
    @MainActor static var warmAllowed: @MainActor () -> Bool = {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let battery = UIDevice.current.batteryState
        return (battery == .charging || battery == .full) && cool
            && UIApplication.shared.applicationState != .background
    }
    /// The work itself; nil: stopped, or no answer.
    nonisolated(unsafe) static var warmWork: @Sendable (WarmToken) -> Bool? = { token in
        // The answer on the processor first: it takes seconds, and the mix can work from then on.
        guard let good = MixHealth.verify(token) else { return nil }
        guard good else { return false }
        unload()
        chooseVocalsUnits(token)
        guard token.goOn else { return nil }
        guard unitsName("VocalsUMXHQ") == "ane" else { return true }
        // Not trusted on the engine until it has answered there too.
        let agrees = MixHealth.again(token)
        unload()
        if agrees == nil {
            UserDefaults.standard.removeObject(forKey: unitsKey("VocalsUMXHQ"))
        } else if agrees == false {
            UserDefaults.standard.set(stamp + " cpu", forKey: unitsKey("VocalsUMXHQ"))
        }
        return agrees == nil ? nil : true
    }

    /// The quick check needs no charger and only a short quiet: both models on the processor, one known piece each.
    /// It also runs with the screen locked: she pauses there or by a call, and hardly ever with the app open
    /// (diagnostics of 31.12: seven waits, no start). iOS gives a few seconds for it (`BackgroundTime`).
    @MainActor static var quickDelay: Double = 4
    /// A phone on which it never gets to its end is not asked again and again; the button and the charger are left.
    static let quickTries = 6
    private static var triesKey: String { "mix.quick.tries." + stamp }
    static var quickTried: Int { UserDefaults.standard.integer(forKey: triesKey) }
    @MainActor static var quickNeeded: @MainActor () -> Bool = {
        #if targetEnvironment(simulator)
        return false // its answer is known to be wrong (`MixHealth.check`)
        #else
        return MixSettings.on && available && !ready && !MixHealth.gaveUp && MixHealth.known != false
            && !processorMeasured && quickTried < quickTries
        #endif
    }
    nonisolated(unsafe) static var quickWork: @Sendable (WarmToken) -> Bool? = { token in
        guard MixHealth.known == true else { return MixHealth.verify(token) }
        // Found good by an earlier build that did not time the processor.
        let agrees = MixHealth.again(token)
        if agrees == false { noteProcessor(seconds: .infinity) }
        return agrees
    }

    /// Call with false at every pause: the warm-up starts only if nothing plays for `delay` seconds after it.
    /// With true (music starts) a waiting one is dropped and a running one told to stop.
    @MainActor static func prewarmIfIdle(playing: Bool, delay: Double = idleDelay) {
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
            var left = delay
            if delay > quickDelay, !warming, quickNeeded() {
                let time = BackgroundTime()
                do { try await Task.sleep(nanoseconds: UInt64(quickDelay * 1e9)) } catch { return time.end() }
                left -= quickDelay
                startQuick(time)
            }
            do { try await Task.sleep(nanoseconds: UInt64(left * 1e9)) } catch { return }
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
        guard warmAllowed(), PlayerController.shared?.isPlaying != true else {
            if let why = waitReasonNow() { noteWait(why) }
            return
        }
        run(WarmToken())
    }

    @MainActor private static func startQuick(_ time: BackgroundTime) {
        guard !warming, quickNeeded(), !time.over else { return time.end() }
        if let why = waitReasonNow(asked: true, night: true) {
            noteWait(why)
            return time.end()
        }
        UserDefaults.standard.set(quickTried + 1, forKey: triesKey)
        run(WarmToken(fairOK: true), quick: true) { _ in Task { @MainActor in time.end() } }
    }

    /// The app left the screen. The quick check goes on in the time iOS gave it; the long one stops.
    @MainActor static func enteredBackground() {
        if !runningQuick { stopWarm("background") }
    }
    @MainActor private static var runningQuick = false

    /// The seconds iOS lets the app work on after the music stopped off the screen.
    @MainActor private final class BackgroundTime {
        private var id = UIBackgroundTaskIdentifier.invalid
        private(set) var over = false

        init() {
            id = UIApplication.shared.beginBackgroundTask(withName: "mix.quick") { [weak self] in
                MainActor.assumeIsolated {
                    MixModels.stopWarm("expired")
                    self?.end()
                }
            }
        }

        func end() {
            over = true
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    /// From the button: no charger needed, but not beside music and not on a hot phone. The quick check when nothing
    /// is known yet; the long way only where the processor alone was too slow.
    @MainActor static func startNow() {
        guard !warming, available, !ready else { return }
        if let why = waitReasonNow(asked: true) { return noteWait(why) }
        run(WarmToken(fairOK: true), quick: !processorMeasured)
    }

    /// The night job. `finished` is told whether the warm-up got to its end.
    @MainActor static func startNight(_ finished: @escaping @Sendable (Bool) -> Void) {
        guard !warming, warmNeeded() else { return finished(false) }
        if let why = waitReasonNow(night: true) {
            noteWait(why)
            return finished(false)
        }
        run(WarmToken(), finished: finished)
    }

    @MainActor private static func run(_ token: WarmToken, quick: Bool = false,
                                       finished: (@Sendable (Bool) -> Void)? = nil) {
        lastWait = ""
        runningQuick = quick
        setRunning(token)
        warmStarts += 1
        let work = quick ? quickWork : warmWork
        Task.detached(priority: quick ? .utility : .background) {
            await ModelGate.shared.enter()
            let began = Date()
            Diag.log("mixModel", ["name": "prewarm", "step": "start", "kind": quick ? "quick" : "full"])
            let verdict = await MixMemory.track(.warm) { token.goOn ? work(token) : nil }
            unload()
            let why = token.why
            // Without an answer the models stay unused, and the next chance tries once more.
            if verdict != nil && why == nil && !quick { UserDefaults.standard.set(stamp, forKey: readyKey) }
            await ModelGate.shared.leave()
            var fields = ["name": "prewarm", "step": why == nil ? "done" : "stop", "ready": ready ? "1" : "0",
                          "ms": "\(Int(Date().timeIntervalSince(began) * 1000))"]
            if let why { fields["why"] = why }
            Diag.log("mixModel", fields)
            setRunning(nil)
            finished?(verdict != nil && why == nil)
        }
    }

    /// Times one piece of the voice model on the processor and on the Neural Engine, and keeps the choice.
    private static func chooseVocalsUnits(_ token: WarmToken) {
        #if !targetEnvironment(simulator)
        let name = "VocalsUMXHQ"
        guard let processor = bench(name, .cpuOnly, token) else { return }
        advance()
        guard let engine = bench(name, .cpuAndNeuralEngine, token) else { return }
        advance()
        let choice = vocalsChoice(processor: processor.run, engine: engine.run, processorMB: processor.mb,
                                  engineMB: engine.mb)
        UserDefaults.standard.set(stamp + choice, forKey: unitsKey(name))
        #endif
    }

    /// Seconds one piece takes once the model has run; nil: it could not be loaded or did not answer.
    private static func bench(_ name: String, _ units: MLComputeUnits, _ token: WarmToken) -> (run: Double, mb: Int)? {
        guard token.goOn, let url = url(name) else { return nil }
        return autoreleasepool { () -> (run: Double, mb: Int)? in
            do {
                let before = Diag.footprintMB()
                var began = Date()
                let model = try MLModel(contentsOf: url, configuration: configuration(units))
                let load = Date().timeIntervalSince(began)
                guard token.goOn else { return nil }
                let spectra = try VocalSplitter.Transform().spectra(MixHealth.wave(), from: 0, count: VocalSplitter.chunk)
                _ = try VocalSplitter.estimate(spectra.magnitudes, model: model)
                guard token.goOn else { return nil }
                began = Date()
                _ = try VocalSplitter.estimate(spectra.magnitudes, model: model)
                let run = Date().timeIntervalSince(began)
                let mb = Diag.footprintMB() - before
                Diag.log("mixBench", ["model": name, "units": units == .cpuOnly ? "cpu" : "ane",
                                      "loadMs": "\(Int(load * 1000))", "runMs": "\(Int(run * 1000))",
                                      "footprintMB": "\(mb)"])
                return (run, mb)
            } catch {
                Diag.log("mixBench", ["model": name, "error": "\(type(of: error))"])
                return nil
            }
        }
    }
}
