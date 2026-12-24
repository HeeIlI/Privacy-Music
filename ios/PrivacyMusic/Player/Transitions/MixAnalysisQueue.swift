import Foundation

/// Computes song maps one at a time, off the main thread, and keeps them.
actor MixAnalysisQueue {
    static let shared = MixAnalysisQueue()
    private let store: TrackMapStore
    private var running: [String: Task<TrackMap?, Never>] = [:]
    private var last: Task<TrackMap?, Never>?

    init(store: TrackMapStore = TrackMapStore()) { self.store = store }

    private static var cool: Bool {
        let thermal = ProcessInfo.processInfo.thermalState
        return thermal != .serious && thermal != .critical && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// `key`: the video id, or the path of an imported file. nil: unreadable, cancelled, or the phone is hot.
    func map(for key: String, file: URL) async -> TrackMap? {
        if let known = store.map(for: key) { return known }
        if let task = running[key] { return await task.value }
        // Not the `.extras` lane: it stops in the background, and music mostly plays with the screen locked.
        guard Self.cool else { return nil }
        let previous = last, store = store
        let task = Task.detached(priority: .utility) { () -> TrackMap? in
            _ = await previous?.value
            // The phone may have warmed up while the song before was being read.
            guard Self.cool else { return nil }
            let began = Date()
            guard let features = await AudioFeatures.read(file), let map = TrackAnalyzer.map(features) else { return nil }
            store.save(map, for: key)
            let spent = Int(Date().timeIntervalSince(began) * 1000)
            Diag.log("mixMap", ["tag": Diag.tag(key), "ms": "\(spent)"])
            return map
        }
        running[key] = task
        last = task
        let map = await task.value
        running[key] = nil
        return map
    }
}
