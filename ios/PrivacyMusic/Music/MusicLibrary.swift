import Foundation
import UIKit

/// A playlist made on this iPhone (or synced from the phone / computer: same uid and change time as there).
struct UserPlaylist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var description: String = ""
    var songs: [Song] = []
    var created: Int64
    var modified: Int64
    /// Initial songs inherit created. Older synced lists may have no per-song dates.
    var addedAt: [String: Int64]? = nil

    mutating func updateDates(previous: Set<String>, now: Int64) {
        let current = Set(songs.map(\.id))
        var dates = (addedAt ?? [:]).filter { current.contains($0.key) }
        for id in current.subtracting(previous) { dates[id] = now }
        addedAt = dates.isEmpty ? nil : dates
    }
}

/// One listening session of a song: when it started and how long it was actually heard.
struct PlayRecord: Codable, Hashable {
    var song: String
    var at: Int64
    var ms: Int64
}

/// Asks iOS for the time to finish a write when the app leaves the screen meanwhile.
@MainActor final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { MainActor.assumeIsolated { self.end() } }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Says that the play log grew or shrank, to the few screens that show it (Home, statistics, history).
@MainActor final class PlayLog: ObservableObject {
    static let shared = PlayLog()
    @Published var version = 0
    /// The song being listened to now: the history screens show it at once. Only in memory, the log gets it when
    /// the listen ends, and no totals are worked out from it.
    @Published var current: Song?
}

/// The YouTube Music side of the library: likes, own playlists, listening history and statistics, recent searches.
/// Everything is kept only on this device (Application Support), never uploaded (sync with the user's own phone or
/// computer goes over the local network, end-to-end encrypted, see Link.swift).
@MainActor
final class MusicLibrary: ObservableObject {
    static var shared = MusicLibrary(directory: PhoneProfile.currentDirectory)

    private struct Stored: Codable {
        var liked: [Song] = []
        var likedAt: [String: Int64] = [:]
        var playlists: [UserPlaylist] = []
        // Decoded only for the 0.4 migration. Nil values are omitted from all subsequent writes.
        var plays: [PlayRecord]?
        var songs: [String: Song]?
        /// Removals remembered for sync ("like:<id>", "playlist:<uid>" → time), so they spread instead of coming back.
        var tombs: [String: Int64] = [:]
        var statsOn = true
    }

    private(set) var playlistGeneration: UInt64 = 0
    @Published private(set) var liked: [Song] = [] {
        didSet { playlistGeneration &+= 1; likedIDs = Set(liked.map(\.id)) }
    }
    private var likedIDs = Set<String>()
    @Published private(set) var playlists: [UserPlaylist] = [] {
        didSet { playlistGeneration &+= 1 }
    }
    /// Not published: every song start appends here, and all three tabs were evaluated again for it. The screens
    /// that show the log watch `PlayLog`.
    private(set) var plays: [PlayRecord] = [] {
        didSet {
            playsVersion &+= 1
            // Only a longer or shorter log is news: the running song's time changes all along.
            if plays.count != logged { logged = plays.count; PlayLog.shared.version &+= 1 }
        }
    }
    private var logged = 0
    /// Changes whenever the play log changes. Cheap to compare, unlike the log itself (up to 20 000 records).
    private(set) var playsVersion = 0
    @Published private(set) var searches: [String] = []
    @Published private(set) var statsUnavailable = false
    /// Where reading the statistics failed, for Diagnostics (nil = it did not fail).
    private(set) var statsFailure: String?
    /// Tidying old archives failed. It does not close the statistics and is tried again at the next launch.
    private(set) var statsSideFailure: String?
    private var privateStep = "load"
    @Published var storageError: String?
    @Published var statsOn = true {
        didSet {
            if !statsOn { activePlay = nil }
            if initialized { persistLibrary() }
        }
    }
    private(set) var likedAt: [String: Int64] = [:]
    private(set) var songs: [String: Song] = [:]
    private(set) var tombs: [String: Int64] = [:]
    /// Songs waiting for "Add to playlist" (the sheet is shown by RootView).
    struct Pick: Identifiable { let id = UUID(); let songs: [Song] }
    @Published var addToPlaylist: Pick?
    /// Bumped on every change (the link sends the library again when it changes).
    @Published private(set) var version = 0
    private let musicFile: URL
    private static let writes = DispatchQueue(label: "music.library.writes", qos: .utility)
    private var pendingSave: Task<Void, Never>?
    /// The vault is touched only here: the play log is encoded and sealed off the main thread, and every read
    /// or direct write waits behind a write that is still on its way. Its own queue, so a like does not wait.
    private static let statsWrites = DispatchQueue(label: "music.library.stats", qos: .utility)
    private let vault: StatsVault
    private(set) var activePlay: Int?
    private var statsFlush: Task<Void, Never>?
    private var initialized = false
    private var canSaveLibrary = true

