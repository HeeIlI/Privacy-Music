import Foundation

/// Who is asking. A tap is never held back; everything else shares one budget.
enum Lane: Sendable {
    case tap, next, ahead, bulk, extras
    /// Preparing the next address, buffering its audio, a crossfade, a song map, audio for a mix (over Wi‑Fi only,
    /// or over mobile data too), the coming song's file near the end of this one, the map of the pair about to play, and the voice search of a map.
    case resolve, buffer, mix, analysis, mixFetch, mixFetchMobile, mixFetchNext, analysisNext, voice
}

/// The conditions background work depends on.
struct WorkState: Equatable {
    var cellular = false
    var constrained = false
    var lowPower = false
    var thermal = ProcessInfo.ThermalState.nominal
    var background = false
    /// The app's own saving switch.
    var eco = false
    /// «Економити мобільні дані» on a network that costs money.
    var dataSaving = false
    /// Offline, the official player, or preparing ahead switched off.
    var resolveOff = false
    /// Behind a locked screen the app took so much of the processor that iOS would soon end it (`CPUGuard`).
    var strained = false

    static var now: WorkState {
        WorkState(cellular: !PhoneResources.shared.unmetered && !PhoneResources.shared.constrainedNetwork,
                  constrained: PhoneResources.shared.constrainedNetwork,
                  lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                  thermal: PhonePolicy.thermalState,
                  background: PhoneResources.shared.inactive,
                  eco: UserDefaults.standard.bool(forKey: "phone.eco"),
                  dataSaving: StreamQuality.saving,
                  resolveOff: PhonePolicy.offline || UserDefaults.standard.bool(forKey: "phone.official")
                      || UserDefaults.standard.object(forKey: "phone.preheat") as? Bool == false,
                  strained: CPUGuard.strained)
    }
}

/// The clock can already be throttled when a second change rules out analysis.
struct MixPreparationBudget: Equatable {
    let canAnalyse: Bool
    let canBufferAhead: Bool
    let canSplit: Bool

    init(_ state: WorkState) {
        canAnalyse = !state.eco && PhonePolicy.analysisNextAllowed(state)
        canBufferAhead = PhonePolicy.canBufferAhead(state)
        canSplit = !state.eco && PhonePolicy.analysisAllowed(state)
    }
}

enum WorkBudget {
    /// Whether a lane may start work now. `started`: a file already being fetched may be finished in the background.
    static func allowed(_ lane: Lane, _ state: WorkState, started: Bool = false) -> Bool {
        let hot = state.thermal == .serious || state.thermal == .critical
        let saving = state.lowPower || state.thermal != .nominal
        if state.strained {
            switch lane {
            case .tap, .next, .resolve, .buffer, .mix: break
            case .ahead, .bulk, .extras, .analysis, .analysisNext, .voice, .mixFetch, .mixFetchMobile, .mixFetchNext: return false
            }
        }
        switch lane {
        case .tap, .next: return true
        case .ahead: return !state.constrained && !saving && !state.background
        case .bulk:
            return !state.cellular && !state.constrained && !saving && (started || !state.background)
        case .extras: return !hot && !state.background
        case .resolve: return !state.resolveOff && !state.constrained
        case .buffer: return allowed(.resolve, state) && !state.dataSaving && allowed(.mix, state)
        case .mix: return !state.eco && !hot
        case .analysis: return state.thermal == .nominal && !state.lowPower
        case .mixFetch: return !state.cellular && allowed(.mixFetchMobile, state)
        case .mixFetchMobile: return !state.constrained && allowed(.analysis, state)
        // Only a download of what is about to be played anyway: a warm phone may still take it.
        case .mixFetchNext: return !state.constrained && !state.lowPower && !hot
        // Once a song and once for good: a warm phone may still read the pair that plays next.
        case .analysisNext: return !state.lowPower && !hot
        case .voice: return state.thermal == .nominal
        }
    }
}

/// Paces background player requests, so that YouTube is not asked in bursts.
struct Pacer {
    static let gap: TimeInterval = 1.5
    static let window: TimeInterval = 600
    static let perWindow = 20
    static let quietAfterTap: TimeInterval = 3
    private var speculative: [Date] = []
    private var last = Date.distantPast
    private var quietUntil = Date.distantPast
    private var blockedUntil = Date.distantPast
    private var backoff: TimeInterval = 600

    mutating func tapped(_ now: Date) { quietUntil = now.addingTimeInterval(Self.quietAfterTap) }

    /// Seconds to wait before this request may go, or nil when it must not go now.
    mutating func reserve(_ lane: Lane, _ now: Date) -> TimeInterval? {
        if lane == .tap { return 0 }
        var start = max(now, last.addingTimeInterval(Self.gap))
        if lane != .next {
            guard now >= blockedUntil else { return nil }
            start = max(start, quietUntil)
        }
        if lane == .ahead {
            speculative.removeAll { now.timeIntervalSince($0) >= Self.window }
            guard speculative.count < Self.perWindow else { return nil }
            speculative.append(now)
        }
        last = start
        return start.timeIntervalSince(now)
    }

    /// YouTube said "too many requests" or asked to prove we are not a bot.
    mutating func throttled(_ now: Date) {
        blockedUntil = now.addingTimeInterval(backoff)
        backoff = min(3600, backoff * 2)
    }

    mutating func succeeded() { backoff = 600 }
}
