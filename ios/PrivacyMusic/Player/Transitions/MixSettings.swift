import Foundation

/// «Мікс переходів». One switch: off, the player behaves exactly as without the mixer.
enum MixSettings {
    static let onKey = "phone.mix.on"
    /// "auto" = the app picks a style for each pair; "soft" = always the plain overlap.
    static let styleKey = "phone.mix.style"
    static var styles: Bool { UserDefaults.standard.string(forKey: styleKey) != "soft" }
    /// The boundary is planned this long before the overlap: the coming song is rewound and prerolled with its
    /// curve already in place, then started on the host clock.
    static let lead = 2.0
    /// How much of each song's end and beginning is listened to before a style is picked.
    static let tailSeconds = 45.0, headSeconds = 30.0

    /// Off until the mixer is redone (the owner, 24.12): a switch nobody touched stores nothing, so it is off
    /// for a phone that had it on by default too.
    static var on: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? false }
    static let resetKey = "phone.mix.reset073"
    /// Once, on the first start of this build: a mixer switched on in an earlier one goes off with its stored
    /// choice (it heats the phone and is being redone). After that the switch is the person's again.
    static func switchOldOff(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: resetKey) else { return }
        defaults.removeObject(forKey: onKey)
        defaults.set(true, forKey: resetKey)
    }

    /// The length of the overlap is the «Плавний перехід» slider; at zero there is nothing to mix.
    static var seconds: Double { UserDefaults.standard.double(forKey: "phone.transition") }
    static var active: Bool { on && seconds >= 0.5 }

    /// How long two songs overlap; nil = they are joined or changed as without the mixer.
    static func overlap(sameAlbum: Bool, gapless: Bool, seconds: Double, length: Double, position: Double,
                        externalRoute: Bool, repeatOne: Bool, canMix: Bool) -> Double? {
        guard canMix, !externalRoute, !repeatOne, !(sameAlbum && gapless), seconds >= 0.5,
              length.isFinite, length > seconds + 5, position < length - seconds - lead - 0.2 else { return nil }
        return seconds
    }
}
