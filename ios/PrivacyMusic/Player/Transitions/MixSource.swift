import Foundation

/// PLAN-ios-mix2 C: the saved audio a mix needs, and when the phone may fetch it.
enum MixSource {
    /// The songs to fetch so that this pair can be mixed: the coming one first, its entry is needed whatever the
    /// leaving one turns out to be.
    static func wanted(current: Track?, next: Track, have: (String) -> Bool) -> [String] {
        var ids: [String] = []
        for track in [next, current].compactMap({ $0 }) {
            if let id = track.videoId, !have(id), !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    /// `mobile`: the person allowed mobile data for the mix. Low Data Mode, Low Power Mode and a warm phone
    /// stop it either way.
    static func mayFetch(mobile: Bool, state: WorkState, canBuffer: Bool) -> Bool {
        canBuffer && !state.constrained && !state.lowPower && state.thermal == .nominal && (!state.cellular || mobile)
    }
}
