import Foundation

/// Songs saved on the iPhone to play without internet. The audio (AAC) is fetched the same way as for streaming
/// and written to Application Support/Downloads (excluded from iCloud backups).
@MainActor
final class Downloads: ObservableObject {
    static let shared = Downloads()

    private(set) var songIDs = Set<String>()
    @Published private(set) var songs: [Song] = [] {
        didSet { songIDs = Set(songs.map(\.id)) }
    }
    /// Songs being downloaded → progress 0…1.
    @Published private(set) var progress: [String: Double] = [:]
    /// Titles of songs in `progress`, for the Downloads screen (the row otherwise shows only the video id).
    @Published private(set) var titles: [String: String] = [:]
    @Published var lastError: String?

    nonisolated static func validID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    nonisolated static func checkedTotal(status: Int, range: String?, count: Int, offset: Int, previous: Int?) throws -> Int {
        let invalid = URLError(.badServerResponse)
        guard count > 0, count <= 2_000_000 else { throw invalid }
        if status == 200, offset == 0, previous == nil, range == nil { return count }
        guard status == 206, let range, range.hasPrefix("bytes ") else { throw invalid }
        let fields = range.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 2, let total = Int(fields[1]), total > 0, total <= 1_073_741_824,
              previous == nil || total == previous, offset >= 0, offset <= total - count,
              fields[0] == "\(offset)-\(offset + count - 1)" else { throw invalid }
        return total
    }

    private var pending: [Song] = []
    /// Downloads that failed since launch: offered for a retry, and not retried by the automatic ones in a loop.
    @Published private(set) var failedSongs: [Song] = []
    /// Songs fetched for a playlist kept offline: their failures go to the retry card, not to an alert each.
    private var automatic = Set<String>()
    /// "Little free space" is said once per launch, not on every library change.
    private var warnedLowSpace = false
    private var draining = false
    private var active: (id: String, task: Task<Void, Never>)?
    private var writable = true
    private var breaker = DownloadBreaker()
    private var runSize = 0
    private var runFailures = 0
    private var runStopped = false

    init() {
        defer { songIDs = Set(songs.map(\.id)) }
        do {
            let saved = try Storage.read([Song].self, from: Storage.downloadsFile)
            songs = Self.reconcile(saved ?? [], in: Storage.downloads, catalogueExists: saved != nil)
        } catch {
            writable = false
            lastError = T("Не вдалося зберегти медіатеку: {0}", error.localizedDescription)
        }
    }

    nonisolated private static func file(for id: String) -> URL { Storage.downloads.appendingPathComponent(id + ".m4a") }

