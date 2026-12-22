import Foundation
import Network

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
    private var lastRoute = ""
    var limited: Bool { lock.withLock { constrained || background } }
    var inactive: Bool { lock.withLock { background } }
    /// Low Data Mode or no network. The app being in the background is not a reason to stop preparing music.
    var constrainedNetwork: Bool { lock.withLock { constrained } }
    /// Some interface carries traffic. False only without a network.
    var online: Bool { lock.withLock { !route.isEmpty } }
    /// Wi‑Fi or wired, not Low Data Mode and not a mobile hotspot: whole songs may be saved ahead.
    var unmetered: Bool { lock.withLock { !constrained && !expensive && !route.isEmpty } }

    private init() {
        paths.pathUpdateHandler = { [weak self] path in
            self?.update(constrained: path.isConstrained || path.status == .unsatisfied,
                         expensive: path.isExpensive, route: Self.route(path))
        }
        paths.start(queue: DispatchQueue(label: "music.path", qos: .utility))
    }

    /// Which kinds of interface carry traffic, e.g. "wifi" or "cellular"; empty without a network.
    static func route(_ path: NWPath) -> String {
        guard path.status == .satisfied else { return "" }
        let kinds: [NWInterface.InterfaceType] = [.wifi, .cellular, .wiredEthernet]
        return kinds.filter { path.usesInterfaceType($0) }.map { "\($0)" }.joined(separator: "+")
    }

    func update(constrained: Bool? = nil, background: Bool? = nil, expensive: Bool? = nil, route: String? = nil) {
        let (changed, moved) = lock.withLock { () -> (Bool, Bool) in
            let old = (self.constrained, self.background)
            if let constrained { self.constrained = constrained }
            if let background { self.background = background }
            if let expensive { self.expensive = expensive }
            var moved = false
            if let route {
                self.route = route
                if !route.isEmpty {
                    moved = !self.lastRoute.isEmpty && self.lastRoute != route
                    self.lastRoute = route
                }
            }
            return (old != (self.constrained, self.background), moved)
        }
        if changed {
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
        if moved {
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.networkChanged, object: nil) }
        }
    }
}

enum PhonePolicy {
    static var offline: Bool { UserDefaults.standard.bool(forKey: "phone.offline") }
    static func limited(state: ProcessInfo.ThermalState, forced: Bool, low: Bool) -> Bool {
        forced || low || state != .nominal
    }

    static var energySaving: Bool {
        let process = ProcessInfo.processInfo
        return PhoneResources.shared.limited || limited(state: process.thermalState, forced: UserDefaults.standard.bool(forKey: "phone.eco"),
                       low: process.isLowPowerModeEnabled)
    }
    static var deferExtras: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return PhoneResources.shared.inactive || state == .serious || state == .critical
    }
    /// A few KB (one JSON request and a solved address): removes the wait before the next song.
    /// Allowed with the screen locked and on a warm phone — that is exactly when the next song is needed.
    static var canResolveAhead: Bool {
        !offline && !UserDefaults.standard.bool(forKey: "phone.official")
            && UserDefaults.standard.object(forKey: "phone.preheat") as? Bool != false
            && !PhoneResources.shared.constrainedNetwork
    }

    /// About 10 s of the next song's audio (≈160 KB, fetched seconds earlier rather than extra).
    /// Low Power Mode does not stop it; only the app's own saving switch and serious heat do.
    static var canBufferAhead: Bool {
        bufferAllowed(base: canResolveAhead, eco: UserDefaults.standard.bool(forKey: "phone.eco"),
                      state: ProcessInfo.processInfo.thermalState)
    }

    static func bufferAllowed(base: Bool, eco: Bool, state: ProcessInfo.ThermalState) -> Bool {
        base && !eco && state != .serious && state != .critical
    }

    /// Crossfades and silence trimming of saved files: a little decoding, fine with the screen locked.
    static var canMix: Bool {
        bufferAllowed(base: true, eco: UserDefaults.standard.bool(forKey: "phone.eco"),
                      state: ProcessInfo.processInfo.thermalState)
    }

    /// Old name kept for callers outside the player.
    static var canPrepare: Bool { canBufferAhead }
}

extension Error {
    /// What a person should read: never a raw system code such as -1009.
    var userMessage: String {
        if let url = self as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return T("Немає з'єднання з мережею")
            default: break
            }
        }
        return localizedDescription
    }
}
