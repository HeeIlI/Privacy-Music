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

/// Finds which audio id stands for a clip id. Pairs are kept on disk; «no pair» is asked again after half an hour.
@MainActor
final class AudioVersions {
    /// Where a pair may be found. Replaced in tests: nothing there goes to the network.
    struct Sources {
        /// The album's page rows and the same list as YouTube Music plays it.
        var album: @MainActor (_ albumID: String) async throws -> (rows: [Song], audio: [Song])
        var queue: @MainActor (_ videoId: String) async throws -> [Song]
        var search: @MainActor (_ query: String) async throws -> [Song]

        static let live = Sources(album: { albumID in
            let page = try await YTMusic.shared.browse(albumID)
            guard let playlist = page.header?.playlistId else { return ([], []) }
            return (page.songs, try await YTMusic.shared.playlistSongs(playlist))
        }, queue: { videoId in
            try await YTMusic.shared.queue(videoId: videoId, playlistId: "RDAMVM" + videoId).songs
        }, search: { query in
            try await YTMusic.shared.search(query).flatMap(\.items).compactMap(\.song)
        })
    }

    struct Found: Equatable {
        /// The id to play: the pair's, or the song's own when there is none.
        var id: String
        /// saved | album | queue | search | none
        var source: String
        var why: String? = nil
        var seen = 0
        var albumLength: Double? = nil
        /// Every source was asked and answered, or a pair was found.
        var settled = true
        /// «No pair» from memory, not asked now.
        var remembered = false
    }

    private struct Pair: Codable { var clip: String; var audio: String }

    static let shared = AudioVersions(file: Storage.root.appendingPathComponent("audio-pairs.json"))
    static let limit = 3000
    static let forget: TimeInterval = 30 * 60

    private let sources: Sources
    private let file: URL
    private let now: () -> Date
    private var pairs: [String: String] = [:]
    private var order: [String] = []
    private var loaded = false
    private var none: [String: Date] = [:]
    private var albums: [String: (at: Date, rows: [Song], audio: [Song])] = [:]
    private var saving: Task<Void, Never>?

    init(file: URL, sources: Sources = .live, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.sources = sources
        self.now = now
    }

    /// The saved pair of this clip.
    func known(_ videoId: String) -> String? {
        load()
        return pairs[videoId]
    }

    /// Asked lately and there is none.
    func hasNone(_ videoId: String) -> Bool {
        guard let at = none[videoId] else { return false }
        return now().timeIntervalSince(at) < Self.forget
    }

    /// The «no pair» is old enough to be worth asking again on a tap.
    func noneIsOld(_ videoId: String) -> Bool {
        none[videoId].map { now().timeIntervalSince($0) >= 5 * 60 } ?? true
    }

    /// Whether what sounds for this row is the album's own recording: a clip never meets the next song at a joint.
    func playsRecording(_ track: Track) -> Bool {
        guard AudioVersion.isClip(track.videoType) else { return true }
        return track.videoId.flatMap { known($0) } != nil
    }

    /// True while this song is, or may turn out to be, played from another address than its own. A song known to
    /// have no audio pair is prepared ahead like any other.
    func maySwap(_ track: Track) -> Bool {
        guard track.needsAudioVersion, let videoId = track.videoId else { return false }
        return !hasNone(videoId)
    }

    /// The id to get ready ahead of a tap or a transition: the pair, the clip itself when there is none, nil while
    /// nobody has asked.
    func prepared(_ track: Track) -> String? {
        guard let videoId = track.videoId else { return nil }
        return Self.preparedID(track: track, known: known(videoId) ?? (hasNone(videoId) ? videoId : nil))
    }

    nonisolated static func preparedID(track: Track, known: String?) -> String? {
        track.needsAudioVersion ? known : track.videoId
    }

    func remember(clip: String, audio: String) {
        guard clip != audio else { return }
        load()
        none[clip] = nil
        if pairs[clip] == audio { return }
        if pairs[clip] == nil { order.append(clip) }
        pairs[clip] = audio
        while order.count > Self.limit { pairs[order.removeFirst()] = nil }
        scheduleSave()
    }

