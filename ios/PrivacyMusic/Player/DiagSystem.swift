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
    private var lagLogged: Double?

    /// A slow phone is late on every ping: one «lag» line in ten seconds, the rest are only counted.
    func lagDue(at time: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let last = lagLogged, time - last < 10 { return false }
        lagLogged = time
        return true
    }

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
    private var cpuTimer: DispatchSourceTimer?
    /// Where the running minute began: the clock and the processor time the app had used by then.
    private var cpuMark: (wall: Double, cpu: Double)?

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
        // The report's header says whether the phone is charging.
        UIDevice.current.isBatteryMonitoringEnabled = true
        watchCPU()
        foreground()
    }

    /// Once a minute while the app is on screen or plays: how much of a core it took. Without it there is no
    /// telling whether the app or the modem warms the phone.
    private func watchCPU() {
        cpuMark = (ProcessInfo.processInfo.systemUptime, CPUGuard.cpuSeconds())
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.sampleCPU() } }
        timer.resume()
        cpuTimer = timer
    }

    private func sampleCPU() {
        let now = (wall: ProcessInfo.processInfo.systemUptime, cpu: CPUGuard.cpuSeconds())
        defer { cpuMark = now }
        let screen = UIApplication.shared.applicationState == .active
        let playing = PlayerController.shared?.isPlaying == true
        // A much longer minute means the app slept through part of it: the share would say nothing.
        guard let from = cpuMark, now.wall - from.wall > 1, now.wall - from.wall < 90, screen || playing else { return }
        Diag.log("cpu", ["percent": "\(Int((now.cpu - from.cpu) / (now.wall - from.wall) * 100))",
                         "thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)",
                         "playing": "\(playing)", "screen": screen ? "on" : "off"])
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

    nonisolated static func ping(limit: Double = 0.25, lag: Double = 0.1) {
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
            // Shorter waits are felt too, in a scroll or between songs; they are noted apart from a stall.
            guard delay > limit else {
                if delay > lag { noteLag(delay, at: sent) }
                return
            }
            Diag.log("hang", ["ms": "\(Int(delay * 1000))", "after": lastAction()])
            if delay > 3 {
                MainActor.assumeIsolated { DiagOffer.shared.suggest(T("Застосунок зависав. Надіслати звіт?")) }
            }
        }
    }

    nonisolated static func noteLag(_ delay: Double, at time: Double, ping: DiagPing = .shared, log: DiagLog = .shared) {
        log.count("lag")
        if ping.lagDue(at: time) { log.add("lag", ["ms": "\(Int(delay * 1000))", "after": lastAction()]) }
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
            for load in payload.cpuExceptionDiagnostics ?? [] {
                Diag.log("cpuException", ["count": "1",
                                          "cpuS": "\(Int(load.totalCPUTime.converted(to: .seconds).value))",
                                          "overS": "\(Int(load.totalSampledTime.converted(to: .seconds).value))",
                                          "at": Self.heaviest(load.callStackTree.jsonRepresentation())])
            }
        }
    }

    /// The way to where most samples were taken, the last eight steps: library names and offsets, nothing else.
    nonisolated static func heaviest(_ json: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]] else { return "?" }
        func samples(_ frame: [String: Any]) -> Int { frame["sampleCount"] as? Int ?? 0 }
        var next = stacks.flatMap { $0["callStackRootFrames"] as? [[String: Any]] ?? [] }.max { samples($0) < samples($1) }
        var way: [String] = []
        while let frame = next, way.count < 512 {
            way.append("\(frame["binaryName"] as? String ?? "?")+\(frame["offsetIntoBinaryTextSegment"] as? Int ?? 0)")
            next = (frame["subFrames"] as? [[String: Any]])?.max { samples($0) < samples($1) }
        }
        return way.suffix(8).joined(separator: ">").replacingOccurrences(of: " ", with: "_")
    }

    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        for (i, payload) in payloads.suffix(7).enumerated() {
            try? Data(Self.line(payload).utf8).write(to: Self.folder.appendingPathComponent("metrics-\(i).txt"))
        }
    }

    /// One short line of a day's payload. The whole JSON was cut off before the times on screen and behind it.
    private nonisolated static func line(_ payload: MXMetricPayload) -> String {
        func seconds(_ value: Measurement<UnitDuration>?) -> String {
            value.map { "\(Int($0.converted(to: .seconds).value))" } ?? "-"
        }
        func megabytes(_ values: Measurement<UnitInformationStorage>?...) -> String {
            let known = values.compactMap { $0?.converted(to: .megabytes).value }
            return known.isEmpty ? "-" : "\(Int(known.reduce(0, +)))"
        }
        let time = payload.applicationTimeMetrics
        let network = payload.networkTransferMetrics
        var parts = [
            "to=\(ISO8601DateFormatter().string(from: payload.timeStampEnd))",
            "app=\(payload.latestApplicationVersion)",
            "cpu=\(seconds(payload.cpuMetrics?.cumulativeCPUTime))s",
            "gpu=\(seconds(payload.gpuMetrics?.cumulativeGPUTime))s",
            "fgTime=\(seconds(time?.cumulativeForegroundTime))s",
            "bgTime=\(seconds(time?.cumulativeBackgroundTime))s",
            "bgAudio=\(seconds(time?.cumulativeBackgroundAudioTime))s",
            "writes=\(megabytes(payload.diskIOMetrics?.cumulativeLogicalWrites))MB",
            "cell=\(megabytes(network?.cumulativeCellularDownload, network?.cumulativeCellularUpload))MB",
            "wifi=\(megabytes(network?.cumulativeWifiDownload, network?.cumulativeWifiUpload))MB",
            "peakMem=\(megabytes(payload.memoryMetrics?.peakMemoryUsage))MB",
        ]
        if let exits = payload.applicationExitMetrics {
            let front = exits.foregroundExitData, back = exits.backgroundExitData
            parts.append("exits fg normal=\(front.cumulativeNormalAppExitCount) abnormal=\(front.cumulativeAbnormalExitCount) "
                + "watchdog=\(front.cumulativeAppWatchdogExitCount) memory=\(front.cumulativeMemoryResourceLimitExitCount) "
                + "bg normal=\(back.cumulativeNormalAppExitCount) abnormal=\(back.cumulativeAbnormalExitCount) "
                + "watchdog=\(back.cumulativeAppWatchdogExitCount) memory=\(back.cumulativeMemoryResourceLimitExitCount) "
                + "pressure=\(back.cumulativeMemoryPressureExitCount) cpu=\(back.cumulativeCPUResourceLimitExitCount)")
        }
        return parts.joined(separator: " ")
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
        for key in ["phone.lrclib", "phone.transition", "phone.mix.on", "phone.mix.style", "phone.mix.engine4", "phone.eco", "phone.offline", "phone.preheat", "phone.loadAhead", "phone.official", "phone.instant", "phone.wordLyrics", "phone.wordAlign"] {
            lines.append("\(key)=\(defaults.object(forKey: key).map { "\($0)" } ?? "default")")
        }
        // What the price depends on. Switches and counts only: no titles, no ids, no names of the person's own.
        let equalizer = Equalizer.shared
        let preset = Equalizer.presets.first { $0.1 == equalizer.generalGains }?.0 ?? "own"
        lines.append("eq=\(equalizer.generalOn) preset=\(preset) perRoute=\(equalizer.perRoute)")
        for key in [SnowSettings.enabledKey, SnowSettings.levelKey, SnowSettings.placeKey, "phone.glass", "phone.opacity",
                    "phone.classicTabs", Customize.backgroundKey, "phone.themeID"] {
            lines.append("\(key)=\(defaults.object(forKey: key).map { "\($0)" } ?? "default")")
        }
        lines.append("mixMem analysis=+\(MixMemory.saved(.analysis).map { "\($0)" } ?? "-") bridge=+\(MixMemory.saved(.bridge).map { "\($0)" } ?? "-") warm=+\(MixMemory.saved(.warm).map { "\($0)" } ?? "-") editor=+\(MixMemory.saved(.editor).map { "\($0)" } ?? "-")")
        let battery = UIDevice.current.batteryState
        lines.append("charging=\(battery == .charging || battery == .full)")
        let wait = MixModels.lastWait.isEmpty ? "" : "(\(MixModels.lastWait))"
        lines.append("warm=\(MixModels.warming ? "on" : MixModels.available && MixModels.ready ? "done" : "off\(wait)")")
        lines.append("models ready=\(MixModels.available && MixModels.ready ? MixModels.modelsKey : "no")")
        lines.append("plays=\(MusicLibrary.shared.plays.count) liked=\(MusicLibrary.shared.liked.count) downloads=\(Downloads.shared.songs.count)")
        // Counts by reason only: no titles, no names, not even whether an exception exists.
        let counts = RussianFilter.shared.counts
        lines.append("content-filter " + RussianFilter.Reason.allCases.map { "\($0.rawValue)=\(counts[$0] ?? 0)" }.joined(separator: " "))
        for i in 0..<7 {
            if let data = try? Data(contentsOf: folder.appendingPathComponent("metrics-\(i).txt")) {
                lines.append("[metrics \(i)] " + String(decoding: data.prefix(4000), as: UTF8.self))
            }
        }
        return lines
    }
}
#endif
