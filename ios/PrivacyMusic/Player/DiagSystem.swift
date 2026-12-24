#if PM_DIAGNOSTICS
import AVFoundation
import MetricKit
import UIKit

/// One ping of the main thread at a time: what is still unanswered, and since when.
final class DiagPing: @unchecked Sendable {
    static let shared = DiagPing()
    private let lock = NSLock()
    private var since: Double?
    private var reported = false
    private var generation = 0

    /// A generation when a new ping should be posted; a duration once, when the pending one is 2 s late.
    func send(at time: Double) -> (Int?, Double?) {
        lock.lock(); defer { lock.unlock() }
        guard let since else {
            self.since = time
            reported = false
            return (generation, nil)
        }
        guard !reported, time - since > 2 else { return (nil, nil) }
        reported = true
        return (nil, time - since)
    }

    /// False for an answer from before the app left the screen: that delay is the system's, not ours.
    func answer(_ posted: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard posted == generation else { return false }
        since = nil
        return true
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        generation += 1
        since = nil
    }
}

/// The parts of the diagnostics that listen to the system: heat, power, memory, main-thread stalls, daily energy.
@MainActor
final class DiagSystem: NSObject, MXMetricManagerSubscriber {
    static let shared = DiagSystem()
    private var observers: [NSObjectProtocol] = []
    private var watchdog: DispatchSourceTimer?

    private nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    func start() {
        guard observers.isEmpty else { return }
        MXMetricManager.shared.add(self)
        let center = NotificationCenter.default
        func watch(_ name: Notification.Name, _ event: @escaping @Sendable () -> [String: String]) {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { _ in
                Diag.log("system", event())
            })
        }
        watch(ProcessInfo.thermalStateDidChangeNotification) { ["thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)"] }
        watch(.NSProcessInfoPowerStateDidChange) { ["lowPower": "\(ProcessInfo.processInfo.isLowPowerModeEnabled)"] }
        watch(UIApplication.didReceiveMemoryWarningNotification) { ["memory": "warning"] }
        watch(PhoneResources.networkChanged) {
            ["network": "moved", "online": "\(PhoneResources.shared.online)",
             "mobile": "\(PhoneResources.shared.expensiveNetwork)", "lowData": "\(PhoneResources.shared.constrainedNetwork)"]
        }
        watch(AVAudioSession.routeChangeNotification) {
            ["route": AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType.rawValue ?? "none"]
        }
        // The report's summary takes the hottest state seen, so note where this launch began.
        Diag.log("system", ["thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)"])
        foreground()
    }

    /// Pings the main thread once a second while the app is on screen; an answer later than 250 ms is a stall.
    func foreground() {
        guard watchdog == nil else { return }
        DiagPing.shared.reset()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        timer.setEventHandler { @Sendable in DiagSystem.ping() }
        timer.resume()
        watchdog = timer
    }

    nonisolated static func ping(limit: Double = 0.25) {
        let sent = ProcessInfo.processInfo.systemUptime
        let (generation, stuck) = DiagPing.shared.send(at: sent)
        if let stuck {
            // Written while the main thread is still busy, in case the app never comes back.
            Diag.log("freeze", ["ms": "\(Int(stuck * 1000))", "after": lastAction()])
        }
        guard let generation else { return }
        DispatchQueue.main.async {
            guard DiagPing.shared.answer(generation) else { return }
            let delay = ProcessInfo.processInfo.systemUptime - sent
            guard delay > limit else { return }
            Diag.log("hang", ["ms": "\(Int(delay * 1000))", "after": lastAction()])
            if delay > 3 {
                MainActor.assumeIsolated { DiagOffer.shared.suggest(T("Застосунок зависав. Надіслати звіт?")) }
            }
        }
    }

    private nonisolated static func lastAction() -> String {
        let actions: Set<String> = ["action", "start", "skip", "pause", "launch"]
        guard let event = DiagLog.shared.events.last(where: { actions.contains($0.kind) }) else { return "none" }
        return ([event.kind] + event.fields.filter { $0.key == "tab" || $0.key == "player" }.map { $0.value })
            .joined(separator: ":")
    }

    func background() {
        watchdog?.cancel()
        watchdog = nil
        DiagPing.shared.reset()
        DiagHitch.shared.stop()
        DiagLog.shared.journal?.flush()
    }

    /// Crashes and hangs as iOS itself measured them, delivered at a later launch. Only codes and durations.
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                Diag.log("crash", ["exception": "\(crash.exceptionType?.intValue ?? -1)",
                                   "signal": "\(crash.signal?.intValue ?? -1)",
                                   "reason": crash.terminationReason ?? "none"])
            }
            for hang in payload.hangDiagnostics ?? [] {
                Diag.log("systemHang", ["ms": "\(Int(hang.hangDuration.converted(to: .seconds).value * 1000))"])
            }
            if let count = payload.cpuExceptionDiagnostics?.count, count > 0 {
                Diag.log("cpuException", ["count": "\(count)"])
            }
        }
    }

    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        for (i, payload) in payloads.suffix(7).enumerated() {
            try? payload.jsonRepresentation().write(to: Self.folder.appendingPathComponent("metrics-\(i).json"))
        }
    }

    /// What the report says about the phone and the app's switches.
    static func header() -> [String] {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let defaults = UserDefaults.standard
        let info = Bundle.main.infoDictionary
        var lines = [
            "Privacy Music diagnostics",
            "version=\(info?["CFBundleShortVersionString"] as? String ?? "?") build=\(info?["CFBundleVersion"] as? String ?? "?")",
            "ios=\(UIDevice.current.systemVersion) model=\(model)",
            "textSize=\(UIApplication.shared.preferredContentSizeCategory.rawValue)",
            "thermal=\(ProcessInfo.processInfo.thermalState.rawValue) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled)",
            "cellularOrUnknown=\(!PhoneResources.shared.unmetered) lowData=\(PhoneResources.shared.constrainedNetwork)",
            "route=\(AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType.rawValue ?? "none")",
            "freeBytes=\(Downloads.freeBytes())",
            "aheadBytes=\(TripCache.bytes(AheadCache.directory)) tripBytes=\(TripCache.bytes(TripCache.directory))",
        ]
        for key in ["phone.lrclib", "phone.transition", "phone.mix.on", "phone.mix.style", "phone.eco", "phone.offline", "phone.preheat", "phone.official"] {
            lines.append("\(key)=\(defaults.object(forKey: key).map { "\($0)" } ?? "default")")
        }
        // Counts by reason only: no titles, no names, not even whether an exception exists.
        let counts = RussianFilter.shared.counts
        lines.append("content-filter " + RussianFilter.Reason.allCases.map { "\($0.rawValue)=\(counts[$0] ?? 0)" }.joined(separator: " "))
        for i in 0..<7 {
            if let data = try? Data(contentsOf: folder.appendingPathComponent("metrics-\(i).json")) {
                lines.append("[metrics \(i)] " + String(decoding: data.prefix(4000), as: UTF8.self))
            }
        }
        return lines
    }
}
#endif
