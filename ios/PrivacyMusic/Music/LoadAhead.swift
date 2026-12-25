import Foundation

/// «Завантажувати наперед»: how much of the queue is fetched while a song plays. «Нічого» is the former
/// «Швидкий старт» switched off, and keeps its stored key.
enum LoadAhead: String {
    case off, economy, normal, reserve

    static let key = "phone.loadAhead"
    static let preheatKey = "phone.preheat"

    static func chosen(_ defaults: UserDefaults = .standard) -> LoadAhead {
        if defaults.object(forKey: preheatKey) as? Bool == false { return .off }
        guard let stored = defaults.string(forKey: key).flatMap(LoadAhead.init(rawValue:)), stored != .off else {
            return .normal
        }
        return stored
    }

    static func choose(_ value: LoadAhead, _ defaults: UserDefaults = .standard) {
        defaults.set(value != .off, forKey: preheatKey)
        if value != .off { defaults.set(value.rawValue, forKey: key) }
    }

    /// Energy saving, a warm phone and data saving bring every choice down to «Економно».
    static func effective(_ chosen: LoadAhead, saving: Bool) -> LoadAhead {
        chosen == .off ? .off : saving ? .economy : chosen
    }

    /// The choice in force now. A locked screen is not saving: that is when the reserve is needed.
    static var now: LoadAhead {
        let saving = UserDefaults.standard.bool(forKey: "phone.eco") || ProcessInfo.processInfo.isLowPowerModeEnabled
            || PhonePolicy.thermalState != .nominal || StreamQuality.saving || PhoneResources.shared.constrainedNetwork
        return effective(chosen(), saving: saving)
    }

    /// Whole songs saved ahead of the current one.
    var songsAhead: Int {
        switch self {
        case .off, .economy: return 0
        case .normal: return 1
        case .reserve: return 3
        }
    }

    /// How long the place in the queue has to stand still before songs are saved: skipped ones are never fetched.
    var settleSeconds: Double { self == .normal ? 30 : 5 }

    /// The next song is read whole now; until then only its head. «Економно»: in the last two minutes of the current
    /// one (a mix: before its analysis, which wants the last 150 s). «Звичайно»: also after 30 s of it.
    /// An unknown length is never waited for.
    func nextIsDue(position: Double, length: Double, mix: Bool) -> Bool {
        let nearEnd = length <= 0 || length - position <= (mix ? 160 : 120)
        switch self {
        case .off, .reserve: return true
        case .economy: return nearEnd
        case .normal: return nearEnd || position >= 30
        }
    }
}
