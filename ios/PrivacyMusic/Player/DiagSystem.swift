#if PM_DIAGNOSTICS
import AVFoundation
import MetricKit
import UIKit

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
        watch(PhoneResources.networkChanged) { ["network": "moved"] }
        watch(AVAudioSession.routeChangeNotification) {
            ["route": AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType.rawValue ?? "none"]
        }
        foreground()
    }

    /// Pings the main thread once a second while the app is on screen; an answer later than 250 ms is a stall.
    func foreground() {
        guard watchdog == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        timer.setEventHandler { @Sendable in DiagSystem.ping() }
        timer.resume()
        watchdog = timer
    }

    nonisolated static func ping(limit: Double = 0.25) {
        let sent = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
            let delay = ProcessInfo.processInfo.systemUptime - sent
            if delay > limit { Diag.log("hang", ["ms": "\(Int(delay * 1000))"]) }
        }
    }

    func background() {
        watchdog?.cancel()
        watchdog = nil
        let lines = DiagLog.shared.events.suffix(500).map(DiagLog.shared.line).joined(separator: "\n")
        try? Data(lines.utf8).write(to: Self.folder.appendingPathComponent("diag.log"),
                                    options: [.atomic, .completeFileProtection])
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
