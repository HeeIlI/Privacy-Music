import Foundation

/// FIX-lengths: the one source of truth for how long a song is. The player, lock screen, Live Activity, lists,
/// statistics and taste all ask here. AVFoundation's number is never stored: for YouTube audio it is twice the song
/// (CI run 51176132998: itag 139 file 426.2 s, itag 140 stream 426.1 s, song 213.1 s).
struct SongLength: Codable, Equatable {
    enum Origin: Int, Codable, Comparable {
        /// lengths.json v1, writer unknown: shown only when nothing else is known.
        case legacy = 0
        /// YouTube's own text in a list, album, search, queue or get_queue ("3:45").
        case catalogue = 1
        /// Counted audio frames of a saved file. Used only when `LengthBook.decodedTrusted` is on (FIX step 0).
        case decoded = 2
        /// approxDurationMs of the very format that plays, or videoDetails.lengthSeconds.
        case stated = 3
        static func < (a: Origin, b: Origin) -> Bool { a.rawValue < b.rawValue }
    }
    var seconds: Double
    var origin: Origin
    /// Where the sound stops when the file goes on in silence to its end. Only ever shorter than `seconds`.
    var audibleEnd: Double? = nil
    var shown: Double { min(seconds, audibleEnd ?? seconds) }
}

final class LengthBook: @unchecked Sendable {
    static let shared = LengthBook(file: Storage.root.appendingPathComponent("lengths-v2.json"))
    /// FIX step 0: true only after the live probe shows decoded == stated for itag 139 and 140.
    static let decodedTrusted = false

    private let file: URL
    private let limit: Int
    private let lock = NSLock()
    private var entries: [String: SongLength]
    private var order: [String]
    private var saving: DispatchWorkItem?

    init(file: URL, limit: Int = 50_000) {
        self.file = file
        self.limit = limit
        let loaded = ((try? Storage.read([String: SongLength].self, from: file)) ?? nil) ?? [:]
        entries = loaded.filter { _, value in
            (1..<(6.0 * 3600)).contains(value.seconds) && value.shown >= 1
        }
        order = Array(entries.keys)
    }

    func get(_ id: String) -> SongLength? {
        lock.lock(); defer { lock.unlock() }
        return entries[id]
    }

    /// A number YouTube gave for this id. A weaker origin never replaces a stronger one; nonsense is ignored.
    @discardableResult
    func note(_ id: String, _ seconds: Double?, _ origin: SongLength.Origin) -> SongLength? {
        guard !id.isEmpty, let seconds, seconds.isFinite, seconds >= 1, seconds < 6 * 3600 else { return get(id) }
        if origin == .decoded && !Self.decodedTrusted { return get(id) }
        lock.lock(); defer { lock.unlock() }
        let old = entries[id]
        if let old, origin < old.origin || (origin == old.origin && abs(old.seconds - seconds) < 0.5) { return old }
        var new = SongLength(seconds: seconds, origin: origin)
        if let end = old?.audibleEnd, end < seconds - 1 { new.audibleEnd = end }
        if old == nil { order.append(id) }
        entries[id] = new
        while order.count > limit { entries[order.removeFirst()] = nil }
        scheduleSave()
        return new
    }

    /// Digital silence from `end` to the end of the saved file: the song ends there. Never lengthens.
    @discardableResult
    func noteSilence(_ id: String, from end: Double) -> SongLength? {
        lock.lock(); defer { lock.unlock() }
        guard var entry = entries[id], end >= 2, end < entry.seconds - 1 else { return entries[id] }
        entry.audibleEnd = end
        entries[id] = entry
        scheduleSave()
        return entry
    }

    /// Every song a YouTube page listed: its text length becomes the catalogue length of that id.
    func learn(_ songs: [Song]) {
        AlbumBook.shared.learn(songs)
        for song in songs { note(song.id, song.duration.map(Double.init), .catalogue) } // length-ok: the catalogue source
    }

    /// The one number every screen shows for a song. A listed number is used only when the book knows nothing
    /// better, and never when it is half again as long as an old measured one (the doubled containers).
    func seconds(id: String, listed: Double?) -> Double? {
        let known = get(id)
        if let known, known.origin >= .catalogue { return known.shown }
        if let listed, (1..<(6.0 * 3600)).contains(listed) {
            if let legacy = known?.shown, listed >= legacy * 1.5 { return legacy }
            return listed
        }
        return known?.shown
    }

    func seconds(for song: Song) -> Double? {
        seconds(id: song.id, listed: song.duration.map(Double.init)) // length-ok: listed hint
    }

    func seconds(for track: Track) -> Double? {
        guard let id = track.videoId else { return track.duration } // length-ok: a file on the device has no YouTube number
        return seconds(id: id, listed: track.duration) // length-ok: listed hint
    }

    /// Diagnostics only: rows of one list that will show another number than they carry, and why: a number the
    /// player stated, a silent end, or one id listed with two numbers.
    func mismatches(_ songs: [Song]) -> [(Song, Double, String)] {
        var first: [String: Int] = [:]
        var twice = Set<String>()
        for song in songs {
            guard let own = song.duration, (1..<(6 * 3600)).contains(own) else { continue } // length-ok: the row's own number is what is compared
            if let earlier = first[song.id] { if abs(earlier - own) > 2 { twice.insert(song.id) } } else { first[song.id] = own }
        }
        return songs.compactMap { song in
            guard let own = song.duration, (1..<(6 * 3600)).contains(own) else { return nil } // length-ok: the row's own number is what is compared
            let shown = seconds(for: song) ?? Double(own)
            let differs = abs(shown - Double(own)) > 2
            let known = get(song.id)
            if differs, known?.audibleEnd != nil { return (song, shown, "silence") }
            if differs, known?.origin == .stated { return (song, shown, "stated") }
            if twice.contains(song.id), differs || first[song.id] != own { return (song, shown, "dupId") }
            return nil
        }
    }

    /// Known from YouTube itself (not a hint, not a legacy guess).
    func trusted(_ id: String) -> SongLength? { get(id).flatMap { $0.origin >= .catalogue ? $0 : nil } }

    /// Called under the lock. The snapshot is taken when the write runs, so a burst of notes copies nothing.
    private func scheduleSave() {
        saving?.cancel()
        let work = DispatchWorkItem { [self] in
            lock.lock(); let snapshot = entries; lock.unlock()
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Storage.write(data, to: file)
        }
        saving = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: work)
    }

    /// Tests only: write now.
    func flush() { lock.lock(); let work = saving; lock.unlock(); work?.perform() }
}
