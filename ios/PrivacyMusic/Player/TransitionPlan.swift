import CoreMedia
import Foundation

/// How one song hands over to the next.
enum TransitionKind: Equatable {
    case crossfade(Double)
    /// The next song starts exactly where this one ends, with no overlap: albums and fades that don't fit.
    case stitch
    /// The ordinary change: the next song is not ready, or overlapping is impossible.
    case plain
}

enum TransitionPlan {
    /// The boundary is planned this long before the end, so the next player can be scheduled ahead of time. It runs
    /// on the main thread: with 0.3 s a stall there let the song end first, and the join fell to an ordinary load.
    /// The start itself is set on the host clock from the position, so an early call moves nothing.
    static let lead = 1.0

    /// «Без пауз в альбомах»: songs of one album join without a fade. Off, they fade like any others.
    static var gapless: Bool { UserDefaults.standard.object(forKey: "phone.gapless") as? Bool ?? true }

    /// The switch that turns the album-join work off, on unless said otherwise. Launch arguments arrive as strings,
    /// so it is read with `bool(forKey:)`.
    static func albumQueue(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: "phone.albumQueue") == nil || defaults.bool(forKey: "phone.albumQueue")
    }

    static func kind(sameAlbum: Bool, fadeSeconds: Double, length: Double, nextReady: Bool, externalRoute: Bool,
                     repeatOne: Bool, gapless: Bool = true) -> TransitionKind {
        guard nextReady, !externalRoute, !repeatOne, length.isFinite, length > 1 else { return .plain }
        if !(sameAlbum && gapless) && fadeSeconds >= 0.5 && length > fadeSeconds + 5 { return .crossfade(fadeSeconds) }
        return .stitch
    }

    /// Where a song's sound really ends, for a transition. YouTube's audio files say twice their length, and the
    /// stated length is whole seconds: joined at the stated one, up to a second of silence goes in between.
    static func soundEnd(container: Double?, shown: Double) -> Double {
        guard let container, container > 0, shown > 0 else { return shown }
        let real = (1.98...2.02).contains(container / shown) ? container / 2 : container
        return min(shown, real)
    }

    /// The host-clock time at which the current song ends.
    static func stitchHostTime(nowHost: CMTime, position: Double, length: Double) -> CMTime {
        CMTimeAdd(nowHost, CMTime(seconds: max(0, length - position), preferredTimescale: 1_000_000_000))
    }
}
