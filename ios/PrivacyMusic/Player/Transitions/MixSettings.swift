import Foundation

/// «Мікс переходів». One switch: off, the player behaves exactly as without the mixer.
enum MixSettings {
    static let onKey = "phone.mix.on"
    /// "auto" = the app picks a style for each pair; "soft" = always the plain overlap.
    static let styleKey = "phone.mix.style"
    static var styles: Bool { UserDefaults.standard.string(forKey: styleKey) != "soft" }
    /// "wifi" (the default) or "always": whether the songs of a mix may be fetched over mobile data.
    static let onlineKey = "phone.mix.online"
    static var mobile: Bool { UserDefaults.standard.string(forKey: onlineKey) == "always" }
    /// The boundary is planned this long before the overlap: the coming song is rewound and prerolled with its
    /// curve already in place, then started on the host clock.
    static let lead = 2.0
    /// The overlap a pair gets when the mixer has nothing better; the hidden slider is not read while the mixer
    /// is on.
    static let fallbackSeconds = 6.0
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
