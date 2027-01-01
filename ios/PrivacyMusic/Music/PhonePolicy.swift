import Foundation
import Network

/// Decides when the phone has really moved to another network. Interfaces come and go beside the main one
/// (Wi‑Fi Assist, a Bluetooth headset), and each of those used to throw away every prepared song (F3).
struct NetworkMove {
    static let settle: TimeInterval = 5
    static let gap: TimeInterval = 60
    private(set) var current = ""
    private var pending: (route: String, since: Date)?
    private var lastMove = Date.distantPast

    /// True when the main interface differs from the settled one: look again after `settle`.
    mutating func seen(_ route: String, now: Date) -> Bool {
        guard !route.isEmpty else { return false }
        if current.isEmpty { current = route }
        guard route != current else { pending = nil; return false }
        if pending?.route != route { pending = (route, now) }
        return true
    }

    /// nil: nothing to report. 0: report the move now. More: ask again after that many seconds.
    mutating func due(now: Date) -> TimeInterval? {
        guard let pending else { return nil }
        let early = Self.settle - now.timeIntervalSince(pending.since)
        if early > 0.01 { return early }
        let wait = Self.gap - now.timeIntervalSince(lastMove)
        if wait > 0.01 { return wait }
        current = pending.route
        lastMove = now
        self.pending = nil
        return 0
    }
}

/// A single monitor for the process. The playback actor and the image cache
/// only read a small locked snapshot. No network identifiers are collected.
final class PhoneResources: @unchecked Sendable {
    static let shared = PhoneResources()
    static let changed = Notification.Name("PhoneResourcesChanged")
    /// Wi‑Fi ↔ mobile (or wired): song addresses issued on the old network may be refused.
    static let networkChanged = Notification.Name("PhoneNetworkChanged")
    private let paths = NWPathMonitor()
    private let lock = NSLock()
    private var constrained = false
    private var background = false
    private var expensive = false
    private var route = ""
    private var move = NetworkMove()
    private var checking = false
    private let queue = DispatchQueue(label: "music.path", qos: .utility)
    var limited: Bool { lock.withLock { constrained || background } }
    var inactive: Bool { lock.withLock { background } }
    /// Low Data Mode or no network. The app being in the background is not a reason to stop preparing music.
    var constrainedNetwork: Bool { lock.withLock { constrained } }
    /// Mobile data or a hotspot.
    var expensiveNetwork: Bool { lock.withLock { expensive } }
    /// "wifi", "cellular", "wiredEthernet" or "other"; empty without a network.
    var routeName: String { lock.withLock { route } }
    /// Some interface carries traffic. False only without a network.
    var online: Bool { lock.withLock { !route.isEmpty } }
    /// Wi‑Fi or wired, not Low Data Mode and not a mobile hotspot: whole songs may be saved ahead.
    var unmetered: Bool { lock.withLock { !constrained && !expensive && !route.isEmpty } }

    private init() {
        paths.pathUpdateHandler = { [weak self] path in
            self?.update(constrained: path.isConstrained || path.status == .unsatisfied,
                         expensive: path.isExpensive, route: Self.route(path))
        }
        paths.start(queue: queue)
    }

    /// The interface that carries the traffic, e.g. "wifi" or "cellular"; empty without a network.
    static func route(_ path: NWPath) -> String {
        guard path.status == .satisfied else { return "" }
        let kinds: [NWInterface.InterfaceType] = [.wifi, .cellular, .wiredEthernet]
        let main = path.availableInterfaces.first { kinds.contains($0.type) && path.usesInterfaceType($0.type) }
        return main.map { "\($0.type)" } ?? "other"
    }

    func update(constrained: Bool? = nil, background: Bool? = nil, expensive: Bool? = nil, route: String? = nil) {
        let (changed, check) = lock.withLock { () -> (Bool, Bool) in
            // The network coming or going counts too: under Low Data Mode nothing else changes then.
            let old = (self.constrained, self.background, self.route.isEmpty)
            if let constrained { self.constrained = constrained }
            if let background { self.background = background }
            if let expensive { self.expensive = expensive }
            var check = false
            if let route {
                self.route = route
                if move.seen(route, now: Date()), !checking { checking = true; check = true }
            }
            return (old != (self.constrained, self.background, self.route.isEmpty), check)
        }
        if changed {
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
        if check { checkMove(after: NetworkMove.settle) }
    }

    private func checkMove(after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let due = self.lock.withLock { () -> TimeInterval? in
                let due = self.move.due(now: Date())
                if (due ?? 0) == 0 { self.checking = false }
                return due
            }
            guard let due else { return }
            if due > 0 { self.checkMove(after: due); return }
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.networkChanged, object: nil) }
        }
    }
}

