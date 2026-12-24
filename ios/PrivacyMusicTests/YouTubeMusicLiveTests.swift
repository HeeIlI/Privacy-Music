import AVFoundation
import XCTest
@testable import PrivacyMusic

/// Live checks against YouTube Music (the CI runner is online): the catalogue answers parse, and a song's audio
/// address really opens and serves bytes from the middle of the file (what AVPlayer does when seeking).
/// They need the network; on a machine without it they are skipped.
final class YouTubeMusicLiveTests: XCTestCase {
    private func online() async throws {
        do { _ = try await Net.data(URLRequest(url: URL(string: "https://music.youtube.com/")!)) }
        catch { throw XCTSkip("no network: \(error.localizedDescription)") }
    }

    func testSearchFindsSongsAndArtists() async throws {
        try await online()
        let shelves = try await YTMusic.shared.search("Rick Astley Never Gonna Give You Up")
        let items = shelves.flatMap(\.items)
        XCTAssertTrue(items.contains { $0.song?.id == "dQw4w9WgXcQ" }, "the song itself is in the results")
        XCTAssertTrue(items.contains { $0.isArtist }, "an artist is in the results")
        XCTAssertTrue(items.compactMap(\.song).allSatisfy { !$0.title.isEmpty && $0.id.count == 11 })
    }

