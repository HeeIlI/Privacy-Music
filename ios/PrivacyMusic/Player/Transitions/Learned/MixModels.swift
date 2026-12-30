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
                choice: UserDefaults.standard.string(forKey: unitsKey("VocalsUMXHQ"))?.contains(":" + modelsKey + " ") == true)
    }

    // MARK: - The warm-up

    /// One warm-up's stop order. A model that is already loading cannot be interrupted; nothing starts after it.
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
            return given ?? (MixModels.cool ? nil : "heat")
        }

        var goOn: Bool { why == nil }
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
    }

    @MainActor private static var idleWait: Task<Void, Never>?
    /// How many warm-ups were begun; for tests.
    @MainActor static var warmStarts = 0
    /// Whether there is anything to warm up for. Tests replace these three.
    @MainActor static var warmNeeded: @MainActor () -> Bool = { MixSettings.on && !ready && !MixHealth.gaveUp }
    /// Only with the app open, on the charger and cool.
    @MainActor static var warmAllowed: @MainActor () -> Bool = {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let battery = UIDevice.current.batteryState
        return (battery == .charging || battery == .full) && cool
            && UIApplication.shared.applicationState != .background
    }
    /// The work itself; nil: stopped, or no answer.
    nonisolated(unsafe) static var warmWork: @Sendable (WarmToken) -> Bool? = { token in
        chooseVocalsUnits(token)
        unload()
        guard token.goOn else { return nil }
        return MixHealth.verify(token)
    }

    /// Call with false at every pause: the warm-up starts only if nothing plays for `delay` seconds after it.
    /// With true (music starts) a waiting one is dropped and a running one told to stop.
    @MainActor static func prewarmIfIdle(playing: Bool, delay: Double = idleDelay) {
        idleWait?.cancel()
        idleWait = nil
        guard !playing else { return stopWarm("music") }
        guard warmNeeded() else { return }
        idleWait = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) } catch { return }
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
        guard !warming, warmNeeded(), warmAllowed(), PlayerController.shared?.isPlaying != true else { return }
        let token = WarmToken()
        setRunning(token)
        warmStarts += 1
        let work = warmWork
        Task.detached(priority: .background) {
            await ModelGate.shared.enter()
            let began = Date()
            Diag.log("mixModel", ["name": "prewarm", "step": "start"])
            let verdict = token.goOn ? work(token) : nil
            unload()
            let why = token.why
            // Without an answer the models stay unused, and the next chance tries once more.
            if verdict != nil && why == nil { UserDefaults.standard.set(stamp, forKey: readyKey) }
            await ModelGate.shared.leave()
            var fields = ["name": "prewarm", "step": why == nil ? "done" : "stop",
                          "ms": "\(Int(Date().timeIntervalSince(began) * 1000))"]
            if let why { fields["why"] = why }
            Diag.log("mixModel", fields)
            setRunning(nil)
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
