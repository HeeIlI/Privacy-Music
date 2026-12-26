import Foundation

/// «Мікс переходів». One switch: off, the player behaves exactly as without the mixer.
enum MixSettings {
    static let onKey = "phone.mix.on"
    /// "auto" = the app picks a style for each pair; "soft" = always the plain overlap.
    static let styleKey = "phone.mix.style"
    static var styles: Bool { UserDefaults.standard.string(forKey: styleKey) != "soft" }
    /// What a mix may fetch over mobile data: "next" (the default) only the coming song near the end of this one,
    /// "wifi" nothing, "always" every song of a mix.
    static let preferredKey = "phone.mix.preferred"
    /// The transition the person would rather have wherever a pair can carry it; nothing with «Лише плавно».
    static var preferred: MixOverride {
        styles ? MixOverride.preferred(UserDefaults.standard.string(forKey: preferredKey) ?? "") : MixOverride()
    }
    static let onlineKey = "phone.mix.online"
    static var online: String { UserDefaults.standard.string(forKey: onlineKey) ?? "next" }
    static var mobile: Bool { online == "always" }
    static var nextOnMobile: Bool { online == "next" || online == "always" }
    static let onlineMovedKey = "phone.mix.onlineNext073"
    /// Once: the old default («Лише через Wi‑Fi», stored or never touched) moves to the new default "next". After
    /// that "wifi" is the person's own choice and stays.
    static func moveOnlineDefault(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: onlineMovedKey) else { return }
        if defaults.string(forKey: onlineKey) ?? "wifi" == "wifi" { defaults.set("next", forKey: onlineKey) }
        defaults.set(true, forKey: onlineMovedKey)
    }
    /// The boundary is planned this long before the overlap: the coming song is rewound and prerolled with its
    /// curve already in place, then started on the host clock.
    static let lead = 2.0
    /// The overlap a pair gets when the mixer has nothing better; the hidden slider is not read while the mixer
    /// is on.
    static let fallbackSeconds = 6.0
    /// Off until the mixer is redone (the owner, 24.12): a switch nobody touched stores nothing, so it is off
    /// for a phone that had it on by default too.
    /// `bool(forKey:)`, not a cast: a launch argument ("-phone.mix.on YES", the UI tests) arrives as a string.
    static var on: Bool { UserDefaults.standard.bool(forKey: onKey) }
    static let resetKey = "phone.mix.reset073b"
    /// Once, on the first start of this build: a mixer switched on in an earlier one goes off with its stored
    /// choice (build 1375 hung and fell silent with it on; a new key asks again). After that the switch is the person's again.
    static func switchOldOff(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: resetKey) else { return }
        defaults.removeObject(forKey: onKey)
        defaults.set(true, forKey: resetKey)
    }

    /// PLAN-ios-mix4: the learned mix where the models are in the app. No switch on the screens; the stored key
    /// only turns it off for finding faults.
    static var engine4: Bool {
        MixModels.available && UserDefaults.standard.object(forKey: "phone.mix.engine4") as? Bool ?? true
    }

    /// The length of a mix comes from the songs' bars, not from the «Плавний перехід» slider.
    static var active: Bool { on }
    /// On and affordable: a hot phone or the energy saver gets the player's ordinary transition instead.
    static var working: Bool { active && PhonePolicy.canMix }

    /// Whether this pair may be mixed at all; albums are always joined instead.
    static func eligible(sameAlbum: Bool, externalRoute: Bool, repeatOne: Bool, canMix: Bool, length: Double,
                         position: Double) -> Bool {
        canMix && !externalRoute && !repeatOne && !sameAlbum && length.isFinite
            && length > MixPlanner.safeSeconds + 5 && position < length - MixPlanner.safeSeconds - lead - 0.2
    }
}
