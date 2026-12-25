import CoreML
import Foundation

/// PLAN-ios-mix4: the two small networks of the mixer, loaded once, lazily, off the main thread.
enum MixModels {
    /// Neural Engine first; the GPU is left alone (it heats more for this size of network).
    static var configuration: MLModelConfiguration {
        let c = MLModelConfiguration()
        c.computeUnits = .cpuAndNeuralEngine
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
            slot = try MLModel(contentsOf: url, configuration: configuration)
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
}