    /// Every built-in starter artist must resolve to a channel whose page is accepted and has a photo. The printed
    /// SEEDS_JSON is what Resources/SeedArtists.json is made from (no personal data: only the built-in names).
    func testEverySeedArtistResolves() async throws {
        try await online()
        var found: [String] = []
        var failed: [String] = []
        for name in TasteArtist.builtInNames {
            do {
                // The runner's network sometimes times out on single requests: a timeout is asked again twice,
                // anything else (no match, a rejected page) fails at once.
                var attempt = 0
                var answer: [Shelf]?
                while answer == nil {
                    do { answer = try await YTMusic.shared.search(name, params: TasteArtist.artistsParams, language: "en") }
                    catch let error as URLError where error.code == .timedOut && attempt < 2 {
                        attempt += 1
                        try await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                }
                let shelves = answer ?? []
                let wanted = TasteArtist(name: name)
                guard let match = TasteArtist.catalogue(shelves).first(where: { $0.matches(wanted) }),
                      let channel = match.browseID else { failed.append(name + ": no exact match"); continue }
                let page = try await YTMusic.shared.browse(channel)
                let artist = TasteArtist(name: name, browseID: channel)
                if !artist.accepts(page.header) { failed.append(name + ": page rejected") }
                if (page.header?.thumbnail ?? match.thumbnail) == nil { failed.append(name + ": no photo") }
                found.append("{\"name\":\"\(name)\",\"id\":\"\(channel)\"}")
            } catch {
                failed.append(name + ": \(error)")
            }
        }
        print("SEEDS_JSON:[\(found.joined(separator: ","))]")
        XCTAssertEqual(failed, [], "seeds that did not resolve")
    }

    func testMoodsAndChartPagesParse() async throws {
        try await online()
        let moods = try await YTMusic.shared.moods()
        XCTAssertFalse(moods.isEmpty, "no mood buttons")
        let chart = SearchSections.chartItems(try await YTMusic.shared.browse("FEmusic_charts").shelves)
        XCTAssertFalse(chart.isEmpty, "no chart items")
    }

    func testHomeHasShelves() async throws {
        try await online()
        let page = try await YTMusic.shared.home()
        XCTAssertGreaterThan(page.shelves.count, 1)
        XCTAssertTrue(page.shelves.contains { !$0.items.isEmpty })
    }

    func testAlbumArtistAndQueue() async throws {
        try await online()
        let shelves = try await YTMusic.shared.search("Queen A Night at the Opera")
        guard case .album(let album)? = shelves.flatMap(\.items).first(where: { if case .album = $0 { return true }; return false }) else {
            return XCTFail("no album in the results")
        }
        let page = try await YTMusic.shared.browse(album.browseId)
        XCTAssertEqual(page.header?.kind, .album)
        XCTAssertGreaterThan(page.songs.count, 5, "album tracks")
        XCTAssertNotNil(page.songs.first?.album)
        let radio = try await YTMusic.shared.radio("dQw4w9WgXcQ")
        XCTAssertGreaterThan(radio.count, 5, "a song's radio")
    }

    /// Logs which version each row of an album and of its queue is: does YouTube list a clip where audio exists?
    func testAlbumTrackVersions() async throws {
        try await online()
        let shelves = try await YTMusic.shared.search("Hurry Up Tomorrow The Weeknd")
        let album = try XCTUnwrap(shelves.flatMap(\.items).compactMap { item -> AlbumItem? in
            if case .album(let album) = item { return album }
            return nil
        }.first)
        let page = try await YTMusic.shared.browse(album.browseId)
        for song in page.songs { print("ALBUM_ROW \(song.id) \(song.videoType ?? "unknown") \(song.title)") }
        let pid = try XCTUnwrap(page.header?.playlistId ?? album.playlistId)
        let queue = try await YTMusic.shared.playlistSongs(pid)
        XCTAssertFalse(queue.isEmpty)
        for song in queue { print("QUEUE_ROW \(song.id) \(song.videoType ?? "unknown") \(song.title)") }
        // What the player asks to find a clip's audio pair.
        if let clip = queue.first(where: { $0.videoType == "MUSIC_VIDEO_TYPE_OMV" }) {
            let radio = try await YTMusic.shared.queue(videoId: clip.id, playlistId: "RDAMVM" + clip.id).songs
            for song in radio.prefix(3) { print("PAIR_ROW \(song.id) \(song.videoType ?? "unknown") \(song.title)") }
        }
        // Does the songs-only search offer an audio version (ATV) of an album row that is a real clip?
        for title in ["Open Hearts", "Timeless", "Cry For Me"] {
            let found = try await YTMusic.shared.search("The Weeknd " + title, params: "EgWKAQIIAWoMEA4QChADEAQQCRAF")
            for song in found.flatMap(\.items).compactMap(\.song).prefix(3) {
                print("SONGS_ROW \(title) | \(song.id) \(song.videoType ?? "unknown") \(song.duration ?? -1) \(song.title)")
            }
        }
    }

    /// 0.7.3 N1, step 0: does the player answer of our clients say how loud a song is? Built-in artists only.
    func testLoudnessIsOffered() async throws {
        try await online()
        for query in ["Rick Astley Never Gonna Give You Up", "The Weeknd Blinding Lights", "Queen Bohemian Rhapsody",
                      "Billie Eilish bad guy"] {
            guard let song = try await YTMusic.shared.search(query).flatMap(\.items).compactMap(\.song).first else {
                print("LOUDNESS \(query): not found"); continue
            }
            let probes = await StreamResolver.shared.probeAnswers(song.id)
            print("LOUDNESS \(query) [\(song.id)] answers=\(probes.count)")
            var answers = probes
            let client = StreamResolver.Client.vision
            var context: JSONObj = ["clientName": client.name, "clientVersion": client.version,
                                    "userAgent": client.userAgent, "hl": "en", "gl": "US"]
            for (key, value) in client.device { context[key] = value }
            var request = URLRequest(url: try XCTUnwrap(URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")))
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["context": ["client": context], "videoId": song.id,
                                                                           "contentCheckOk": true, "racyCheckOk": true] as JSONObj)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(client.number, forHTTPHeaderField: "X-YouTube-Client-Name")
            request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
            answers.append((client: "plain-vision", answer: try await Net.json(request, for: .player)))
            for probe in answers {
                let format = StreamResolver.audioFormat(probe.answer, quality: "auto") ?? [:]
                let config = probe.answer.o("playerConfig")?.o("audioConfig")
                print("LOUDNESS \(probe.client) format=\(format["loudnessDb"] ?? "none") "
                      + "config=\(config?["loudnessDb"] ?? "none") perceptual=\(config?["perceptualLoudnessDb"] ?? "none") "
                      + "status=\(probe.answer.o("playabilityStatus")?.s("status") ?? "-") "
                      + "formatKeys=\(format.keys.sorted()) configKeys=\(config.map { $0.keys.sorted() } ?? [])")
            }
        }
    }

    func testStreamAddressServesTheWholeFile() async throws {
        try await online()
        let started = Date()
        let url = try await StreamResolver.shared.url(for: "dQw4w9WgXcQ")
        print("resolved in \(Date().timeIntervalSince(started)) s")
        for range in ["bytes=0-99999", "bytes=2000000-2099999"] {
            var r = URLRequest(url: url)
            r.setValue("AppleCoreMedia/1.0.0.21E236 (iPhone; U; CPU OS 17_4 like Mac OS X; en_us)", forHTTPHeaderField: "User-Agent")
            r.setValue(range, forHTTPHeaderField: "Range")
            let (data, response) = try await Net.response(r, for: .media)
            XCTAssertEqual(response.statusCode, 206, range)
            XCTAssertEqual(data.count, 100_000, range)
        }
        // A second call is answered from the cache at once.
        let again = Date()
        _ = try await StreamResolver.shared.url(for: "dQw4w9WgXcQ")
        XCTAssertLessThan(Date().timeIntervalSince(again), 0.5)
    }

    func testVisionOSClientReturnsPlayableAudio() async throws {
        try await online()
        let client = StreamResolver.Client.vision
        var context: JSONObj = ["clientName": client.name, "clientVersion": client.version, "userAgent": client.userAgent,
                                "hl": "en", "gl": "US"]
        for (key, value) in client.device { context[key] = value }
        let body: JSONObj = ["context": ["client": context], "videoId": "dQw4w9WgXcQ", "contentCheckOk": true, "racyCheckOk": true]
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.number, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        let answer = try await Net.json(request, for: .player)
        XCTAssertEqual(answer.o("playabilityStatus")?.s("status"), "OK")
        let format = try XCTUnwrap(StreamResolver.audioFormat(answer, quality: "auto"), "AAC audio")
        // The address must really serve sound, not only be listed (what the app does after a TV sign-in request).
        let wait = StreamResolver.adWait(answer)
        let address = format.s("url")
        let challenge = address.flatMap { URLComponents(string: $0)?.queryItems?.first { $0.name == "n" } } != nil
        print("visionOS: direct url \(address != nil), cipher \(format.s("signatureCipher") != nil), n \(challenge), window \(wait) s")
        guard let address, !challenge, let url = URL(string: address) else {
            throw XCTSkip("visionOS address needs the player script; the resolver solves it the same way as for TV")
        }
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64((wait + 0.2) * 1_000_000_000)) }
        var media = URLRequest(url: url)
        for (k, v) in StreamResolver.mediaHeaders(for: url) { media.setValue(v, forHTTPHeaderField: k) }
        media.setValue("bytes=0-99999", forHTTPHeaderField: "Range")
        let (data, response) = try await Net.response(media, for: .media)
        XCTAssertEqual(response.statusCode, 206, "visionOS audio bytes")
        XCTAssertEqual(data.count, 100_000, "visionOS audio bytes")
    }

