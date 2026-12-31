import Foundation

/// What the mix panel, the queue chip and the player's pill say about the coming pair. Pure: built from the
/// player's published state, so it is tested without a player.
enum MixStatus: Equatable {
    case off
    case album
    case pending                       // the pair is being read right now
    case later                         // nothing is running: the plan is made nearer the end of the song
    case ready(style: String)          // a learned or planned style that will be heard
    case plain(note: Note)             // the mixer runs, but this pair gets the smooth overlap
    case blocked(reason: Reason)

    enum Note: Equatable { case noMashup, modelsOff, modelsWaiting, notSaved }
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
        var arriving = false       // the coming song's file will still be fetched in time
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
        case .modelsWaiting?: return .plain(note: .modelsWaiting)
        // Not `.oldMix`: «Лише плавно» and a pair set by hand in the editor keep the planned style on purpose.
        case .noPlan4?, .mapDSP?, .bridgeFailed?:
            if i.nextStyle != nil, !i.learned { return .plain(note: .noMashup) }
        case .albumNeighbours?: return .album
        // Said only while nothing was planned since and nothing is being read: the file may have arrived.
        case .noFileA?, .noFileB?, .onPrefix?:
            if i.nextStyle == nil, !i.pending { return i.arriving ? .later : .plain(note: .notSaved) }
        case .sameAlbumNotNeighbours?, .noPlan?, .analysisFailed?:
            if i.nextStyle == nil, !i.pending { return .plain(note: .noMashup) }
        // Both are overlapped plainly, whatever was planned.
        case .notEligible?, .noTap?: return .plain(note: .noMashup)
        default: break
        }
        if let style = i.nextStyle { return .ready(style: style) }
        return i.pending ? .pending : .later
    }
}

/// What the «Підготувати мікс» row says on its right.
enum MixPrepState: Equatable {
    case ready
    case preparing(percent: Int, left: Int?)
    case playing, hot, lowPower
    case idle                           // a tap starts the warm-up

    static func of(ready: Bool, warming: Bool, playing: Bool, thermal: ProcessInfo.ThermalState, lowPower: Bool,
                   progress: (percent: Int, left: Int?)) -> MixPrepState {
        if warming { return .preparing(percent: progress.percent, left: progress.left) }
        if ready { return .ready }
        if playing { return .playing }
        if lowPower { return .lowPower }
        return thermal == .nominal || thermal == .fair ? .idle : .hot
    }

    var text: String? {
        switch self {
        case .ready: return T("Готово")
        case .preparing(let percent, let left):
            let time = left.map { " · " + String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? ""
            return T("Готуюсь {0} %", percent) + time
        case .playing: return T("Коли музика стоїть")
        case .hot: return T("Телефон гарячий")
        case .lowPower: return T("Енергозбереження")
        case .idle: return nil
        }
    }
}

extension MixStatus {
    /// The status line under the pair; nil = the panel shows nothing there.
    var line: String? {
        switch self {
        case .off: return nil
        case .album: return T("Склейка — той самий альбом")
        case .pending: return T("Готую перехід…")
        case .later: return T("Підготую перед кінцем пісні")
        case .ready: return T("Готово — спрацює")
        case .plain: return T("Буде плавний перехід")
        case .blocked(let reason): return T("Не спрацює — {0}", reason.text)
        }
    }

    var detail: String? {
        switch self {
        case .plain(.noMashup): return T("Для мешапу ця пара не підійшла")
        case .plain(.modelsOff): return T("Моделі міксу не працюють на цьому iPhone")
        case .plain(.modelsWaiting): return T("Мікс ще не готовий")
        case .plain(.notSaved): return T("Пісні ще немає на телефоні — буде плавний перехід")
        case .blocked(.hot): return T("Мікс повернеться, коли телефон охолоне")
        default: return nil
        }
    }

    var warns: Bool { if case .blocked = self { return true } else { return false } }

    /// The chip between the pair: its text.
    var chip: String {
        switch self {
        case .off: return T("Плавно")
        case .album: return T("Склейка")
        case .pending, .later: return T("Авто")
        case .ready(let style): return style
        case .plain: return T("Плавно")
        case .blocked: return T("Плавно")
        }
    }
}

extension MixStatus.Reason {
    var text: String {
        switch self {
        case .noWifi: return T("немає Wi‑Fi")
        case .hot: return T("телефон гарячий або енергозбереження")
        case .otherDevice: return T("звук іде на інший пристрій")
        case .repeatOne: return T("повтор однієї пісні")
        case .late: return T("не встиг підготуватися")
        }
    }
}
