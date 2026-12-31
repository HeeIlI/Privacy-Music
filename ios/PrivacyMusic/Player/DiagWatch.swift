#if PM_DIAGNOSTICS
import Combine
import QuartzCore
import UIKit

/// Listens to the player from outside: how long a song takes to start, pauses for buffering, songs that fail.
@MainActor
final class DiagWatch {
    static let shared = DiagWatch()
    private weak var player: PlayerController?
    private var observers: Set<AnyCancellable> = []
    private var songID: String?
    private var sounded = false
    private var stallAt: Double?
    /// Another app holds the sound (a call, a video): this wait is not a stall of ours.
    private var heldWait = false

    func held() { heldWait = true }

    func attach(_ player: PlayerController) {
        self.player = player
        observers = []
        // Published values arrive before they are stored: read them on the next turn of the main queue.
        Publishers.MergeMany(player.$queue.map { _ in () }.eraseToAnyPublisher(),
                             player.$index.map { _ in () }.eraseToAnyPublisher(),
                             player.$isPlaying.map { _ in () }.eraseToAnyPublisher(),
                             player.$isBuffering.map { _ in () }.eraseToAnyPublisher())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
            .store(in: &observers)
        player.$failure
            .receive(on: DispatchQueue.main)
            .sink { [weak self] failure in MainActor.assumeIsolated { self?.failed(failure) } }
            .store(in: &observers)
    }

    private func update() {
        guard let player else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if player.current?.id != songID {
            songID = player.current?.id
            sounded = false
            stallAt = nil
            heldWait = false
            DiagHitch.shared.watch("song")
        }
        DiagSession.playingChanged(player.isPlaying)
        guard player.isPlaying else {
            stallAt = nil
            heldWait = false
            return
        }
        // The starts themselves are timed by the player (StartTrace); here only the stops in the middle of a song.
        if !sounded || player.trace != nil {
            sounded = !player.isBuffering
            stallAt = nil
        } else if player.isBuffering {
            if stallAt == nil { stallAt = now }
        } else if let from = stallAt {
            if now - from >= 1 { Diag.log(heldWait ? "sessionWait" : "stall", ["ms": "\(Int((now - from) * 1000))"]) }
            stallAt = nil
            heldWait = false
        }
    }

    private func failed(_ failure: PlayerController.Failure?) {
        guard let failure else { return }
        Diag.log("fail", ["tag": Diag.tag(failure.track.videoId), "login": "\(failure.needsLogin)",
                          "reason": failure.message])
        // Without a network there is nothing to report.
        if failure.message != T("Немає інтернету.") {
            DiagOffer.shared.suggest(T("Пісня не запустилася. Надіслати звіт?"))
        }
    }
}

/// A mark that the app is on screen or playing. If it is still there at launch, the last run ended without warning.
@MainActor
enum DiagSession {
    static let key = "phone.diagOpen"
    private static var terminationObserver: NSObjectProtocol?

    static func checkLastRun(_ defaults: UserDefaults = .standard) {
        if let was = defaults.string(forKey: key) {
            defaults.removeObject(forKey: key)
            Diag.log("exit", ["was": was])
            DiagOffer.shared.suggest(T("Минулого разу застосунок закрився несподівано. Надіслати звіт?"))
        }
        // Closing the app from the switcher while it plays is not a failure.
        terminationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            UserDefaults.standard.removeObject(forKey: "phone.diagOpen")
        }
    }

    static func phaseChanged(active: Bool, background: Bool, playing: Bool) {
        if active {
            UserDefaults.standard.set("active", forKey: key)
        } else if background && playing {
            UserDefaults.standard.set("playing", forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func playingChanged(_ playing: Bool) {
        guard UIApplication.shared.applicationState == .background else { return }
        phaseChanged(active: false, background: true, playing: playing)
    }
}

/// Counts late frames for a moment after a transition starts. No display link runs the rest of the time.
@MainActor
final class DiagHitch: NSObject {
    static let shared = DiagHitch()
    private var link: CADisplayLink?
    private var last = 0.0
    private var expected = 1.0 / 60
    private var until = 0.0
    private var worst = 0.0
    private var late = 0.0
    private var label = ""
    private var slow = 0
    private var began = 0.0
    private var worstAt = 0
    /// What ran on the main thread since the last frame: how often, and for how long where it was timed.
    private var frame: [String: (times: Int, ms: Double)] = [:]
    private var worstFrame = ""
    /// The main thread between two frames: how long it did not rest, and how much of that it computed. A late frame
    /// with neither is late in drawing, and one busy without computing waits for something.
    private var observer: CFRunLoopObserver?
    private var woke = 0.0
    private var busy = 0.0
    private var cpu = 0.0
    private var worstBusy = 0
    private var worstCPU = 0

    private static func cpuNow() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    private func startBusy() {
        woke = CACurrentMediaTime()
        busy = 0
        cpu = Self.cpuNow()
        worstBusy = 0
        worstCPU = 0
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        // Last in the turn: the drawing of the frame is committed by an observer of its own before it.
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                if activity == .afterWaiting { self.woke = CACurrentMediaTime() }
                else if self.woke > 0 { self.busy += CACurrentMediaTime() - self.woke; self.woke = 0 }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    func note(_ name: String, since: Double) {
        guard link != nil else { return }
        var entry = frame[name] ?? (0, 0)
        entry.times += 1
        if since > 0 { entry.ms += (Diag.now() - since) * 1000 }
        frame[name] = entry
    }

    func watch(_ place: String, seconds: Double = 1.5) {
        guard UIApplication.shared.applicationState == .active else { return }
        // Each movement is its own record: five openings in a row used to add up to one "late 1755 ms".
        stop()
        label = place
        until = CACurrentMediaTime() + seconds
        slow = 0
        worst = 0
        late = 0
        frame = [:]
        worstFrame = ""
        worstAt = 0
        last = CACurrentMediaTime()
        began = last
        expected = 1.0 / 60
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        startBusy()
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), used = Self.cpuNow()
        let gap = link.timestamp - last
        if gap > expected * 1.5 && gap > 0.025 {
            late += gap - expected
            if gap > worst {
                worst = gap
                worstAt = Int((last - began) * 1000)
                worstBusy = Int((busy + (woke > 0 ? now - woke : 0)) * 1000)
                worstCPU = Int((used - cpu) * 1000)
                worstFrame = frame.sorted { $0.key < $1.key }
                    .map { "\($0.key):\($0.value.times)x\(Int($0.value.ms))" }.joined(separator: ",")
            }
            if gap > 0.05 { slow += 1 }
        }
        frame = [:]
        busy = 0
        if woke > 0 { woke = now }
        cpu = used
        last = link.timestamp
        expected = link.targetTimestamp - link.timestamp
        if link.timestamp >= until { stop() }
    }

    func stop() {
        guard link != nil else { return }
        link?.invalidate()
        link = nil
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        if worst > 0.05 {
            Diag.log("hitch", ["where": label, "worst_ms": "\(Int(worst * 1000))", "late_ms": "\(Int(late * 1000))", "over50": "\(slow)",
                               "at_ms": "\(worstAt)", "main": "\(worstBusy)", "cpu": "\(worstCPU)",
                               // The line is written when the next window opens: this says which moment it is about.
                               "began": "+\(DiagLog.shared.offset(ago: CACurrentMediaTime() - began))", "in": worstFrame.isEmpty ? "-" : worstFrame])
        }
    }
}
#endif