    /// The id to play this song from; nil when the question could not be answered.
    func id(for track: Track) async -> String? {
        guard let found = await find(for: track), found.settled else { return nil }
        return found.id
    }

    /// The album, then the song's own queue, then a search: the first that has a fitting recording.
    /// `fresh`: a remembered «no pair» is asked again.
    func find(for track: Track, fresh: Bool = false) async -> Found? {
        guard let videoId = track.videoId else { return nil }
        if let audio = known(videoId) { return Found(id: audio, source: "saved") }
        // Read before any request: a queue that is learnt may put the clip's own length under its id.
        let listed = LengthBook.shared.get(videoId)
        var length = listed?.origin == .catalogue ? listed?.seconds : track.duration // length-ok: the listed number
        if !fresh, hasNone(videoId) {
            return Found(id: videoId, source: "none", albumLength: length, remembered: true)
        }
        let artists = track.artistNames
        var seen = 0, why: AudioVersion.Reject?, failed = false
        func take(_ list: [Song], position: Int? = nil) -> Song? {
            let best = AudioVersion.best(title: track.title, artists: artists, albumLength: length,
                                         in: list, position: position)
            seen += best.seen
            why = why ?? best.why
            return best.song
        }
        func found(_ song: Song, _ source: String) -> Found {
            remember(clip: videoId, audio: song.id)
            ClipCovers.shared.learn(track, from: [song])
            return Found(id: song.id, source: source, seen: seen, albumLength: length)
        }
        // The queue is asked together with the album: a clip without a pair must not wait for one after another.
        async let queueAnswer = queueSongs(videoId)
        if let albumID = track.albumID {
            if let album = await album(albumID) {
                let position = album.rows.firstIndex { $0.id == videoId }
                    ?? album.rows.firstIndex { AudioVersion.key($0.title) == AudioVersion.key(track.title) }
                // The album's own row says how long the recording is, whatever list the song was tapped in.
                if let position, let seconds = album.rows[position].duration { length = Double(seconds) }
                for row in album.rows where row.id != videoId && AudioVersion.isClip(row.videoType) {
                    let index = album.rows.firstIndex { $0.id == row.id }
                    if let audio = AudioVersion.pick(for: row, in: album.audio, position: index) {
                        remember(clip: row.id, audio: audio.id)
                    }
                }
                if let song = take(album.audio, position: position) { return found(song, "album") }
            } else {
                failed = true
            }
        }
        if let queue = await queueAnswer {
            ClipCovers.shared.learn(track, from: Array(queue.prefix(1)))
            if let song = take(queue) { return found(song, "queue") }
        } else {
            failed = true
        }
        if Task.isCancelled { return Found(id: videoId, source: "none", settled: false) }
        let query = ([track.title] + artists.prefix(1)).joined(separator: " ")
        if let results = try? await sources.search(query) {
            if let song = take(results) { return found(song, "search") }
        } else {
            failed = true
        }
        let settled = !failed && !Task.isCancelled
        if settled { none[videoId] = now() }
        return Found(id: videoId, source: "none", why: why?.rawValue, seen: seen, albumLength: length, settled: settled)
    }

    private func queueSongs(_ videoId: String) async -> [Song]? { try? await sources.queue(videoId) }

    /// One request for a whole album.
    private func album(_ albumID: String) async -> (rows: [Song], audio: [Song])? {
        if let kept = albums[albumID], now().timeIntervalSince(kept.at) < Self.forget { return (kept.rows, kept.audio) }
        guard let answer = try? await sources.album(albumID) else { return nil }
        if albums.count >= 20 { albums.removeAll() }
        albums[albumID] = (now(), answer.rows, answer.audio)
        return answer
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let saved = ((try? Storage.read([Pair].self, from: file)) ?? nil) ?? []
        for pair in saved where pairs[pair.clip] == nil {
            pairs[pair.clip] = pair.audio
            order.append(pair.clip)
        }
    }

    private func scheduleSave() {
        saving?.cancel()
        saving = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            self?.flush()
        }
    }

    /// Writes now.
    func flush() {
        let list = order.compactMap { clip in pairs[clip].map { Pair(clip: clip, audio: $0) } }
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Storage.write(data, to: file)
    }
}
