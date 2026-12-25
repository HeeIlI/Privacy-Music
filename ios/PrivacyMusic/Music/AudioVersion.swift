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

    /// The audio version of this title in a YouTube Music queue (which pairs clips with their audio).
    static func pick(for title: String, in queue: [Song], position: Int? = nil) -> Song? {
        let wanted = key(title)
        let matches = queue.filter { $0.videoType == audioType && key($0.title) == wanted }
        if let position, queue.indices.contains(position), matches.contains(queue[position]) { return queue[position] }
        return matches.first
    }

    /// Album rows that are clips, swapped for their audio; everything else about the row stays.
    static func replace(_ rows: [Song], with queue: [Song]) -> [Song] {
        rows.enumerated().map { index, row in
            guard isClip(row.videoType), let audio = pick(for: row.title, in: queue, position: index) else { return row }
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
        let audio = AudioVersion.pick(for: track.title, in: Array(queue.prefix(1)))?.id ?? videoId
        known[videoId] = audio
        ClipCovers.shared.learn(track, from: Array(queue.prefix(1)))
        return audio
    }
}
