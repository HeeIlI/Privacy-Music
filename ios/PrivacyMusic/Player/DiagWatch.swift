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
    private var startAt: Double?
    private var stallAt: Double?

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
            startAt = nil
            stallAt = nil
            DiagHitch.shared.watch("song")
        }
        DiagSession.playingChanged(player.isPlaying)
        guard player.isPlaying else {
            startAt = nil
            stallAt = nil
            return
        }
        if !sounded {
            if startAt == nil { startAt = now }
            guard !player.isBuffering, let from = startAt else { return }
            Diag.log("started", ["ms": "\(Int((now - from) * 1000))", "tag": Diag.tag(player.current?.videoId)])
            sounded = true
            startAt = nil
        } else if player.isBuffering {
            if stallAt == nil { stallAt = now }
        } else if let from = stallAt {
            if now - from >= 1 { Diag.log("stall", ["ms": "\(Int((now - from) * 1000))"]) }
            stallAt = nil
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

    func watch(_ place: String, seconds: Double = 1.5) {
        guard UIApplication.shared.applicationState == .active else { return }
        // Each movement is its own record: five openings in a row used to add up to one "late 1755 ms".
        stop()
        label = place
        until = CACurrentMediaTime() + seconds
        slow = 0
        worst = 0
        late = 0
        last = CACurrentMediaTime()
        expected = 1.0 / 60
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let gap = link.timestamp - last
        if gap > expected * 1.5 && gap > 0.025 {
            late += gap - expected
            worst = max(worst, gap)
            if gap > 0.05 { slow += 1 }
        }
        last = link.timestamp
        expected = link.targetTimestamp - link.timestamp
        if link.timestamp >= until { stop() }
    }

    func stop() {
        guard link != nil else { return }
        link?.invalidate()
        link = nil
        if worst > 0.05 {
            Diag.log("hitch", ["where": label, "worst_ms": "\(Int(worst * 1000))", "late_ms": "\(Int(late * 1000))", "over50": "\(slow)"])
        }
    }
}
#endif
