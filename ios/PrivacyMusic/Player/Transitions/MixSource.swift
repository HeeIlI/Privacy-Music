import Foundation

/// PLAN-ios-mix2 C: the saved audio a mix needs, and when the phone may fetch it.
enum MixSource {
    /// The songs to fetch so that this pair can be mixed: the coming one first, its entry is needed whatever the
    /// leaving one turns out to be.
    /// `id`: whose audio plays for a row (a clip row plays its pair).
    static func wanted(current: Track?, next: Track, id audio: (Track) -> String? = { $0.videoId },
                       have: (String) -> Bool) -> [String] {
        var ids: [String] = []
        for track in [next, current].compactMap({ $0 }) {
            if let id = audio(track), !have(id), !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    /// The coming song's whole file, fetched near the end of this one: it is played next anyway, so it costs no
    /// more data than the stream would.
    static func mayFetchNext(allowed: Bool, state: WorkState, canBuffer: Bool, heard: Double, left: Double) -> Bool {
        allowed && canBuffer && heard >= 30 && left <= 150 && WorkBudget.allowed(.mixFetchNext, state)
    }

    /// `mobile`: the person allowed mobile data for the mix. Low Data Mode, Low Power Mode and a warm phone
    /// stop it either way.
    static func mayFetch(mobile: Bool, state: WorkState, canBuffer: Bool) -> Bool {
        canBuffer && PhonePolicy.mixFetchAllowed(state, mobile: mobile)
    }
}
