import Darwin
import Foundation

/// Finds the words of one song at a time, off the main thread, and keeps them.
actor WordAlignQueue {
    static let shared = WordAlignQueue()
    private let store: WordTimeStore
    private var running: [String: (task: Task<WordTimes?, Never>, waiters: Int)] = [:]
    private var last: Task<WordTimes?, Never>?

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

    private static var cool: Bool {
        let thermal = ProcessInfo.processInfo.thermalState
        return thermal == .nominal && !ProcessInfo.processInfo.isLowPowerModeEnabled && !PhoneResources.shared.inactive
    }

    /// nil: unreadable, cancelled, or the phone is warm.
    func times(for key: String, lines: [PhoneLyrics.Line], file: URL, expectedLength: Double?) async -> WordTimes? {
        if let known = store.times(for: key) { return known }
        if Task.isCancelled { return nil }
        if let job = running[key] {
            running[key] = (job.task, job.waiters + 1)
            return await wait(for: job.task, key: key)
        }
        guard Self.cool else { return nil }
        let previous = last, store = store
        let task = Task.detached(priority: .utility) { () -> WordTimes? in
            _ = await previous?.value
            guard Self.cool, !Task.isCancelled, Self.mayRun() else { return nil }
            let defaults = UserDefaults.standard
            defaults.set(defaults.integer(forKey: Self.unfinishedKey) + 1, forKey: Self.unfinishedKey)
            let began = Date()
            let words = await WordAligner.shared.align(lines: lines, file: file, expectedLength: expectedLength)
            defaults.set(0, forKey: Self.unfinishedKey)
            let nan = await WordAligner.shared.stepsWithNaN
            let tried = await WordAligner.shared.triedLines
            let load = await WordAligner.shared.loadMilliseconds
            let accepted = words?.filter { $0 != nil }.count ?? 0
            var report: [String: String] = [:]
            report["tag"] = Diag.tag(key)
            report["ms"] = "\(Int(Date().timeIntervalSince(began) * 1000))"
            report["done"] = words == nil ? "no" : "yes"
            report["lines"] = "\(lines.count)"
            report["tried"] = "\(tried)"
            report["accepted"] = "\(accepted)"
            report["share"] = "\(tried > 0 ? accepted * 100 / tried : 0)"
            report["nan"] = "\(nan)"
            report["lang"] = WordAlignMath.whisperLanguage(lines.map(\.text)) ?? "?"
            report["load"] = "\(load)"
            report["mem"] = "\(Self.footprintMB())"
            Diag.model(since: began)
            Diag.log("wordAlign", report)
            guard let words else { return nil }
            let times = WordTimes(lines: words.map { $0?.map(\.start) })
            // Kept even when no line was accepted, so the song is not worked through again; not when the model
            // gave NaN, which says nothing about the song.
            if nan == 0 { store.save(times, for: key) }
            return times
        }
        running[key] = (task, 1)
        last = task
        return await wait(for: task, key: key)
    }

    private static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    /// Waits for the work; when the last one who wanted it has given up (the panel closed), it stops.
    private func wait(for task: Task<WordTimes?, Never>, key: String) async -> WordTimes? {
        let times = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.leave(key, task) }
        }
        if running[key]?.task == task { running[key] = nil }
        return times
    }

    private func leave(_ key: String, _ task: Task<WordTimes?, Never>) {
        guard let job = running[key], job.task == task else { return }
        if job.waiters > 1 {
            running[key] = (job.task, job.waiters - 1)
        } else {
            job.task.cancel()
            running[key] = nil
        }
    }
}
