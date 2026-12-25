import Foundation

/// The release's square cover for a music video. YouTube Music pairs a clip with its album audio (the counterpart in a
/// watch queue, see YTParser.item); the audio's cover is shown instead of a soft frame with text burned in (IMG_1095).
/// Only the picture changes: what plays and every id stay as they were. Asked once per clip, kept on disk; "" = none.
@MainActor
final class ClipCovers {
    static let shared = ClipCovers()
    private let key = "covers.clipAudio.v1"
    private let defaults: UserDefaults
    private let ask: (String) async -> [Song]?
    private var known: [String: String]
    private var asking: [String: Task<[Song]?, Never>] = [:]

    init(defaults: UserDefaults = .standard,
         ask: @escaping (String) async -> [Song]? = { id in
             try? await YTMusic.shared.queue(videoId: id, playlistId: "RDAMVM" + id).songs
         }) {
        self.defaults = defaults
        self.ask = ask
        known = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    /// Already known, without asking: for small covers drawn in the frame that needs them.
    func known(_ track: Track?) -> String? {
        guard let id = track?.videoId, let cover = known[id], !cover.isEmpty else { return nil }
        return cover
    }

    /// The release cover of a clip, asking YouTube Music once if `asks`. Nil for songs that are not clips.
    func cover(for track: Track, asks: Bool = true) async -> String? {
        guard let id = track.videoId, YTParser.isVideoFrame(track.thumbnail) else { return nil }
        if let cover = known[id] { return cover.isEmpty ? nil : cover }
        guard asks, !PhonePolicy.offline else { return nil }
        let task = asking[id] ?? Task { [ask] in await ask(id) }
        asking[id] = task
        let queue = await task.value
        asking[id] = nil
        // A failed request is not remembered: it is asked again next time.
        guard let queue else { return nil }
        learn(track, from: queue)
        return known(track)
    }

    /// Records what a watch queue of this clip says, unless it is known already (AudioVersions asks the same queue).
    func learn(_ track: Track, from queue: [Song]) {
        guard let id = track.videoId, known[id] == nil else { return }
        if known.count >= 3000 { known.removeAll() }
        known[id] = Self.match(track, in: queue) ?? ""
        defaults.set(known, forKey: key)
    }

    /// The first song of the clip's queue is its audio when YouTube Music pairs them. Same artist and the same title
    /// (video brackets, guests and «- Remastered» aside) are required as well, so a wrong cover never shows.
    nonisolated static func match(_ track: Track, in queue: [Song]) -> String? {
        guard let first = queue.first, first.videoType == AudioVersion.audioType, first.id != track.videoId,
              let thumbnail = first.thumbnail, !YTParser.isVideoFrame(thumbnail) else { return nil }
        let sameTitle = AudioVersion.key(first.title) == AudioVersion.key(track.title)
            || LRCLib.clean(first.title).lowercased() == LRCLib.clean(track.title).lowercased()
        let names = Set((track.artists?.map(\.name) ?? [track.artist ?? ""]).map { $0.lowercased() })
        guard sameTitle, first.artists.contains(where: { names.contains($0.name.lowercased()) }) else { return nil }
        return YTParser.resize(thumbnail, 544)
    }
}
