import Darwin
import Foundation
import UIKit

/// When to give up optional work with the screen off. iOS ends an app that takes 80 % of a core for a minute in the
/// background, and the music ends with it (the closings of 27.12, 29.12 and 1.01).
struct CPUStrain {
    /// A quarter of a minute of a song's start is not strain; half of that minute is left to stop the work in.
    static let window = 20.0, limit = 0.5
    static let calmWindow = 60.0, calmLimit = 0.25
    private var marks: [(wall: Double, cpu: Double)] = []
    private(set) var strained = false
    /// The share that was judged last, of one core.
    private(set) var share = 0.0

    /// Seconds of the clock and of the processor. True when `strained` has changed.
    mutating func note(wall: Double, cpu: Double) -> Bool {
        // The app slept in between: that stretch says nothing.
        if let last = marks.last, wall - last.wall > 30 || wall < last.wall { marks = [] }
        marks.append((wall, cpu))
        marks.removeAll { wall - $0.wall > Self.calmWindow + 15 }
        guard let from = marks.last(where: { wall - $0.wall >= (strained ? Self.calmWindow : Self.window) - 1 }) else { return false }
        share = (cpu - from.cpu) / (wall - from.wall)
        guard strained ? share < Self.calmLimit : share >= Self.limit else { return false }
        strained.toggle()
        // The next judgement starts from here.
        marks = [(wall, cpu)]
        return true
    }
}

/// Watches the processor while the app is in the background, and stops everything the sounding song does not need.
@MainActor
final class CPUGuard {
    static let shared = CPUGuard()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var held = false
    /// Read by `WorkState.now`: nothing optional starts while it is on.
    nonisolated static var strained: Bool { lock.lock(); defer { lock.unlock() }; return held }
    private nonisolated static func hold(_ on: Bool) { lock.lock(); held = on; lock.unlock() }

    private var strain = CPUStrain()
    private var timer: DispatchSourceTimer?
    private var tokens: [NSObjectProtocol] = []

    func start() {
        guard tokens.isEmpty else { return }
        let center = NotificationCenter.default
        tokens = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { CPUGuard.shared.watch() }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { CPUGuard.shared.rest() }
            },
        ]
        if UIApplication.shared.applicationState == .background { watch() }
    }

    private func watch() {
        guard timer == nil else { return }
        strain = CPUStrain()
        sample()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(1))
        timer.setEventHandler { MainActor.assumeIsolated { CPUGuard.shared.sample() } }
        timer.resume()
        self.timer = timer
    }

    /// On screen there is no such limit, and the work may go on.
    private func rest() {
        timer?.cancel()
        timer = nil
        guard Self.strained else { return }
        Self.hold(false)
        PlayerController.shared?.powerChanged()
    }

    private func sample() {
        // Without music the app is asleep, or in a night job, whose processor time iOS does not limit.
        guard PlayerController.shared?.isPlaying == true else {
            strain = CPUStrain()
            if Self.strained { Self.hold(false) }
            return
        }
        guard strain.note(wall: ProcessInfo.processInfo.systemUptime, cpu: Self.cpuSeconds()) else { return }
        Self.hold(strain.strained)
        let percent = "\(Int(strain.share * 100))"
        guard strain.strained else {
            Diag.log("cpuGuard", ["step": "calm", "percent": percent])
            PlayerController.shared?.powerChanged()
            return
        }
        // Before anything is stopped: what was taking it.
        let threads = Self.busiest()
        let warming = MixModels.warming, loads = Downloads.shared.progress.count
        MixModels.stopWarm("cpu")
        PlayerController.shared?.powerChanged()
        Task {
            let maps = await MixAnalysisQueue.shared.jobs
            let words = await WordAlignQueue.shared.jobs
            await MixAnalysisQueue.shared.cancelDisallowed()
            await WordAlignQueue.shared.cancelAll(why: "cpu")
            Diag.log("cpuGuard", ["step": "strain", "percent": percent, "threads": threads, "warm": "\(warming)",
                                  "maps": "\(maps)", "words": "\(words)", "downloads": "\(loads)"])
        }
    }

    /// Processor time of the whole app, all threads, in seconds.
    nonisolated static func cpuSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// The three busiest threads by name, "main:40,com.apple.coremedia…:12"; one without a name is "-".
    nonisolated static func busiest() -> String {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return "?" }
        defer {
            for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[i]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var found: [(name: String, percent: Int)] = []
        for i in 0..<Int(count) {
            var info = thread_basic_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let answer = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(list[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
                }
            }
            guard answer == KERN_SUCCESS, info.cpu_usage > 0 else { continue }
            var name = "-"
            // The first thread of an app is its main one.
            if i == 0 { name = "main" } else if let thread = pthread_from_mach_thread_np(list[i]) {
                var text = [CChar](repeating: 0, count: 64)
                if pthread_getname_np(thread, &text, text.count) == 0, text[0] != 0 { name = String(cString: text) }
            }
            // In thousandths of a core (TH_USAGE_SCALE).
            found.append((name.replacingOccurrences(of: " ", with: "_"), Int(info.cpu_usage) / 10))
        }
        return found.sorted { $0.percent > $1.percent }.prefix(3).map { "\($0.name):\($0.percent)" }.joined(separator: ",")
    }
}