enum PhonePolicy {
    static var offline: Bool { UserDefaults.standard.bool(forKey: "phone.offline") }
    static func limited(state: ProcessInfo.ThermalState, forced: Bool, low: Bool) -> Bool {
        forced || low || state != .nominal
    }

    /// Read at the moment of an action. Not in the environment: a change there rebuilt every screen's glass just
    /// when the phone was already warm.
    static var hot: Bool { thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue }

    /// `-PMThermal fair|serious` pretends the phone is warm, for tests (debug builds only).
    static var thermalState: ProcessInfo.ThermalState {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "PMThermal") {
        case "fair": return .fair
        case "serious": return .serious
        default: break
        }
        #endif
        return ProcessInfo.processInfo.thermalState
    }

    // Each rule is a pure function of the work state; the property asks it about this moment.
    static func energySaving(_ s: WorkState) -> Bool {
        s.eco || !WorkBudget.allowed(.ahead, s)
    }
    static var energySaving: Bool { energySaving(.now) }

    static func deferExtras(_ s: WorkState) -> Bool {
        !WorkBudget.allowed(.extras, s)
    }
    static var deferExtras: Bool { deferExtras(.now) }

    /// A few KB (one JSON request and a solved address): removes the wait before the next song.
    /// Allowed with the screen locked and on a warm phone — that is exactly when the next song is needed.
    static func canResolveAhead(_ s: WorkState) -> Bool { WorkBudget.allowed(.resolve, s) }
    static var canResolveAhead: Bool { canResolveAhead(.now) }

    /// About 10 s of the next song's audio (≈160 KB, fetched seconds earlier rather than extra).
    /// Low Power Mode does not stop it; only the app's own saving switch and serious heat do.
    // Data saving stops the audio fetched ahead; the next address (a few KB) is still prepared.
    static func canBufferAhead(_ s: WorkState) -> Bool { WorkBudget.allowed(.buffer, s) }
    static var canBufferAhead: Bool { canBufferAhead(.now) }

    /// The queue's next song: its first seconds are fetched a little earlier, not extra, so serious heat does not stop
    /// it. Without them every song on a hot phone began with a second or two of silence (diagnostics 1418).
    static func canHoldNext(_ s: WorkState) -> Bool {
        WorkBudget.allowed(.resolve, s) && !s.dataSaving && !s.eco && s.thermal != .critical
    }
    static var canHoldNext: Bool { canHoldNext(.now) }

    /// Whether the next song stays held. What is already fetched stays also when its fetching would no longer be
    /// allowed (a network that turned limited); only the person's own switches and critical heat drop it.
    static func keepsNext(_ s: WorkState, fetched: Bool) -> Bool {
        canHoldNext(s) || fetched && !s.eco && !s.resolveOff && s.thermal != .critical
    }

    static func bufferAllowed(base: Bool, eco: Bool, state: ProcessInfo.ThermalState) -> Bool {
        base && !eco && state != .serious && state != .critical
    }

    /// Crossfades and silence trimming of saved files: a little decoding, fine with the screen locked.
    static func canMix(_ s: WorkState) -> Bool { WorkBudget.allowed(.mix, s) }
    static var canMix: Bool { canMix(.now) }

    /// Song maps for the mix are computed only on a cool phone.
    static func analysisAllowed(_ s: WorkState) -> Bool { WorkBudget.allowed(.analysis, s) }

    /// The maps of the pair about to play: also on a warm phone. `phone.mix.fairAnalysis` = false turns that off,
    /// should the diagnostics show the analysis heats it.
    static func analysisNextAllowed(_ s: WorkState, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: "phone.mix.fairAnalysis") as? Bool == false
            ? analysisAllowed(s) : WorkBudget.allowed(.analysisNext, s)
    }

    /// Saved audio for a mix: Low Data Mode, Low Power Mode and a warm phone stop it either way.
    static func mixFetchAllowed(_ s: WorkState, mobile: Bool) -> Bool {
        WorkBudget.allowed(mobile ? .mixFetchMobile : .mixFetch, s)
    }

    /// The voice search of a song map.
    static func voiceAllowed(_ s: WorkState) -> Bool { WorkBudget.allowed(.voice, s) }

    /// Old name kept for callers outside the player.
    static var canPrepare: Bool { canBufferAhead }
}

extension Error {
    /// What a person should read: never a raw system code such as -1009.
    var userMessage: String {
        if let url = self as? URLError {
            switch url.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return T("Немає з'єднання з мережею")
            case .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                 .secureConnectionFailed:
                return T("Зв'язок із YouTube перервався.")
            default: break
            }
        }
        return localizedDescription
    }
}