    /// F29, a probe and not a check: where does a doubled length come from? Prints, per song, what YouTube states
    /// for each AAC format and what the downloaded file measures. The reviewer reads the LENGTHPROBE lines.
    func testLiveLengthProbe() async throws {
        try await online()
        for query in ["Fat Papi FREAKED OUT", "Fat Papi ON MY MIND", "Rick Astley Never Gonna Give You Up",
                      "The Weeknd Blinding Lights"] {
            guard let song = try await YTMusic.shared.search(query).flatMap(\.items).compactMap(\.song).first else {
                print("LENGTHPROBE \(query): not found"); continue
            }
            let client = StreamResolver.Client.vision
            var context: JSONObj = ["clientName": client.name, "clientVersion": client.version,
                                    "userAgent": client.userAgent, "hl": "en", "gl": "US"]
            for (key, value) in client.device { context[key] = value }
            let body: JSONObj = ["context": ["client": context], "videoId": song.id, "contentCheckOk": true,
                                 "racyCheckOk": true]
            var request = URLRequest(url: try XCTUnwrap(URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")))
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(client.number, forHTTPHeaderField: "X-YouTube-Client-Name")
            request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
            let answer = try await Net.json(request, for: .player)
            let formats = (answer.o("streamingData")?.a("adaptiveFormats") ?? [])
                .filter { ($0.s("mimeType") ?? "").hasPrefix("audio/mp4") }
            let seconds = answer.o("videoDetails")?.s("lengthSeconds") ?? "-"
            for format in formats {
                print("LENGTHPROBE \(query) [\(song.id)] itag=\(format["itag"] ?? "-") \(format.s("mimeType") ?? "-") "
                      + "approxDurationMs=\(format.s("approxDurationMs") ?? "-") lengthSeconds=\(seconds) catalogue=\(song.duration ?? 0)")
                guard let address = format.s("url"), let url = URL(string: address) else { continue }
                let wait = StreamResolver.adWait(answer)
                if wait > 0 { try await Task.sleep(nanoseconds: UInt64((wait + 0.2) * 1_000_000_000)) }
                var media = URLRequest(url: url)
                for (k, v) in StreamResolver.mediaHeaders(for: url) { media.setValue(v, forHTTPHeaderField: k) }
                media.setValue("bytes=0-6291455", forHTTPHeaderField: "Range")
                guard let (data, _) = try? await Net.response(media, for: .media) else { continue }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
                try data.write(to: file)
                defer { try? FileManager.default.removeItem(at: file) }
                let asset = AVURLAsset(url: file)
                let container = (try? await asset.load(.duration))?.seconds ?? -1
                let range = (try? await asset.loadTracks(withMediaType: .audio).first?.load(.timeRange))?.end.seconds ?? -1
                let silent = QuietTail.silentFrom(url: file) ?? -1
                let decoded = MediaLength.decodedSeconds(file) ?? -1
                print("LENGTHPROBE \(query) itag=\(format["itag"] ?? "-") decoded=\(decoded)")
                print("LENGTHPROBE \(query) itag=\(format["itag"] ?? "-") bytes=\(data.count) container=\(container) "
                      + "timeRange=\(range) silentFrom=\(silent)")
            }
            for quality in ["auto", "low", "high"] {
                guard let chosen = StreamResolver.audioFormat(answer, quality: quality) else { continue }
                await StreamResolver.shared.forget(song.id)
                let previous = UserDefaults.standard.string(forKey: "phone.quality")
                UserDefaults.standard.set(quality, forKey: "phone.quality")
                defer { UserDefaults.standard.set(previous, forKey: "phone.quality") }
                guard let resolved = try? await StreamResolver.shared.stream(for: song.id) else { continue }
                var media = URLRequest(url: resolved.url)
                for (k, v) in StreamResolver.mediaHeaders(for: resolved.url) { media.setValue(v, forHTTPHeaderField: k) }
                media.setValue("bytes=0-6291455", forHTTPHeaderField: "Range")
                guard let (data, _) = try? await Net.response(media, for: .media) else { continue }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
                try data.write(to: file)
                defer { try? FileManager.default.removeItem(at: file) }
                let container = (try? await AVURLAsset(url: file).load(.duration))?.seconds ?? -1 // length-ok: probe
                print("LENGTHPROBE \(query) quality=\(quality) itag=\(chosen["itag"] ?? "-") stated=\(resolved.duration ?? -1) "
                      + "bytes=\(data.count) container=\(container) decoded=\(MediaLength.decodedSeconds(file) ?? -1)")
            }
        }
    }

    @MainActor
    func testTimeToFirstMediaProgress() async throws {
        try await online()
        let player = try XCTUnwrap(PlayerController.shared)
        // Use the same guest-playable control as the byte-range and transition checks.
        let song = Song(id: "dQw4w9WgXcQ", title: "Start latency")
        defer { player.pause() }
        player.clearPreloading()
        await StreamResolver.shared.forget(song.id)
        for mode in ["uncached URL", "cached URL", "prepared audio"] {
            if mode == "prepared audio" {
                let before = player.position
                player.preheat([song])
                for _ in 0..<450 {
                    if player.hasPreparedAudio(song.id) { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                XCTAssertTrue(player.hasPreparedAudio(song.id))
                XCTAssertFalse(player.isPlaying)
                XCTAssertEqual(player.position, before, accuracy: 0.15)
            }
            let start = ProcessInfo.processInfo.systemUptime
            player.playSongs([song], startAt: 0)
            var elapsed: Double { ProcessInfo.processInfo.systemUptime - start }
            while elapsed < 75 && (player.isBuffering || player.position <= 0) {
                if let failure = player.failure { return XCTFail(failure.message) }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertGreaterThan(player.position, 0)
            XCTAssertFalse(player.isBuffering)
            if mode == "prepared audio" { XCTAssertTrue(player.usedPreparedAudio) }
            print("First media progress (\(mode)): \(elapsed) s at \(player.position)")
            player.pause()
        }
    }

    /// FIX-lengths step 11: the economy format (HE-AAC) shows YouTube's length, seeks in real time and ends on time.
    @MainActor
    func testEconomyHEAACSeeksAndEndsOnTime() async throws {
        try await online()
        let previous = UserDefaults.standard.string(forKey: "phone.quality")
        UserDefaults.standard.set("low", forKey: "phone.quality")
        defer { UserDefaults.standard.set(previous, forKey: "phone.quality") }
        let id = "dQw4w9WgXcQ"
        await StreamResolver.shared.forget(id)
        let source = try await StreamResolver.shared.stream(for: id)
        let expected = try XCTUnwrap(source.duration)
        XCTAssertTrue((200...225).contains(expected))
        let player = try XCTUnwrap(PlayerController.shared)
        player.clearPreloading()
        defer { player.pause() }
        player.playSongs([Song(id: id, title: "HE-AAC", duration: 213), Song(id: id, title: "next", duration: 213)], startAt: 0)
        func wait(_ seconds: Int, _ what: String, _ condition: () -> Bool) async throws {
            for _ in 0..<(seconds * 10) {
                if condition() { return }
                if let failure = player.failure { XCTFail(failure.message); throw URLError(.unknown) }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            XCTFail("timed out: " + what)
            throw URLError(.timedOut)
        }
        try await wait(60, "first sound") { player.isPlaying && !player.isBuffering && player.position > 0.5 }
        XCTAssertEqual(player.duration, expected, accuracy: 1, "the length is YouTube's, not the doubled container")
        player.seek(to: 100)
        try await wait(30, "after the seek") { !player.isBuffering && player.position > 100.5 }
        let start = player.position
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(player.position - start, 3, accuracy: 0.8, "the clock keeps real time after a seek")
        player.seek(to: expected - 3)
        try await wait(30, "the next song") { player.index == 1 }
    }

    /// Exercise the native media stack as well as the HTTP client. Seek near each
    /// natural end so the test crosses three boundaries without playing full songs.
    @MainActor
    func testStreamContinuesThroughThreeBoundaries() async throws {
        try await online()
        let id = "dQw4w9WgXcQ"
        let source = try await StreamResolver.shared.stream(for: id)
        let expected = try XCTUnwrap(source.duration)
        print("Audio duration from the stream: \(expected)")
        XCTAssertTrue((200...225).contains(expected), "Reference video length is about 213 seconds")
        let player = try XCTUnwrap(PlayerController.shared)
        let previous = player.repeatMode
        defer {
            player.pause()
            while player.repeatMode != previous { player.cycleRepeat() }
        }
        while player.repeatMode != .off { player.cycleRepeat() }
        let diagnostics = PlaybackDiagnostics.shared
        let diagnosticsWereOn = diagnostics.enabled
        diagnostics.enabled = true
        defer { diagnostics.enabled = diagnosticsWereOn }
        let begin = ContinuousClock.now
        var lastIndex = -1
        var lastBuffering = false
        let song = Song(id: id, title: "Stream transition test", duration: 480)
        player.playSongs(Array(repeating: song, count: 4), startAt: 0)
        var verified = Set<Int>()
        for _ in 0..<900 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if let error = player.failure { return XCTFail(error.message) }
            if player.index != lastIndex || player.isBuffering != lastBuffering {
                lastIndex = player.index
                lastBuffering = player.isBuffering
                print("Timeline \(begin.duration(to: .now)): item #\(player.index + 1) buffering=\(player.isBuffering) position=\(player.position) stallRetries=\(diagnostics.stallRetries)")
            }
            guard !player.isBuffering, player.isPlaying, player.position > 0.5,
                  player.position < 30, player.duration > 30, player.duration < 480,
                  verified.insert(player.index).inserted else { continue }
            XCTAssertEqual(player.duration, expected, accuracy: 1)
            print("Streaming item #\(player.index + 1) at \(player.position) of \(player.duration), \(begin.duration(to: .now)) since start, stall retries \(diagnostics.stallRetries)")
            if player.index == 3 { break }
            player.seek(to: player.duration - 2)
        }
        XCTAssertEqual(verified, [0, 1, 2, 3])
    }
}
