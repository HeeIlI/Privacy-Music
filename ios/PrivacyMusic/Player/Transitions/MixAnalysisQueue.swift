import Foundation

/// Computes song maps one at a time, off the main thread, and keeps them.
actor MixAnalysisQueue {
    static let shared = MixAnalysisQueue()
    private let store: TrackMapStore
    private var running: [String: (task: Task<TrackMap?, Never>, waiters: Int)] = [:]
    private var last: Task<TrackMap?, Never>?

    init(store: TrackMapStore = TrackMapStore()) { self.store = store }

    private static var cool: Bool {
        let thermal = ProcessInfo.processInfo.thermalState
        return thermal != .serious && thermal != .critical && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Whether the song's map is already saved: then asking for it costs nothing.
    func knows(_ key: String) -> Bool { store.map(for: key) != nil }

    /// `key`: the video id, or the path of an imported file. nil: unreadable, cancelled, or the phone is hot.
    func map(for key: String, file: URL) async -> TrackMap? {
        if let known = store.map(for: key) { return known }
        if Task.isCancelled { return nil }
        if let job = running[key] {
            running[key] = (job.task, job.waiters + 1)
            return await wait(for: job.task, key: key)
        }
        // Not the `.extras` lane: it stops in the background, and music mostly plays with the screen locked.
        guard Self.cool else { return nil }
        let previous = last, store = store
        let task = Task.detached(priority: .utility) { () -> TrackMap? in
            _ = await previous?.value
            // The phone may have warmed up while the song before was being read.
            guard Self.cool, !Task.isCancelled else { return nil }
            let began = Date()
            guard let features = await AudioFeatures.read(file), let map = TrackAnalyzer.map(features) else { return nil }
            store.save(map, for: key)
            let spent = Int(Date().timeIntervalSince(began) * 1000)
            Diag.log("mixMap", ["tag": Diag.tag(key), "ms": "\(spent)"])
            return map
        }
        running[key] = (task, 1)
        last = task
        return await wait(for: task, key: key)
    }

    /// Waits for the analysis; when the last one who wanted it has given up (the song was skipped), it stops.
    private func wait(for task: Task<TrackMap?, Never>, key: String) async -> TrackMap? {
        let map = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.leave(key, task) }
        }
        if running[key]?.task == task { running[key] = nil }
        return map
    }

    private func leave(_ key: String, _ task: Task<TrackMap?, Never>) {
        guard let job = running[key], job.task == task else { return }
        if job.waiters > 1 {
            running[key] = (job.task, job.waiters - 1)
        } else {
            job.task.cancel()
            running[key] = nil
        }
    }
}
