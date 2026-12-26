import Foundation

/// What the mix panel, the queue chip and the player's pill say about the coming pair. Pure: built from the
/// player's published state, so it is tested without a player.
enum MixStatus: Equatable {
    case off
    case album
    case pending
    case ready(style: String)          // a learned or planned style that will be heard
    case plain(note: Note)             // the mixer runs, but this pair gets the smooth overlap
    case blocked(reason: Reason)

    enum Note: Equatable { case noMashup, modelsOff }
    enum Reason: Equatable { case noWifi, hot, otherDevice, repeatOne, late }

    struct Input: Equatable {
        var on: Bool
        var why: MixWhy?
        var pending: Bool
        var nextStyle: String?     // the style of the planned mix, when there is one
        var learned: Bool          // the planned mix is a learned one
        var repeatOne: Bool
        var canMix: Bool           // PhonePolicy.canMix
        var otherDevice: Bool      // AirPlay / external playback
        var sameAlbum: Bool        // the coming pair is album neighbours and «Без пауз в альбомах» is on
    }

    static func of(_ i: Input) -> MixStatus {
        guard i.on else { return .off }
        if i.sameAlbum { return .album }
        if i.repeatOne { return .blocked(reason: .repeatOne) }
        if i.otherDevice { return .blocked(reason: .otherDevice) }
        if !i.canMix || i.why == .hot { return .blocked(reason: .hot) }
        switch i.why {
        case .mobileBlocked?: return .blocked(reason: .noWifi)
        case .analysisLate?, .tooLate?, .notBuffered?: return .blocked(reason: .late)
        case .modelsUnhealthy?: return .plain(note: .modelsOff)
        // Not `.oldMix`: «Лише плавно» and a pair set by hand in the editor keep the planned style on purpose.
        case .noPlan4?, .mapDSP?, .bridgeFailed?:
            if i.nextStyle != nil, !i.learned { return .plain(note: .noMashup) }
        case .albumNeighbours?: return .album
        default: break
        }
        if let style = i.nextStyle { return .ready(style: style) }
        return .pending
    }
}