    nonisolated static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    let tasteLog: TasteLog

    init(directory: URL = Storage.root, vault: StatsVault? = nil) {
        tasteLog = TasteLog.local(to: directory)
        musicFile = directory.appendingPathComponent(Storage.musicFile.lastPathComponent)
        self.vault = vault ?? StatsVault(directory: directory)
        let legacyLikesFile = directory.appendingPathComponent(Storage.likesFile.lastPathComponent)
        let stored = loadLibrary()
        if let s = stored {
            liked = s.liked; likedAt = s.likedAt; playlists = s.playlists; tombs = s.tombs; statsOn = s.statsOn
        } else if canSaveLibrary, let data = try? Data(contentsOf: legacyLikesFile),
                  let list = try? JSONDecoder().decode([Song].self, from: data) {
            liked = list // likes from 0.3.0
        }
        do {
            guard canSaveLibrary else { throw StatsVault.Failure.unavailable }
            try loadPrivateData(in: directory, legacy: stored)
        } catch {
            // If private data is still in music.json, even a like must not overwrite it.
            if stored?.plays != nil || stored?.songs != nil { canSaveLibrary = false }
            statsUnavailable = true
            statsFailure = "\(privateStep) · Keychain \(StatsVault.lastKeyStatus)"
        }
        likedIDs = Set(liked.map(\.id))
        if LengthMigration.runOnce(downloads: Downloads.shared.songs) { tasteLog.cleanLengths() }
        initialized = true
        cleanStatsLengths()
        applyLengths()
        // Only the app's own library asks YouTube; a peer profile or a test directory does not.
        if directory == PhoneProfile.currentDirectory {
            LengthHealer.shared.heal(Array(songs.keys) + liked.map(\.id) + playlists.flatMap(\.songs).map(\.id)
                                     + Downloads.shared.songs.map(\.id))
            NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                                   object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.retryStats() }
            }
        }
    }

    /// FIX-lengths: statistics kept the player's number of the moment. Cleaned once per library, when they can be read.
    private func cleanStatsLengths(_ defaults: UserDefaults = .standard) {
        let key = "lengths.migration.stats." + musicFile.deletingLastPathComponent().lastPathComponent
        guard !statsUnavailable, defaults.integer(forKey: key) < LengthMigration.version else { return }
        let cleaned = LengthMigration.cleaned(songs)
        if cleaned != songs {
            songs = cleaned
            guard persistPrivateData() else { return }
        }
        defaults.set(LengthMigration.version, forKey: key)
    }

    /// FIX-lengths: every copy of a song's length follows the book. Cheap; saves only when something changed.
    func applyLengths() {
        let newLiked = LengthMigration.healed(liked)
        let newLists = playlists.map { list -> UserPlaylist in
            var list = list
            list.songs = LengthMigration.healed(list.songs)
            return list
        }
        if newLiked != liked || newLists != playlists {
            liked = newLiked
            playlists = newLists
            save()
        }
        guard !statsUnavailable else { return }
        let newSongs = songs.mapValues { song -> Song in
            guard let known = LengthBook.shared.trusted(song.id) else { return song }
            var song = song
            song.duration = Int(known.shown.rounded()) // length-ok: the book's number
            return song
        }
        if newSongs != songs {
            songs = newSongs
            version += 1
            scheduleStatsSave()
        }
    }

    private func loadPrivateData(in directory: URL, legacy: Stored?) throws {
        let searchesFile = directory.appendingPathComponent(Storage.searchesFile.lastPathComponent)
        let oldSearches = try StatsVault.readIfPresent(searchesFile)
        // Another instance of this profile may still be writing.
        Self.statsWrites.sync {}
        let hasLegacy = legacy?.plays != nil || legacy?.songs != nil
        let previous = try vault.load()
        var state = previous ?? StatsVault.Contents()
        if hasLegacy || oldSearches != nil {
            privateStep = "migration"
            if let plays = legacy?.plays { state.plays = plays }
            if let songs = legacy?.songs { state.songs = songs }
            if let data = oldSearches { state.searches = try JSONDecoder().decode([String].self, from: data) }
            // After an interrupted migration the verified vault and any remaining old files must agree.
            if let previous {
                guard previous == state else { throw StatsVault.Failure.unavailable }
            } else {
                try vault.save(state)
                guard try vault.load() == state else { throw StatsVault.Failure.unavailable }
            }
            if hasLegacy { try writeLibrary() }
            if oldSearches != nil { try FileManager.default.removeItem(at: searchesFile) }
        }
        // Tidying old plaintext archives must not close the statistics.
        do {
            let restored = directory.appendingPathComponent("Restored/backup.json")
            try vault.protectArchive(restored)
            if FileManager.default.fileExists(atPath: directory.path) {
                for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    where url.lastPathComponent.hasPrefix("music.broken-") && url.pathExtension == "json" {
                    try vault.protectArchive(url)
                }
            }
        } catch {
            statsSideFailure = "\(error)"
        }
        plays = state.plays; songs = state.songs; searches = state.searches
    }

    private func loadLibrary() -> Stored? {
        let data: Data
        do {
            data = try Data(contentsOf: musicFile)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            canSaveLibrary = false
            return nil
        }

        do {
            return try JSONDecoder().decode(Stored.self, from: data)
        } catch {
            do {
                try vault.protectArchive(musicFile, as: "music.broken-\(UUID().uuidString).json")
            } catch {
                canSaveLibrary = false
            }
            return nil
        }
    }

    /// Something that syncs changed outside this store (equalizer presets).
    func touch() { version += 1 }

    /// Completes saved songs that lack a performer. Not an edit by the person: dates and removals stay as they are.
    func fillArtist(id: String, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var changed = false
        func fill(_ song: inout Song) {
            guard song.id == id, song.artists.isEmpty else { return }
            song.artists = [NameRef(name: name, id: nil)]
            changed = true
        }
        var newLiked = liked
        for i in newLiked.indices { fill(&newLiked[i]) }
        var newPlaylists = playlists
        for p in newPlaylists.indices {
            for i in newPlaylists[p].songs.indices { fill(&newPlaylists[p].songs[i]) }
        }
        if var song = songs[id] {
            fill(&song)
            songs[id] = song
        }
        guard changed else { return }
        liked = newLiked
        playlists = newPlaylists
        save()
    }

    func save() {
        version += 1
        persistLibrary()
    }

    /// For removals in a list: the screen changes at once, the file is encoded and written off the main thread,
    /// and a run of swipes makes one write (F27).
    func saveSoon() {
        version += 1
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            self.pendingSave = nil
            self.writeInBackground()
        }
    }

    /// Before the app leaves the screen: a waiting write happens now.
    func flushPendingSave() {
        guard pendingSave != nil else { return }
        persistLibrary()
    }

    private func writeInBackground() {
        guard canSaveLibrary else { return }
        let state = Stored(liked: liked, likedAt: likedAt, playlists: playlists, tombs: tombs, statsOn: statsOn)
        let file = musicFile
        Self.writes.async {
            do { try Storage.write(JSONEncoder().encode(state), to: file) }
            catch {
                let text = error.localizedDescription
                Task { @MainActor [weak self] in self?.storageError = T("Не вдалося зберегти медіатеку: {0}", text) }
            }
        }
    }

    /// Takes a liked song out, to be saved soon; returns what undoing it needs.
    func unlike(_ id: String) -> (song: Song, index: Int, likedAt: Int64?)? {
        guard let index = liked.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = (song: liked[index], index: index, likedAt: likedAt[id])
        liked.remove(at: index)
        likedAt[id] = nil
        tombs["like:" + id] = Self.now()
        saveSoon()
        return removed
    }

    func relike(_ song: Song, at index: Int, likedAt date: Int64?) {
        guard !liked.contains(where: { $0.id == song.id }) else { return }
        liked.insert(song, at: min(index, liked.count))
        likedAt[song.id] = date ?? Self.now()
        tombs["like:" + song.id] = nil
        saveSoon()
    }

    private func persistLibrary() {
        pendingSave?.cancel(); pendingSave = nil
        do { try writeLibrary() }
        catch { storageError = T("Не вдалося зберегти медіатеку: {0}", error.localizedDescription) }
    }

    private func writeLibrary() throws {
        guard canSaveLibrary else { throw CocoaError(.fileWriteNoPermission) }
        let state = Stored(liked: liked, likedAt: likedAt, playlists: playlists, tombs: tombs, statsOn: statsOn)
        let data = try JSONEncoder().encode(state)
        try Self.writes.sync { try Storage.write(data, to: musicFile) }
    }

    // MARK: likes

    func isLiked(_ id: String?) -> Bool { id.map { likedIDs.contains($0) } ?? false }

    func toggleLike(_ song: Song) { setLiked(song, !isLiked(song.id)) }

    func setLiked(_ song: Song, _ on: Bool, at: Int64 = MusicLibrary.now()) {
        liked.removeAll { $0.id == song.id }
        if on { liked.insert(song, at: 0); likedAt[song.id] = at; tombs["like:" + song.id] = nil }
        else { likedAt[song.id] = nil; tombs["like:" + song.id] = at }
        save()
    }

    /// The song behind a player track (for the like button in the player).
    static func song(from track: Track) -> Song? {
        guard let id = track.videoId else { return nil }
        return Song(id: id, title: track.title, artists: track.artist.map { [NameRef(name: $0, id: track.artistID)] } ?? [],
                    album: track.album.map { NameRef(name: $0, id: track.albumID) }, duration: LengthBook.shared.seconds(for: track).map { Int($0.rounded()) }, thumbnail: track.thumbnail, year: track.year)
    }

    // MARK: playlists

    @discardableResult
    func createPlaylist(_ name: String, songs: [Song] = [], description: String = "") -> UserPlaylist {
        let now = Self.now()
        let p = UserPlaylist(id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(), name: name.trimmingCharacters(in: .whitespaces),
                             description: description, songs: songs, created: now, modified: now)
        playlists.insert(p, at: 0)
        save()
        return p
    }

    func playlist(_ id: String) -> UserPlaylist? { playlists.first { $0.id == id } }

    func edit(_ id: String, soon: Bool = false, _ change: (inout UserPlaylist) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        var list = playlists[i]
        let previous = Set(list.songs.map(\.id))
        change(&list)
        list.modified = Self.now()
        list.updateDates(previous: previous, now: list.modified)
        playlists[i] = list
        if soon { saveSoon() } else { save() }
    }

    func add(_ new: [Song], to id: String) {
        edit(id) { p in
            var ids = Set(p.songs.map(\.id))
            p.songs += new.filter { ids.insert($0.id).inserted }
        }
    }

    func deletePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        tombs["playlist:" + id] = Self.now()
        save()
    }

    /// Where the player's heart saves songs: nil = Liked songs (also when the chosen playlist is gone).
    func heartPlaylist(_ id: String) -> UserPlaylist? { id.isEmpty ? nil : playlist(id) }
    func inPlaylist(_ songID: String, _ id: String) -> Bool { playlist(id)?.songs.contains { $0.id == songID } ?? false }
    func toggle(_ song: Song, in id: String) {
        if inPlaylist(song.id, id) { edit(id) { $0.songs.removeAll { $0.id == song.id } } }
        else { add([song], to: id) }
    }

    // MARK: history and statistics (Spotify's rules: a play counts after 30 s)

    /// The token is valid only for this play. A late player callback cannot revive cleared history.
    func startPlay(_ song: Song, at: Int64 = MusicLibrary.now()) -> Int? {
        guard !PhonePolicy.offline, statsOn, !statsUnavailable else { return nil }
        let token = Int.random(in: 0..<Int.max)
        activePlay = token
        songs[song.id] = song
        plays.append(PlayRecord(song: song.id, at: at, ms: 0))
        if plays.count > 20_000 {
            plays.removeFirst(plays.count - 20_000)
            let used = Set(plays.map(\.song))
            songs = songs.filter { used.contains($0.key) }
        }
        return token
    }

    func updatePlay(_ token: Int, ms: Int64, final: Bool) {
        guard !PhonePolicy.offline, statsOn, !statsUnavailable, token == activePlay, let last = plays.indices.last, ms >= plays[last].ms else { return }
        if plays[last].ms != ms { plays[last].ms = ms }
        if final { scheduleStatsSave() }
    }

    /// A track change must not wait for an encrypted write of the whole play log: one write after 15 quiet seconds.
    private func scheduleStatsSave() {
        statsFlush?.cancel()
        statsFlush = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.statsFlush = nil
            self.writeStatsInBackground()
        }
    }

    /// The same write as `persistPrivateData`, from a copy and without waiting for it (it came in the middle of
    /// the next song). A background task keeps the app alive until the file is written.
    func writeStatsInBackground() {
        let marked = Diag.now()
        defer { Diag.mark("stats", since: marked) }
        statsFlush?.cancel(); statsFlush = nil
        guard !statsUnavailable else { return }
        let contents = StatsVault.Contents(plays: plays, songs: songs, searches: searches)
        let vault = self.vault
        let hold = BackgroundHold("stats")
        Self.statsWrites.async {
            let written = (try? vault.save(contents)) != nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if !written { self.statsFailed() }
                    hold.end()
                }
            }
        }
    }

    private func statsFailed() {
        statsUnavailable = true
        activePlay = nil
    }

    /// Leaving the screen or the profile: a pending change is written now, and a write on its way is waited for.
    func flushStats() {
        guard let pending = statsFlush else {
            Self.statsWrites.sync {}
            return
        }
        pending.cancel()
        statsFlush = nil
        _ = persistPrivateData()
    }

    /// Recently played songs, newest first, each once.
    var history: [Song] { Self.recent(plays, songs) }

    private var clears = 0
    private var removals: [String: Int] = [:]
    /// Changes when the history is cleared or this song is taken out of it. A listen is written only when its song
    /// ends, so the player asks: what was taken out meanwhile must not come back.
    func historyMark(_ songID: String) -> String { "\(clears).\(removals[songID] ?? 0)" }

    /// The history as its screens show it: the song being listened to first, each song once.
    nonisolated static func withCurrent(_ current: Song?, _ history: [Song]) -> [Song] {
        guard let current else { return history }
        return [current] + history.filter { $0.id != current.id }
    }

    nonisolated static func recent(_ plays: [PlayRecord], _ songs: [String: Song]) -> [Song] {
        var seen = Set<String>()
        return plays.reversed().compactMap { r in seen.insert(r.song).inserted ? songs[r.song] : nil }
    }

    @discardableResult
    func clearHistory() -> Bool {
        PlayLog.shared.current = nil
        guard persistPrivateData(clearing: true) else { return false }
        clears += 1
        activePlay = nil
        plays = []
        songs = [:]
        tasteLog.clear()
        return true
    }

    var canStartStatsOver: Bool { statsUnavailable && canSaveLibrary }
    var libraryWritable: Bool { canSaveLibrary }

    /// The vault may be unreadable only for a moment (iOS started the app for audio before the first unlock).
    /// Tries again; nothing is written until it reads.
    @discardableResult
    func retryStats() -> Bool {
        let vault = self.vault
        guard statsUnavailable, canSaveLibrary, let contents = try? Self.statsWrites.sync(execute: { try vault.load() })
        else { return false }
        plays = contents.plays; songs = contents.songs; searches = contents.searches
        PlayLog.shared.version &+= 1 // another log, maybe of the same length
        activePlay = nil
        statsUnavailable = false
        statsFailure = nil
        cleanStatsLengths()
        applyLengths()
        return true
    }

    @discardableResult
    func startStatsOver() -> Bool {
        guard canStartStatsOver else { return false }
        // The Keychain may have been locked only for a moment: if the file reads now, keep it.
        if retryStats() { return true }
        let vault = self.vault
        do {
            try Self.statsWrites.sync {
                try vault.setAside()
                try vault.save(.init())
            }
        } catch { return false }
        plays = []; songs = [:]; searches = []
        PlayLog.shared.version &+= 1
        activePlay = nil
        statsUnavailable = false
        return true
    }

    private var countCache: (key: String, value: Int)?
    /// Plays of at least 30 s (or 90 % of a shorter song). Remembered until the play log changes.
    func playCount(_ id: String, durationMs: Double) -> Int {
        let key = "\(id)|\(playsVersion)|\(Int(durationMs))"
        if let countCache, countCache.key == key { return countCache.value }
        let value = plays.lazy.filter {
            $0.song == id && ($0.ms >= 30_000 || (durationMs > 0 && durationMs < 30_000 && Double($0.ms) >= 0.9 * durationMs))
        }.count
        countCache = (key, value)
        return value
    }

    /// Removes every play of one song from history and statistics (Android: "Видалити з історії").
    @discardableResult
    func removeFromHistory(_ songID: String) -> Bool {
        if PlayLog.shared.current?.id == songID { PlayLog.shared.current = nil }
        tasteLog.remove(songID)
        removals[songID, default: 0] += 1
        guard plays.contains(where: { $0.song == songID }) else { return true }
        let previous = (plays, songs, activePlay)
        // The open play record is always the last one; drop the token if it belongs to this song.
        if plays.last?.song == songID { activePlay = nil }
        plays.removeAll { $0.song == songID }
        songs[songID] = nil
        guard persistPrivateData() else {
            (plays, songs, activePlay) = previous
            return false
        }
        return true
    }

    @discardableResult
    private func persistPrivateData(clearing: Bool = false, queries: [String]? = nil) -> Bool {
        let marked = Diag.now()
        defer { Diag.mark("stats", since: marked) }
        statsFlush?.cancel(); statsFlush = nil
        guard !statsUnavailable else { return false }
        let contents = StatsVault.Contents(plays: clearing ? [] : plays, songs: clearing ? [:] : songs,
                                           searches: queries ?? searches)
        let vault = self.vault
        do {
            try Self.statsWrites.sync { try vault.save(contents) }
            if let queries { searches = queries }
            return true
        } catch {
            statsFailed()
            return false
        }
    }

    // MARK: sync helpers (Link.swift)

    func replaceAll(liked: [Song], likedAt: [String: Int64], playlists: [UserPlaylist], tombs: [String: Int64]) throws {
        guard canSaveLibrary else { throw CocoaError(.fileWriteNoPermission) }
        let state = Stored(liked: liked, likedAt: likedAt, playlists: playlists, tombs: tombs, statsOn: statsOn)
        let data = try JSONEncoder().encode(state)
        try Self.writes.sync { try Storage.write(data, to: musicFile) }
        self.liked = liked; self.likedAt = likedAt; self.playlists = playlists; self.tombs = tombs
        touch()
    }

    // MARK: searches

    func addSearch(_ q: String) {
        // Nothing looked up in a private session is remembered either (N4).
        guard !PhonePolicy.offline, !UserDefaults.standard.bool(forKey: "phone.noSearch"), !PrivateSession.isOn() else { return }
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let recent = searches.filter { $0.caseInsensitiveCompare(q) != .orderedSame }
        persistPrivateData(queries: [q] + Array(recent.prefix(7)))
    }

    func removeSearch(_ q: String) {
        persistPrivateData(queries: searches.filter { $0 != q })
    }

    func clearSearches() {
        persistPrivateData(queries: [])
    }
}

