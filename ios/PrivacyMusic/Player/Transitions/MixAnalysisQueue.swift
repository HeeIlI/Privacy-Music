import Foundation

/// Computes song maps one at a time, off the main thread, and keeps them.
actor MixAnalysisQueue {
    static let shared = MixAnalysisQueue()
    private let store: TrackMapStore
    /// Whether the models may be used: true, false (none, or they answer wrongly), nil = not checked yet.
    private let models: @Sendable () -> Bool?
    private let read: @Sendable (URL) async -> TrackMap?
    private var running: [String: (task: Task<TrackMap?, Never>, waiters: Int, urgent: Bool)] = [:]
    private var last: Task<TrackMap?, Never>?
    /// Old maps already sent to be read again in this run of the app.
    private var upgraded: Set<String> = []

    init(store: TrackMapStore = TrackMapStore(),
         models: @escaping @Sendable () -> Bool? = { MixModels.available && MixModels.ready ? MixHealth.known : false },
         read: (@Sendable (URL) async -> TrackMap?)? = nil) {
        self.store = store
        self.models = models
        self.read = read ?? { await MixAnalysisQueue.analyse($0) }
    }

    private static func cool(_ urgent: Bool) -> Bool {
        let budget = MixPreparationBudget(.now)
        return urgent ? budget.canAnalyse : budget.canSplit
    }

    // Includes cache upgrades without a player waiter. Recheck at the time this actor runs.
    func cancelDisallowed() {
        for job in running.values where !Self.cool(job.urgent) { job.task.cancel() }
    }

    /// Why filling in the maps of a playlist has to stop now; nil = it may go on. `battery` is -1 when unknown.
    static func fillStop(_ state: WorkState, charging: Bool, battery: Float, busy: Bool) -> String? {
        if !PhonePolicy.analysisAllowed(state) { return state.lowPower ? "lowPower" : "hot" }
        if PhonePolicy.energySaving(state) { return "saving" }
        if !charging && battery <= 0.5 { return "battery" }
        if busy { return "transition" }
        return nil
    }

    /// Reads, one at a time and with a pause between them, songs already on the phone that have no map: at most
    /// twenty. `stop` is asked before each one.
    @discardableResult
    func fill(_ songs: [(key: String, file: URL)], stop: @Sendable () async -> String?,
              pause: UInt64 = 2_000_000_000) async -> (queued: Int, done: Int, why: String) {
        let waiting = Array(songs.filter { store.map(for: $0.key) == nil }.prefix(20))
        var done = 0, why = "end"
        for (i, song) in waiting.enumerated() {
            if i > 0 { try? await Task.sleep(nanoseconds: pause) }
            if Task.isCancelled {
                why = "left"
                break
            }
            if let reason = await stop() {
                why = reason
                break
            }
            if await map(for: song.key, file: song.file) != nil { done += 1 }
        }
        if !waiting.isEmpty { Diag.log("mixfacts", ["queued": "\(waiting.count)", "done": "\(done)", "stopped": why]) }
        return (waiting.count, done, why)
    }

    /// Whether the song's saved map is as good as it will get: then asking for it costs nothing.
    func knows(_ key: String) -> Bool {
        guard let map = store.map(for: key) else { return false }
        return map.source == "model" ? Self.complete(map) : models() == false
    }

    private static func complete(_ map: TrackMap) -> Bool {
        map.source == "model" && !map.voiceHead.isEmpty && !map.voiceTail.isEmpty
    }

    /// `key`: the video id, or the path of an imported file. nil: unreadable, cancelled, or the phone is hot.
    /// `urgent`: the song is one of the pair about to play. A map made without the models is returned as it is
    /// and read again behind it, for the next time.
    func map(for key: String, file: URL, urgent: Bool = false) async -> TrackMap? {
        if let known = store.map(for: key) {
            if !Task.isCancelled, !Self.complete(known), models() != false, running[key] == nil, Self.cool(urgent),
               upgraded.insert(key).inserted {
                let task = start(key, file: file, urgent: urgent, requireVoice: known.source == "model")
                running[key] = (task, 1, urgent)
                Task { _ = await self.wait(for: task, key: key, urgent: urgent) }
            }
            return known
        }
        if Task.isCancelled { return nil }
        if let job = running[key] {
            running[key] = (job.task, job.waiters + 1, job.urgent)
            return await wait(for: job.task, key: key, urgent: urgent)
        }
        // Not the `.extras` lane: it stops in the background, and music mostly plays with the screen locked.
        guard Self.cool(urgent) else { return nil }
        let task = start(key, file: file, urgent: urgent)
        running[key] = (task, 1, urgent)
        return await wait(for: task, key: key, urgent: urgent)
    }

    /// The analysis itself, after the one before it.
    private func start(_ key: String, file: URL, urgent: Bool, requireVoice: Bool = false) -> Task<TrackMap?, Never> {
        let previous = last, store = store, read = read
        let task = Task.detached(priority: .utility) { () -> TrackMap? in
            _ = await previous?.value
            // The phone may have warmed up while the song before was being read.
            guard Self.cool(urgent), !Task.isCancelled else { return nil }
            let began = Date()
            await ModelGate.shared.enter()
            let analysed: TrackMap? = !Task.isCancelled && Self.cool(urgent)
                ? await MixMemory.track(.analysis) { await read(file) } : nil
            await ModelGate.shared.leave()
            guard let map = analysed, !Task.isCancelled else { return nil }
            // A failed voice retry must not replace the saved beats with a DSP or another partial map.
            guard !requireVoice || Self.complete(map) else { return nil }
            store.save(map, for: key)
            await MixFacts.shared.forget(key)
            let spent = Int(Date().timeIntervalSince(began) * 1000)
            Diag.log("mixMap", ["tag": Diag.tag(key), "ms": "\(spent)", "src": map.source])
            return map
        }
        last = task
        return task
    }

    /// Past this length the learned beats are not run: the model needs the whole song in memory, and a song of
    /// fifteen minutes took close to 180 MB.
    static let learnedLongest = 600.0

    /// The rough filter by the file's header, which for a YouTube file says twice the real length: the real one is
    /// checked on the sound itself (`LearnedBeats.fits`).
    static func learns(_ header: Double?) -> Bool { header.map { !($0.isFinite && $0 > 2 * learnedLongest) } ?? true }

    /// The model's beats first: where they are found, the system's voice classifier (the dearest part of the old
    /// analysis) does not run, and the splitter measures the voice instead.
    private static func analyse(_ file: URL) async -> TrackMap? {
        // A phone whose models answer wrongly keeps the old analysis.
        // A very long file keeps it too (`learnedLongest`).
        let header = await AudioPCM.headerSeconds(file)
        let learned = MixModels.ready && learns(header) && MixHealth.healthy()
            ? await LearnedBeats.analyse(file) : nil
        guard !Task.isCancelled,
              let features = await AudioFeatures.read(file, listening: learned == nil),
              let map = TrackAnalyzer.map(features, learned: learned) else { return nil }
        guard map.source == "model" else { return map }
        let windows = TrackAnalyzer.voiceWindows(map)
        var parts: [TrackAnalyzer.VoicePart] = []
        for (i, window) in windows.enumerated() {
            guard let part = await voice(file, map, window, head: i == 0, tail: i == windows.count - 1) else { break }
            parts.append(part)
        }
        // A cancelled analysis is not saved half done.
        guard !Task.isCancelled else { return nil }
        guard let head = parts.first, parts.count == windows.count else { return map }
        return TrackAnalyzer.voiced(map, head: head, tail: parts[parts.count - 1])
    }

    /// One window, split piece by piece; each piece's sound is let go before the next is read.
    private static func voice(_ file: URL, _ map: TrackMap, _ window: (from: Double, length: Double),
                              head: Bool, tail: Bool) async -> TrackAnalyzer.VoicePart? {
        var parts: [TrackAnalyzer.VoicePart] = []
        var voiceLevels: [Float] = [], musicLevels: [Float] = []
        for piece in TrackAnalyzer.voicePieces(map, window) {
            let from = max(0, piece.from - TrackAnalyzer.pieceMargin)
            let length = piece.to + TrackAnalyzer.pieceMargin - from
            guard !Task.isCancelled,
                  let stems = await VocalSplitter.split(file, from: from, length: length)?
                    .trimmed(from: piece.from, to: piece.to) else { return nil }
            parts.append(TrackAnalyzer.part(map, stems, head: head, tail: tail))
            if head {
                let levels = StemMeasures.halfLevels(stems)
                voiceLevels += levels.voice
                musicLevels += levels.music
            }
        }
        var result = TrackAnalyzer.merge(parts)
        if head { result.bleed = StemMeasures.bleed(voice: voiceLevels, music: musicLevels) }
        return result
    }

    /// Waits for the analysis; when the last one who wanted it has given up (the song was skipped), it stops. So
    /// does an urgent one on a phone that has become hot.
    private func wait(for task: Task<TrackMap?, Never>, key: String, urgent: Bool) async -> TrackMap? {
        let watch = urgent ? Task.detached {
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                if !Self.cool(urgent) { task.cancel() }
            }
        } : nil
        defer { watch?.cancel() }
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
            running[key] = (job.task, job.waiters - 1, job.urgent)
        } else {
            job.task.cancel()
            running[key] = nil
        }
    }
}