    /// The local copy of a song, if it is downloaded.
    nonisolated static func localFile(_ id: String) -> URL? {
        guard validID(id) else { return nil }
        let f = file(for: id)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    /// Brings the catalogue and the Downloads folder back in step after a crash or a failed write.
    /// A missing catalogue can later be replaced by one containing just the newest song.
    /// Preserve completed audio even if that partial catalogue appears valid.
    nonisolated static func reconcile(_ list: [Song], in directory: URL, catalogueExists: Bool,
                                      fileManager: FileManager = .default) -> [Song] {
        var seen = Set<String>()
        let kept = list.filter { song in
            validID(song.id) && seen.insert(song.id).inserted &&
                fileManager.fileExists(atPath: directory.appendingPathComponent(song.id + ".m4a").path)
        }
        let listed = Set(kept.map(\.id))
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        let lost = directory.appendingPathComponent(".catalogue-lost")
        if !catalogueExists, names.contains(where: { $0.hasSuffix(".m4a") }) {
            try? Data().write(to: lost, options: .withoutOverwriting)
        }
        let protect = !catalogueExists || fileManager.fileExists(atPath: lost.path)
        for name in names {
            let url = directory.appendingPathComponent(name)
            if name.hasSuffix(".m4a.part") {
                try? fileManager.removeItem(at: url)
            } else if !protect, name.hasSuffix(".m4a") {
                let id = String(name.dropLast(4))
                guard validID(id), !listed.contains(id) else { continue }
                let recovery = directory.appendingPathComponent("Recovered", isDirectory: true)
                do {
                    try fileManager.createDirectory(at: recovery, withIntermediateDirectories: true)
                    try fileManager.moveItem(at: url, to: recovery.appendingPathComponent(name))
                } catch { continue } // Leave the original in place on collision or I/O failure.
            }
        }
        return kept
    }

    func isDownloaded(_ id: String) -> Bool { songIDs.contains(id) }

    private func persist(_ updated: [Song]) throws {
        try Storage.write(JSONEncoder().encode(updated), to: Storage.downloadsFile)
        songs = updated
    }

    /// FIX-lengths: the catalogue of saved songs follows the book.
    func applyLengths() {
        let healed = LengthMigration.healed(songs)
        if writable, healed != songs { try? persist(healed) }
    }

    func cancelPending() {
        for song in pending { progress[song.id] = nil }
        pending.removeAll()
        active?.task.cancel()
    }

    func download(_ list: [Song], automatic: Bool = false) {
        guard writable, !PhonePolicy.offline else { return }
        for s in list where Self.validID(s.id) && !isDownloaded(s.id) && progress[s.id] == nil && !s.isVideo {
            if automatic { self.automatic.insert(s.id) } else { self.automatic.remove(s.id) }
            failedSongs.removeAll { $0.id == s.id }
            setExcluded(s.id, false)
            progress[s.id] = 0
            titles[s.id] = s.title
            pending.append(s)
            runSize += 1
        }
        guard !draining, !pending.isEmpty else { return }
        draining = true
        Task {
            while !pending.isEmpty {
                // Songs the person asked for come first; kept-offline ones wait for good conditions.
                let manual = pending.firstIndex { !self.automatic.contains($0.id) }
                guard let next = manual ?? (WorkBudget.allowed(.bulk, .now) ? 0 : nil) else { dropAutomatic(); break }
                let song = pending.remove(at: next)
                let task = Task { await self.fetch(song) }
                active = (song.id, task)
                await task.value
                active = nil
            }
            // One summary for the whole run, never an alert per song.
            if runStopped {
                lastError = T("YouTube тимчасово не віддає пісні. Завантаження призупинено, решту можна повторити пізніше.")
            } else if runFailures > 0 {
                lastError = T("Не вдалося завантажити пісень: {0}. Їх можна повторити в «Завантаженнях».", runFailures)
            }
            runSize = 0
            runFailures = 0
            runStopped = false
            draining = false
        }
    }

    /// Left for the next launch, library change or network change.
    private func dropAutomatic() {
        for song in pending where automatic.contains(song.id) {
            automatic.remove(song.id)
            progress[song.id] = nil
        }
        pending.removeAll { progress[$0.id] == nil }
    }

    /// Puts a checked file in the place of a downloaded one. The old file stays unless the new one is whole.
    nonisolated static func swapIn(_ new: URL, for old: URL, total: Int, recording: String) -> Bool {
        guard Mp4Check.passes(new, total: total, id: recording, lane: "download") else { return false }
        OfflineAudio.mark(new, recording: recording)
        do { _ = try FileManager.default.replaceItemAt(old, withItemAt: new) } catch { return false }
        OfflineAudio.mark(old, recording: recording) // replaceItemAt may keep the old file's attributes
        return true
    }

    /// Whose audio an album song is downloaded from: the album's recording where there is one.
    private func recordingID(for song: Song) async -> String {
        guard song.track.needsAudioVersion else { return song.id }
        return await AudioVersions.shared.id(for: song.track) ?? song.id
    }

    private var replacingClips = false

    /// Album songs downloaded before as their music video get the album's audio, one at a time. Once per install;
    /// a failure leaves the old file and is tried again on another launch.
    func replaceClipStandIns() {
        let done = "phone.clipDownloadsV1"
        guard !replacingClips, writable, !PhonePolicy.offline, allowedNetwork,
              !UserDefaults.standard.bool(forKey: done) else { return }
        let rows = songs.filter { song in
            song.track.needsAudioVersion && (Self.localFile(song.id).map { OfflineAudio.recording(of: $0) == nil } ?? false)
        }
        replacingClips = true
        Task(priority: .utility) {
            var complete = true
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clips", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for song in rows {
                guard !PhonePolicy.offline, allowedNetwork,
                      WorkBudget.allowed(.bulk, .now, started: true) else { complete = false; break }
                guard let pair = await AudioVersions.shared.id(for: song.track) else { complete = false; continue }
                guard pair != song.id, let old = Self.localFile(song.id) else { continue }
                let new = folder.appendingPathComponent(pair + ".m4a")
                try? FileManager.default.removeItem(at: new)
                var swapped = false
                if let source = try? await StreamResolver.shared.stream(for: pair, remember: false, lane: .bulk,
                        quality: StreamQuality.download(expensive: PhoneResources.shared.expensiveNetwork)),
                   (try? await TripCache.fetch(source.url, to: new, directory: folder)) != nil,
                   let size = try? new.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    LengthBook.shared.note(pair, source.duration, .stated) // length-ok: YouTube states it
                    // Not removed meanwhile: a deleted download must not come back.
                    if isDownloaded(song.id) {
                        swapped = await Task.detached(priority: .utility) {
                            Self.swapIn(new, for: old, total: size, recording: pair)
                        }.value
                    }
                    if swapped { LengthBook.shared.note(song.id, source.duration, .stated) } // length-ok: YouTube states it
                }
                if !swapped { complete = false }
                try? FileManager.default.removeItem(at: new)
                Diag.log("download", ["tag": Diag.tag(song.id), "action": swapped ? "replaced" : "kept"])
            }
            if complete { UserDefaults.standard.set(true, forKey: done) }
            replacingClips = false
            applyLengths()
        }
    }

    /// One attempt from the start: a new address may be of another size, so the `.part` file starts empty.
    private func fetchBytes(_ song: Song, from id: String, avoiding: String?,
                        used: inout URL?) async throws -> (StreamResolver.Resolved, URL, Int) {
        let source = try await StreamResolver.shared.stream(for: id, remember: false, lane: .bulk,
                                                            avoiding: avoiding,
                                                            quality: StreamQuality.download(expensive: PhoneResources.shared.expensiveNetwork))
        let url = source.url
        used = url
        let tmp = Self.file(for: song.id).appendingPathExtension("part")
        try Data().write(to: tmp, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let handle = try FileHandle(forWritingTo: tmp)
        var closed = false
        defer { if !closed { try? handle.close() } }
        // In 2 MB pieces, like a player reading it (big single requests are slowed down by YouTube).
        let chunk = 2_000_000
        var offset = 0
        var total: Int?
        var validator: String?
        repeat {
            try Task.checkCancellation()
            if automatic.contains(song.id), !WorkBudget.allowed(.bulk, .now, started: true) { throw CancellationError() }
            var r = URLRequest(url: url)
            for (k, v) in StreamResolver.mediaHeaders(for: url) { r.setValue(v, forHTTPHeaderField: k) }
            r.setValue("bytes=\(offset)-\(offset + chunk - 1)", forHTTPHeaderField: "Range")
            if let validator { r.setValue(validator, forHTTPHeaderField: "If-Range") }
            // The song that is starting has the link first.
            await MediaFirst.wait()
            let (data, http) = try await Net.response(r, for: .media)
            try Task.checkCancellation()
            let length = http.value(forHTTPHeaderField: "Content-Length")
            let tag = http.value(forHTTPHeaderField: "ETag")
            guard (length == nil && http.statusCode == 206) || length.flatMap(Int.init) == data.count,
                  validator == nil || validator == tag,
                  ["audio/mp4", "video/mp4", "application/octet-stream"].contains(http.mimeType ?? "") else {
                throw URLError(.badServerResponse)
            }
            if offset == 0, let tag, !tag.hasPrefix("W/") { validator = tag }
            total = try Self.checkedTotal(status: http.statusCode, range: http.value(forHTTPHeaderField: "Content-Range"),
                                          count: data.count, offset: offset, previous: total)
            try handle.write(contentsOf: data)
            Diag.count("bytes.download", data.count)
            offset += data.count
            if let t = total, t > 0 { progress[song.id] = Double(offset) / Double(t) }
        } while offset != total
        try handle.close()
        closed = true
        try Task.checkCancellation()
        guard let size = total, size == offset else { throw URLError(.badServerResponse) }
        LengthBook.shared.note(id, source.duration, .stated) // length-ok: YouTube states it
        let sound = await Task.detached(priority: .utility) {
            Mp4Check.passes(tmp, total: size, id: id, lane: "download")
        }.value
        guard sound else {
            try? FileManager.default.removeItem(at: tmp)
            throw URLError(.cannotDecodeContentData)
        }
        return (source, tmp, size)
    }

    private func fetch(_ song: Song) async {
        var used: URL?
        var refreshed = false
        do {
            try Task.checkCancellation()
            // A long run of kept-offline songs goes gently.
            if automatic.contains(song.id) { try await Task.sleep(nanoseconds: 3_000_000_000) }
            let id = await recordingID(for: song)
            let result: (StreamResolver.Resolved, URL, Int)
            do {
                result = try await fetchBytes(song, from: id, avoiding: nil, used: &used)
            } catch where StreamResolver.isForbidden(error) && !Task.isCancelled {
                // A refused address: one fresh one, from the other client.
                Diag.count("download.refresh403")
                refreshed = true
                await StreamResolver.shared.forget(id)
                let refused = used.flatMap { StreamResolver.issuer(of: $0) }
                result = try await fetchBytes(song, from: id, avoiding: refused, used: &used)
            }
            let (source, tmp, _) = result
            LengthBook.shared.note(song.id, source.duration, .stated) // length-ok: YouTube states it
            var saved = song
            if let seconds = LengthBook.shared.seconds(for: song) {
                saved.duration = Int(seconds.rounded()) // length-ok: the catalogue of downloads follows the book
            }
            // Catalogue first: a crash after this line leaves an entry whose file is missing, which the next launch
            // drops (reconcile). The reverse order could leave audio that no screen lists or can delete.
            let previous = songs
            try persist([saved] + previous.filter { $0.id != song.id })
            let destination = Self.file(for: song.id)
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: tmp)
                } else {
                    try FileManager.default.moveItem(at: tmp, to: destination)
                }
            } catch {
                try? persist(previous)
                throw error
            }
            OfflineAudio.mark(destination, recording: id)
            breaker.succeeded()
            progress[song.id] = nil
            if let thumb = song.thumbnail { _ = await ImageCache.shared.load(YTParser.resize(thumb, 544) ?? thumb) }
        } catch {
            try? FileManager.default.removeItem(at: Self.file(for: song.id).appendingPathExtension("part"))
            if !Task.isCancelled, !PhonePolicy.offline, !(error is CancellationError) {
                failedSongs.removeAll { $0.id == song.id }
                failedSongs.append(song)
                // Never a raw system word such as "cancelled".
                let reason = (error as? URLError)?.code == .cancelled
                    ? T("Завантаження перервано. Спробуйте ще раз.") : error.userMessage
                let forbidden = StreamResolver.isForbidden(error)
                if forbidden, let used {
                    Diag.log("media403", StreamResolver.mediaReport(used, lane: "bulk", refreshed: refreshed))
                }
                if runSize == 1 && !automatic.contains(song.id) {
                    lastError = T("Не вдалося завантажити «{0}»: {1}", song.title, reason)
                } else if !automatic.contains(song.id) {
                    runFailures += 1
                }
                if breaker.failed(forbidden: forbidden) == .stop { stopRun(forbidden: forbidden) }
            }
        }
        automatic.remove(song.id)
        progress[song.id] = nil
    }

    /// Everything still waiting goes to the retry card; YouTube gets a rest (background lanes only).
    private func stopRun(forbidden: Bool) {
        for song in pending {
            if !failedSongs.contains(where: { $0.id == song.id }) { failedSongs.append(song) }
            progress[song.id] = nil
            automatic.remove(song.id)
        }
        pending.removeAll()
        breaker = DownloadBreaker()
        runStopped = true
        if forbidden { Task { await StreamResolver.shared.throttleAfterRefusals() } }
    }

    func cancel(_ id: String) {
        if active?.id == id { active?.task.cancel() }
        else {
            pending.removeAll { $0.id == id }
            automatic.remove(id)
            progress[id] = nil
        }
    }

    func remove(_ id: String) {
        guard writable, Self.validID(id), isDownloaded(id) else { return }
        cancel(id)
        // A song removed by hand must not come back just because its playlist is kept offline.
        setExcluded(id, true)
        do {
            try persist(songs.filter { $0.id != id })
            try FileManager.default.removeItem(at: Self.file(for: id))
            NotificationCenter.default.post(name: Self.removed, object: nil)
        } catch { lastError = error.localizedDescription }
    }

    /// A saved file went: whoever holds it open for later must look again.
    nonisolated static let removed = Notification.Name("DownloadsRemoved")

    /// Removes the chosen songs with one write of the catalogue; returns how many went.
    @discardableResult
    func remove(_ ids: Set<String>) -> Int {
        let gone = songs.filter { ids.contains($0.id) && Self.validID($0.id) }
        guard writable, !gone.isEmpty else { return 0 }
        for song in gone {
            cancel(song.id)
            setExcluded(song.id, true)
        }
        do {
            let left = Set(gone.map(\.id))
            try persist(songs.filter { !left.contains($0.id) })
        } catch {
            lastError = error.localizedDescription
            return 0
        }
        for song in gone { try? FileManager.default.removeItem(at: Self.file(for: song.id)) }
        NotificationCenter.default.post(name: Self.removed, object: nil)
        return gone.count
    }

    // MARK: playlists kept offline

    /// The id of "Liked songs" among the playlists kept offline.
    nonisolated static let likedID = "liked"
    static let autoLimit = 2000
    static let minimumFree: Int64 = 500_000_000
    static var wifiOnly: Bool { UserDefaults.standard.object(forKey: "phone.offlineWifiOnly") as? Bool ?? true }

    private var offlineKey: String { "phone.offlinePlaylists." + PhoneProfile.currentID }
    private var excludedKey: String { "phone.offlineExcluded" }
    var offlinePlaylists: Set<String> { Set(UserDefaults.standard.stringArray(forKey: offlineKey) ?? []) }
    private var excluded: Set<String> { Set(UserDefaults.standard.stringArray(forKey: excludedKey) ?? []) }

    private func setExcluded(_ id: String, _ on: Bool) {
        var ids = excluded
        guard ids.contains(id) != on else { return }
        if on { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(ids.sorted(), forKey: excludedKey)
    }

    static func songs(of id: String, in music: MusicLibrary) -> [Song] {
        let list = id == likedID ? music.liked : music.playlist(id)?.songs ?? []
        return list.filter { validID($0.id) && !$0.isVideo }
    }

    /// What the playlists kept offline still miss: each song once, never more than the limit allows.
    static func missing(_ lists: [[Song]], known: Set<String>, room: Int) -> [Song] {
        var seen = known
        var result: [Song] = []
        for song in lists.joined() where result.count < room && seen.insert(song.id).inserted { result.append(song) }
        return result
    }

    func setOffline(_ id: String, _ on: Bool, music: MusicLibrary) {
        var ids = offlinePlaylists
        if on { ids.insert(id) } else { ids.remove(id) }
        objectWillChange.send()
        UserDefaults.standard.set(ids.sorted(), forKey: offlineKey)
        guard on else { return }
        // Turning it on again also brings back songs removed by hand.
        for song in Self.songs(of: id, in: music) {
            setExcluded(song.id, false)
            failedSongs.removeAll { $0.id == song.id }
        }
        syncOffline(music)
    }

    var allowedNetwork: Bool { (!Self.wifiOnly || PhoneResources.shared.unmetered) && !StreamQuality.saving }

    nonisolated static func freeBytes() -> Int64 {
        let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// Downloads what the playlists kept offline miss. Called on launch, on library changes and on a new network.
    func syncOffline(_ music: MusicLibrary) {
        replaceClipStandIns()
        let ids = offlinePlaylists
        guard !ids.isEmpty, writable, !PhonePolicy.offline, allowedNetwork else { return }
        let known = Set(songs.map(\.id)).union(progress.keys).union(excluded).union(failedSongs.map(\.id))
        let batch = Self.missing(ids.sorted().map { Self.songs(of: $0, in: music) }, known: known,
                                 room: max(0, Self.autoLimit - songs.count - progress.count))
        guard !batch.isEmpty else { return }
        guard Self.freeBytes() >= Self.minimumFree else {
            if !warnedLowSpace { warnedLowSpace = true; lastError = T("Мало вільного місця") }
            return
        }
        download(batch, automatic: true)
    }

    var bytesUsed: Int64 {
        songs.reduce(0) { sum, s in
            sum + ((try? FileManager.default.attributesOfItem(atPath: Self.file(for: s.id).path)[.size] as? Int64) ?? 0)
        }
    }
}