// MARK: - Library sync with the user's computer (Link.swift). Same wire format and rules as the phone's
// Library.syncDump / syncMerge and the computer's db.rs: the newest change wins per like and per playlist.
extension MusicLibrary {
    func syncDump(cats: Set<String>) -> JSONObj {
        var o: JSONObj = ["t": "sync", "cats": Array(cats.subtracting(["stats"]))]
        if cats.contains("likes") {
            o["likes"] = liked.map { s -> [Any] in [PlaylistShare.wire(s), likedAt[s.id] ?? 0] }
            o["unlikes"] = tombs.filter { $0.key.hasPrefix("like:") }.map { k, at -> [Any] in [String(k.dropFirst(5)), at] }
        }
        if cats.contains("playlists") {
            o["playlists"] = playlists.map { p -> JSONObj in
                ["uid": p.id, "name": p.name, "desc": p.description, "created": p.created, "modified": p.modified, "songs": p.songs.map(PlaylistShare.wire)]
            }
            o["pldel"] = tombs.filter { $0.key.hasPrefix("playlist:") }.map { k, at -> [Any] in [String(k.dropFirst(9)), at] }
        }
        return o
    }

    /// Applies the computer's library (only kinds it sent and this iPhone accepts). True if anything changed.
    func syncMerge(_ o: JSONObj, accept: Set<String>) -> Bool {
        let sent = Set((o["cats"] as? [String]) ?? ["likes", "playlists", "saved"])
        let take = sent.intersection(accept)
        func pairs(_ k: String) -> [[Any]] { (o[k] as? [Any])?.compactMap { $0 as? [Any] } ?? [] }
        func num(_ x: Any?) -> Int64 { (x as? NSNumber)?.int64Value ?? 0 }
        var changed = false
        if take.contains("likes") {
            for p in pairs("likes") where p.count == 2 {
                guard let w = p[0] as? JSONObj, let s = PlaylistShare.song(w) else { continue }
                let at = num(p[1])
                if (tombs["like:" + s.id] ?? -1) >= at { continue }
                if isLiked(s.id) {
                    if at > (likedAt[s.id] ?? -1) {
                        likedAt[s.id] = at
                        tombs["like:" + s.id] = nil
                        changed = true
                    }
                    continue
                }
                liked.insert(s, at: 0); likedAt[s.id] = at; tombs["like:" + s.id] = nil; changed = true
            }
            for p in pairs("unlikes") where p.count == 2 {
                guard let id = p[0] as? String else { continue }
                let at = num(p[1])
                if let when = likedAt[id], isLiked(id) {
                    if when <= at { liked.removeAll { $0.id == id }; likedAt[id] = nil; tombs["like:" + id] = at; changed = true }
                } else {
                    if at > (tombs["like:" + id] ?? -1) { tombs["like:" + id] = at; changed = true }
                }
            }
        }
        if take.contains("playlists") {
            for p in (o["playlists"] as? [Any])?.compactMap({ $0 as? JSONObj }) ?? [] {
                guard let uid = p.s("uid") else { continue }
                let modified = num(p["modified"])
                let list = UserPlaylist(id: uid, name: p.s("name") ?? "", description: p.s("desc") ?? "",
                                        songs: p.a("songs").compactMap(PlaylistShare.song), created: num(p["created"]), modified: modified)
                if let i = playlists.firstIndex(where: { $0.id == uid }) {
                    if playlists[i].modified >= modified { continue }
                    playlists[i] = list; changed = true
                } else {
                    if (tombs["playlist:" + uid] ?? -1) >= modified { continue }
                    playlists.insert(list, at: 0); tombs["playlist:" + uid] = nil; changed = true
                }
            }
            for p in pairs("pldel") where p.count == 2 {
                guard let uid = p[0] as? String else { continue }
                let at = num(p[1])
                if let i = playlists.firstIndex(where: { $0.id == uid }) {
                    if playlists[i].modified <= at { playlists.remove(at: i); tombs["playlist:" + uid] = at; changed = true }
                } else {
                    if at > (tombs["playlist:" + uid] ?? -1) { tombs["playlist:" + uid] = at; changed = true }
                }
            }
        }
        if changed { save() }
        return changed
    }
}

