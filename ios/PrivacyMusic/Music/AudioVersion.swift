import Foundation

/// An album lists a music video where the album's own audio exists: find the audio and play that instead.
/// Only the address changes: likes, playlists and history keep the id they had.
enum AudioVersion {
    static let audioType = "MUSIC_VIDEO_TYPE_ATV"

    static func isClip(_ type: String?) -> Bool { type != nil && type != audioType }

    /// The audio version of this title in a YouTube Music queue (which pairs clips with their audio).
    static func pick(for title: String, in queue: [Song], position: Int? = nil) -> Song? {
        let wanted = LRCLib.clean(title).lowercased()
        let matches = queue.filter { $0.videoType == audioType && LRCLib.clean($0.title).lowercased() == wanted }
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
            swapped.duration = audio.duration ?? row.duration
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

    func id(for track: Track) async -> String? {
        guard let videoId = track.videoId else { return nil }
        if let found = known[videoId] { return found }
        guard let queue = try? await YTMusic.shared.queue(videoId: videoId, playlistId: "RDAMVM" + videoId).songs,
              let audio = AudioVersion.pick(for: track.title, in: Array(queue.prefix(1))) else { return nil }
        known[videoId] = audio.id
        return audio.id
    }
}
