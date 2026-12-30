import Foundation

/// An album lists a music video where the album's own audio exists: find the audio and play that instead.
/// Only the address changes: likes, playlists and history keep the id they had.
enum AudioVersion {
    static let audioType = "MUSIC_VIDEO_TYPE_ATV"

    static func isClip(_ type: String?) -> Bool { type != nil && type != audioType }

    /// The title as a clip and its audio share it: only the brackets that speak of the video go. «Edit»,
    /// «Commentary», «Live» or «Remix» name another recording and stay. Guests («feat.», «with») go too: often only
    /// one of the two titles names them.
    static func key(_ title: String) -> String {
        let clip = #"[\(\[][^\)\]]*\b(official|video|lyrics?|visuali[sz]er|audio|hd|4k|mv|clip|videoclip)\b[^\)\]]*[\)\]]"#
        let guests = #"[\(\[]\s*(feat\.|feat |ft\.|featuring |with )[^\)\]]*[\)\]]"#
        return title.lowercased()
            .replacingOccurrences(of: clip, with: " ", options: .regularExpression)
            .replacingOccurrences(of: guests, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// A wider key for comparing with other sources: no «Artist - » in front, no punctuation or diacritics.
    static func looseKey(_ title: String, artists: [String]) -> String {
        var t = key(title)
        for a in artists.map({ $0.lowercased() }) where !a.isEmpty {
            for sep in [" - ", " – ", " — "] where t.hasPrefix(a + sep) { t = String(t.dropFirst(a.count + sep.count)) }
        }
        t = t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        t = t.replacingOccurrences(of: #"[^\p{L}\p{N} ]"#, with: " ", options: .regularExpression)
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Two lengths of one recording: within 3 s or 1.5 %. nil: one of them is not known.
    static func lengthMatches(_ a: Double?, _ b: Double?) -> Bool? {
        guard let a, let b, a > 0, b > 0 else { return nil }
        return abs(a - b) <= max(3, 0.015 * max(a, b))
    }

    enum Reject: String { case notAudio, title, artist, length }

    /// nil: fits. `albumLength` is the length the album lists, not the clip's.
    static func reject(_ c: Song, title: String, artists: [String], albumLength: Double?) -> Reject? {
        guard c.videoType == audioType else { return .notAudio }
        let names = artists + c.artists.map(\.name)
        guard key(c.title) == key(title) || looseKey(c.title, artists: names) == looseKey(title, artists: names)
        else { return .title }
        let mine = Set(artists.map { $0.lowercased() }), theirs = Set(c.artists.map { $0.name.lowercased() })
        if !mine.isEmpty, !theirs.isEmpty, mine.isDisjoint(with: theirs) { return .artist }
        if lengthMatches(c.duration.map(Double.init), albumLength) == false { return .length } // length-ok: two listed texts
        return nil
    }

    /// The candidate at `position` if it fits, else the first that does. `why` is what turned down the first one
    /// that did not fit, `seen` how many audio versions were in the list (both for diagnostics).
    static func best(title: String, artists: [String], albumLength: Double?, in list: [Song], position: Int? = nil)
        -> (song: Song?, why: Reject?, seen: Int) {
        let seen = list.filter { $0.videoType == audioType }.count
        func fits(_ c: Song) -> Bool { reject(c, title: title, artists: artists, albumLength: albumLength) == nil }
        if let position, list.indices.contains(position), fits(list[position]) { return (list[position], nil, seen) }
        if let song = list.first(where: fits) { return (song, nil, seen) }
        let audio = list.filter { $0.videoType == audioType }
        let why = (audio.isEmpty ? list : audio).lazy
            .compactMap { reject($0, title: title, artists: artists, albumLength: albumLength) }
            // A wrong title says least: of the others, the one that was nearly right is worth reporting.
            .first { $0 != .title }
        return (nil, why ?? (list.isEmpty ? nil : .title), seen)
    }

    /// The audio version of this row in a YouTube Music list (which pairs clips with their audio). `checkLength`:
    /// the row's length is the album's own (a playlist row lists the clip's).
    static func pick(for row: Song, in list: [Song], position: Int? = nil, checkLength: Bool = true) -> Song? {
        best(title: row.title, artists: row.artists.map(\.name),
             albumLength: checkLength ? row.duration.map(Double.init) : nil, // length-ok: the album's listed text
             in: list, position: position).song
    }

    /// Album rows that are clips, swapped for their audio; everything else about the row stays.
    static func replace(_ rows: [Song], with queue: [Song], checkLength: Bool = true) -> [Song] {
        rows.enumerated().map { index, row in
            guard isClip(row.videoType),
                  let audio = pick(for: row, in: queue, position: index, checkLength: checkLength) else { return row }
            var swapped = row
            swapped.id = audio.id
            swapped.videoType = audio.videoType
            swapped.isVideo = false
            swapped.thumbnail = audio.thumbnail ?? row.thumbnail
            swapped.duration = audio.duration ?? row.duration // length-ok: the paired audio's own listed text
            return swapped
        }
    }
}

extension Track {
    /// Songs picked as videos by the listener have no album; an album row that is a clip does.
    var needsAudioVersion: Bool { album != nil && AudioVersion.isClip(videoType) }
    var artistNames: [String] { artists?.map(\.name) ?? artist.map { [$0] } ?? [] }
}

/// Remembers which audio id stands for a clip id, so the question is asked once.
@MainActor
final class AudioVersions {
    static let shared = AudioVersions()
    private var known: [String: String] = [:]

    func known(_ videoId: String) -> String? { known[videoId] }

    /// True while this song is, or may turn out to be, played from another address than its own. A song known to
    /// have no audio pair is prepared ahead like any other.
    func maySwap(_ track: Track) -> Bool {
        guard track.needsAudioVersion, let videoId = track.videoId else { return false }
        return known[videoId] != videoId
    }

    func id(for track: Track) async -> String? {
        guard let videoId = track.videoId else { return nil }
        if let found = known[videoId] { return found }
        guard let queue = try? await YTMusic.shared.queue(videoId: videoId, playlistId: "RDAMVM" + videoId).songs
        else { return nil }
        // "No pair" is remembered too (guests often get none), so it is asked once, not before every play.
        let audio = AudioVersion.best(title: track.title, artists: track.artistNames, albumLength: nil,
                                      in: Array(queue.prefix(1))).song?.id ?? videoId
        known[videoId] = audio
        ClipCovers.shared.learn(track, from: Array(queue.prefix(1)))
        return audio
    }
}