extension MusicLibrary {
    /// Add only missing items. Preserve local playlist edits and order; never apply a backup's deletions.
    func restore(_ backup: BackupLibrary) throws {
        guard canSaveLibrary else { throw CocoaError(.fileWriteNoPermission) }
        let now = Self.now()
        var state = Stored(liked: liked, likedAt: likedAt, playlists: playlists, tombs: tombs, statsOn: statsOn)
        var known = Set(liked.map(\.id))
        for song in backup.liked where known.insert(song.id).inserted {
            state.liked.append(song)
            let key = "like:" + song.id
            state.likedAt[song.id] = state.tombs[key] == nil ? (backup.likedAt[song.id] ?? now) : now
            state.tombs[key] = nil
        }

        var index: [String: Int] = [:]
        for (i, list) in playlists.enumerated() { index[list.id] = i }
        for var list in backup.playlists {
            let key = "playlist:" + list.id
            if let i = index[list.id] {
                var ids = Set(state.playlists[i].songs.map(\.id))
                let additions = list.songs.filter { ids.insert($0.id).inserted }
                if !additions.isEmpty {
                    let previous = Set(state.playlists[i].songs.map(\.id))
                    state.playlists[i].songs.append(contentsOf: additions)
                    state.playlists[i].updateDates(previous: previous, now: now)
                    state.playlists[i].modified = now
                }
            } else {
                if state.tombs[key] != nil { list.modified = now }
                index[list.id] = state.playlists.count
                state.playlists.append(list)
            }
            state.tombs[key] = nil
        }
        // A full disk or unavailable file must leave both the UI and existing file unchanged.
        let data = try JSONEncoder().encode(state)
        try Self.writes.sync { try Storage.write(data, to: musicFile) }
        liked = state.liked; likedAt = state.likedAt; playlists = state.playlists; tombs = state.tombs
        version += 1
        applyLengths()
        if self === MusicLibrary.shared {
            LengthHealer.shared.heal(backup.liked.map(\.id) + backup.playlists.flatMap(\.songs).map(\.id))
        }
    }
}
