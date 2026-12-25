import Foundation

/// Computes song maps one at a time, off the main thread, and keeps them.
actor MixAnalysisQueue {
    static let shared = MixAnalysisQueue()
    private let store: TrackMapStore
    private var running: [String: (task: Task<TrackMap?, Never>, waiters: Int)] = [:]
    private var last: Task<TrackMap?, Never>?

    init(store: TrackMapStore = TrackMapStore()) { self.store = store }

    private static var cool: Bool { PhonePolicy.analysisAllowed(.now) }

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
            await ModelGate.shared.enter()
            let analysed = Task.isCancelled ? nil : await Self.analyse(file)
            await ModelGate.shared.leave()
            guard let map = analysed, !Task.isCancelled else { return nil }
            store.save(map, for: key)
            let spent = Int(Date().timeIntervalSince(began) * 1000)
            Diag.log("mixMap", ["tag": Diag.tag(key), "ms": "\(spent)", "src": map.source])
            return map
        }
        running[key] = (task, 1)
        last = task
        return await wait(for: task, key: key)
    }

    /// The model's beats first: where they are found, the system's voice classifier (the dearest part of the old
    /// analysis) does not run, and the splitter measures the voice instead.
    private static func analyse(_ file: URL) async -> TrackMap? {
        // A phone whose models answer wrongly keeps the old analysis.
        // A very long file keeps it too: the model needs the whole song in memory.
        let long = await AudioPCM.headerSeconds(file).map(AudioPCM.tooLong) ?? false
        let learned = !long && MixHealth.healthy() ? await LearnedBeats.analyse(file) : nil
        guard !Task.isCancelled,
              let features = await AudioFeatures.read(file, listening: learned == nil),
              let map = TrackAnalyzer.map(features, learned: learned) else { return nil }
        guard map.source == "model" else { return map }
        let windows = TrackAnalyzer.voiceWindows(map)
        var parts: [TrackAnalyzer.VoicePart] = []
        for (i, window) in windows.enumerated() {
            guard let stems = await VocalSplitter.split(file, from: window.from, length: window.length) else { break }
            parts.append(TrackAnalyzer.part(map, stems, head: i == 0, tail: i == windows.count - 1))
        }
        // A cancelled analysis is not saved half done.
        guard !Task.isCancelled else { return nil }
        guard let head = parts.first, parts.count == windows.count else { return map }
        return TrackAnalyzer.voiced(map, head: head, tail: parts[parts.count - 1])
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
