import CoreML
import Foundation
import UIKit

/// PLAN-ios-mix4: the two small networks of the mixer, loaded once, lazily, off the main thread.
enum MixModels {
    /// The GPU is left alone (it heats more for networks of this size). The beat model runs on the processor:
    /// compiling it for the Neural Engine took half a minute, and much of it ran on the processor anyway. The voice
    /// model goes to the Neural Engine unless `prewarmIfIdle` measured the processor nearly as fast.
    static func units(_ name: String, stored: String?, stamp: String) -> MLComputeUnits {
        guard name == "VocalsUMXHQ" else { return .cpuOnly }
        return stored == stamp + " cpu" ? .cpuOnly : .cpuAndNeuralEngine
    }

    static func processorWillDo(processor: Double, engine: Double) -> Bool { processor <= 1.5 * engine }

    private static func unitsKey(_ name: String) -> String { "mix.units." + name }

    private static func units(_ name: String) -> MLComputeUnits {
        units(name, stored: UserDefaults.standard.string(forKey: unitsKey(name)), stamp: stamp)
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
    static var ready: Bool { !available || UserDefaults.standard.string(forKey: readyKey) == stamp }

    @MainActor private static var warming = false

    /// Only with the mixer on, on the charger, cool, and with nothing playing.
    @MainActor static func prewarmIfIdle(playing: Bool) {
        guard MixSettings.on, !ready, !playing, !warming, !MixHealth.gaveUp else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let battery = UIDevice.current.batteryState
        guard battery == .charging || battery == .full, ProcessInfo.processInfo.thermalState == .nominal,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        warming = true
        Task.detached(priority: .background) {
            await ModelGate.shared.enter()
            let began = Date()
            chooseVocalsUnits()
            unload()
            let verdict = MixHealth.verify()
            unload()
            // Without an answer the models stay unused, and the next chance tries once more.
            if verdict != nil { UserDefaults.standard.set(stamp, forKey: readyKey) }
            await ModelGate.shared.leave()
            Diag.log("mixModel", ["name": "prewarm", "ms": "\(Int(Date().timeIntervalSince(began) * 1000))"])
            await MainActor.run { warming = false }
        }
    }

    /// Times one piece of the voice model on the processor and on the Neural Engine, and keeps the choice.
    private static func chooseVocalsUnits() {
        #if !targetEnvironment(simulator)
        let name = "VocalsUMXHQ"
        guard let processor = bench(name, .cpuOnly), let engine = bench(name, .cpuAndNeuralEngine) else { return }
        let choice = processorWillDo(processor: processor, engine: engine) ? " cpu" : " ane"
        UserDefaults.standard.set(stamp + choice, forKey: unitsKey(name))
        #endif
    }

    /// Seconds one piece takes once the model has run; nil: it could not be loaded or did not answer.
    private static func bench(_ name: String, _ units: MLComputeUnits) -> Double? {
        guard let url = url(name) else { return nil }
        return autoreleasepool { () -> Double? in
            do {
                let before = Diag.footprintMB()
                var began = Date()
                let model = try MLModel(contentsOf: url, configuration: configuration(units))
                let load = Date().timeIntervalSince(began)
                let spectra = try VocalSplitter.Transform().spectra(MixHealth.wave(), from: 0, count: VocalSplitter.chunk)
                _ = try VocalSplitter.estimate(spectra.magnitudes, model: model)
                began = Date()
                _ = try VocalSplitter.estimate(spectra.magnitudes, model: model)
                let run = Date().timeIntervalSince(began)
                Diag.log("mixBench", ["model": name, "units": units == .cpuOnly ? "cpu" : "ane",
                                      "loadMs": "\(Int(load * 1000))", "runMs": "\(Int(run * 1000))",
                                      "footprintMB": "\(Diag.footprintMB() - before)"])
                return run
            } catch {
                Diag.log("mixBench", ["model": name, "error": "\(type(of: error))"])
                return nil
            }
        }
    }
}
