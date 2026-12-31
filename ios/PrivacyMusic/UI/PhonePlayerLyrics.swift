import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Explicit timestamps win. Plain text stays distinguishable from synchronized lyrics.
struct PhoneLyrics {
    struct Word: Equatable {
        let text: String
        let start: Double
    }
    struct Line: Equatable {
        let text: String
        let start: Double?
        var end: Double? = nil
        /// Real word times (enhanced LRC); most sources have only line times.
        var words: [Word]? = nil
    }

    let lines: [Line]
    let textLines: [String]
    let hasWords: Bool
    let hasText: Bool
    let source: String
    private let fractions: [Double]

    init(lines: [Line], source: String) {
        self.lines = lines
        textLines = lines.map(\.text)
        hasWords = lines.contains { $0.words?.isEmpty == false }
        hasText = lines.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        self.source = source
        // Untimed verses use a bounded length weight so short refrains take less time.
        var total = 0.0
        let starts = lines.map { line in
            defer { total += Double(min(54, max(12, line.text.count))) }
            return total
        }
        fractions = starts.map { $0 / total }
    }

    var estimated: Bool { lines.first?.start == nil }

    static func load(_ id: String) async throws -> Self? {
        let next = try await YTMusic.shared.post("next", ["videoId": id, "isAudioOnly": true])
        guard let browseID = YTParser.lyricsBrowseId(next) else { return nil }
        try Task.checkCancellation()
        return parse(try await YTMusic.shared.post("browse", ["browseId": browseID]))
    }

    static func parse(_ response: JSONObj) -> Self? {
        let data = response.o("contents", "elementRenderer", "newElement", "type", "componentType",
                              "model", "timedLyricsModel", "lyricsData")
        let timed: [Line] = (data?.a("timedLyricsData") ?? []).compactMap { line in
            guard let text = line.s("lyricLine"), let range = line.o("cueRange") else { return nil }
            func seconds(_ key: String) -> Double? {
                let ms = range.s(key).flatMap(Double.init) ?? (range[key] as? NSNumber)?.doubleValue
                guard let ms, ms.isFinite, ms >= 0 else { return nil }
                return ms / 1000
            }
            guard let start = seconds("startTimeMilliseconds") else { return nil }
            let end = seconds("endTimeMilliseconds").flatMap { $0 > start ? $0 : nil }
            return Line(text: text, start: start, end: end)
        }
        if !timed.isEmpty {
            return Self(lines: sorted(timed), source: data?.s("sourceMessage") ?? "")
        }
        guard let plain = YTParser.lyrics(response) else { return nil }
        let rows = plain.text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !rows.isEmpty else { return nil }
        return Self(lines: stamped(rows) ?? rows.map { Line(text: $0, start: nil) }, source: plain.source)
    }

    /// LRC metadata and repeated timestamps should not turn an entire song into plain text.
    static func stamped(_ rows: [String]) -> [Line]? {
        var result: [Line] = []
        var offset = 0.0
        for row in rows {
            if row.hasPrefix("[offset:"), row.hasSuffix("]"),
               let ms = Int(row.dropFirst(8).dropLast()) {
                offset = Double(ms) / 1000
                continue
            }
            if row.hasSuffix("]"), row.dropFirst().first?.isLetter == true,
               row.firstMatch(#"^\[([a-zA-Z]+):.*\]$"#) != nil { continue }
            var remaining = row[...]
            var times: [Double] = []
            while remaining.first == "[", let end = remaining.firstIndex(of: "]") {
                let parts = remaining[..<end].dropFirst().split(separator: ":")
                guard parts.count == 2, let minutes = Int(parts[0]), (0...1440).contains(minutes),
                      let seconds = Double(parts[1]), (0..<60).contains(seconds) else { break }
                guard times.count < 64 else { return nil }
                times.append(Double(minutes) * 60 + seconds)
                remaining = remaining[remaining.index(after: end)...]
            }
            guard !times.isEmpty else { return nil }
            var text = remaining.trimmingCharacters(in: .whitespaces)
            var words: [Word]?
            if let parsed = enhanced(text) { (text, words) = parsed }
            guard result.count + times.count <= 10_000 else { return nil }
            if text.isEmpty {
                // Empty LRC cues delimit instrumental sections.
                if let last = result.indices.last, let start = result[last].start, let end = times.first, end > start {
                    result[last].end = end
                }
            } else {
                // Word times belong to one place in the song: a repeated line keeps them on its first use only.
                result += times.enumerated().map { Line(text: text, start: $0.element, words: $0.offset == 0 ? words : nil) }
            }
        }
        guard !result.isEmpty else { return nil }
        return sorted(result.map { row in
            Line(text: row.text, start: max(0, (row.start ?? 0) - offset), end: row.end.map { max(0, $0 - offset) },
                 words: row.words?.map { Word(text: $0.text, start: max(0, $0.start - offset)) })
        })
    }

    /// "<00:12.34>Hello <00:12.90>world": the clean line and the time of each word. Nil when there are no tags.
    static func enhanced(_ line: String) -> (String, [Word]?)? {
        guard line.contains("<") else { return nil }
        var words: [Word] = []
        var clean = ""
        var rest = line[...]
        var time: Double?
        func take(_ piece: Substring) {
            guard !piece.isEmpty else { return }
            clean += piece
            if let time { words.append(Word(text: String(piece), start: time)) }
        }
        var found = false
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let parts = rest[rest.index(after: open)..<close].split(separator: ":")
            guard parts.count == 2, let minutes = Int(parts[0]), (0...1440).contains(minutes),
                  let seconds = Double(parts[1]), (0..<60).contains(seconds) else { break }
            take(rest[..<open])
            found = true
            time = Double(minutes) * 60 + seconds
            rest = rest[rest.index(after: close)...]
        }
        guard found else { return nil }
        take(rest)
        let text = clean.split(separator: " ").joined(separator: " ")
        // Word lengths must add up to the line for the fill to match it.
        return (text, words.map(\.text).joined() == text ? words : nil)
    }

    private static func sorted(_ rows: [Line]) -> [Line] {
        rows.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
    }

    func time(_ index: Int, duration: Double) -> Double {
        guard lines.indices.contains(index) else { return duration }
        return lines[index].start ?? (duration * fractions[index])
    }

    func active(at position: Double, duration: Double) -> Int? {
        guard !estimated || duration > 0 else { return nil }
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if time(mid, duration: duration) <= position { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        if let end = lines[low - 1].end, position >= end { return nil }
        return low - 1
    }


    /// Text made for another recording: it runs past the end of this one, or starts absurdly late.
    func mismatch(duration: Double) -> Bool {
        guard duration > 0, let first = lines.first?.start, let last = lines.last?.start else { return false }
        return last > duration + 3 || (first > 60 && duration < 180)
    }

    func fraction(_ index: Int, at position: Double, duration: Double) -> Double {
        let line = lines[index]
        let start = time(index, duration: duration)
        let next = time(index + 1, duration: duration)
        // In a song with word times, a line without them was not heard surely: it lights whole, no guessed crawl.
        if line.words == nil && hasWords { return position >= start ? 1 : 0 }
        var end = min(next, line.end ?? next)
        if line.words == nil && !estimated { end = SungText.sungEnd(line.text, start: start, limit: end) }
        return SungText.fraction(line.text, timed: line.words, start: start, end: max(start + 0.1, end), at: position)
    }
}

/// The delay of an output (Bluetooth, AirPlay, car) that the person corrected, remembered for at most 8 outputs.
enum LyricRouteOffset {
    private static let key = "phone.lyricRouteOffset"
    private static var output: AVAudioSessionPortDescription? { AVAudioSession.sharedInstance().currentRoute.outputs.first }
    static var current: String { output?.portType.rawValue ?? "" }
    static var name: String { output?.portName ?? "" }
    static var external: Bool {
        guard let port = output?.portType else { return false }
        return port != .builtInSpeaker && port != .builtInReceiver
    }

    static func load(_ route: String, defaults: UserDefaults = .standard) -> Int {
        (defaults.dictionary(forKey: key) as? [String: Int])?[route] ?? 0
    }

    static func save(_ tenths: Int, for route: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
        all[route] = tenths == 0 ? nil : tenths
        while all.count > 8, let other = all.keys.sorted().first(where: { $0 != route }) { all[other] = nil }
        defaults.set(all, forKey: key)
    }
}

/// The lyrics shift set for a song is remembered (at most 300 songs, the oldest are dropped).
enum LyricOffsets {
    private struct Entry: Codable { let id: String; let tenths: Int }
    private static let key = "phone.lyricOffsets"
    static let limit = 300

    private static func all(_ defaults: UserDefaults) -> [Entry] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    static func load(_ id: String, defaults: UserDefaults = .standard) -> Int {
        all(defaults).first { $0.id == id }?.tenths ?? 0
    }

    static func save(_ tenths: Int, for id: String, defaults: UserDefaults = .standard) {
        var entries = all(defaults)
        guard entries.first(where: { $0.id == id })?.tenths ?? 0 != tenths else { return }
        entries.removeAll { $0.id == id }
        if tenths != 0 { entries.append(Entry(id: id, tenths: tenths)) }
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}

private extension View {
    /// A control of the offset strip is touched anywhere in its 44 pt and the strip's full height, not only on
    /// the thin glyph.
    func stripTarget() -> some View {
        frame(minWidth: PD.hit, minHeight: PD.hit, maxHeight: .infinity).contentShape(Rectangle())
    }
}

struct PhonePlayerLyrics: View {
    @EnvironmentObject private var player: PlayerController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("phone.lyrics.progressive") private var progressive = false
    @AppStorage("phone.lyrics.estimate") private var estimate = false
    @AppStorage(WordAlignQueue.enabledKey) private var wordAlign = false
    @AppStorage(Customize.lyricsSizeKey) private var lyricsSize = "m"
    @ObservedObject private var wordModel = WordModel.shared
    @State private var askMobile = false
    @State private var wordState = WordState.none
    /// Raised to look for the words once more, when the app comes back to the screen.
    @State private var wordRetry = 0
    @State private var showOffset = false
    var palette = PhonePalette()
    @State private var lyrics: PhoneLyrics?
    @State private var importing = false
    @State private var selectedFile: URL?
    /// Texts fetched since launch, in memory only.
    @MainActor private static var memory: [String: PhoneLyrics] = [:]
    /// Songs that answered «no text», so they are not asked again. Turning LRCLIB on asks once more.
    @MainActor private static var absent: Set<String> = []
    @State private var imported = false
    @State private var fileError = false
    @State private var confirmRemove = false
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var follow = true
    /// Whether the person has already answered about LRCLIB (here or in Settings).
    @State private var lrclibAnswered = UserDefaults.standard.object(forKey: "phone.lrclib") != nil
    @State private var active: Int?
    /// The line the list was last brought to; nil means the next one is reached without animation.
    @State private var shown: Int?
    @State private var placed = false
    @State private var routeTenths = 0
    @State private var translated: [Int: String] = [:]
    @Environment(\.scenePhase) private var scenePhase
    let clock: PlaybackClock
    @Binding var tenths: Int
    let track: Track

    /// How the search for this song's words is going: said in the text's menu, next to its switch.
    enum WordState: Equatable {
        case none, noFile, listening, hot, lowPower, noLineTimes, done, unheard, stopped

        var text: String? {
            switch self {
            case .none: return nil
            case .noFile: return T("Чекаю, поки пісня збережеться")
            case .listening: return T("Слухаю пісню…")
            case .hot: return T("Чекаю, поки телефон охолоне")
            case .lowPower: return T("Не працює в режимі енергозбереження")
            case .noLineTimes: return T("У цьому тексті немає часу рядків")
            case .done: return T("Слова розпізнано")
            case .unheard: return T("У цій пісні слова не розпізнано")
            case .stopped: return T("Розпізнавання перервано")
            }
        }
    }

    private struct WordRun: Equatable {
        let on: Bool
        let ready: Bool
        let retry: Int
    }

    /// Text read before is there on the first frame of the panel (F33.5).
    init(clock: PlaybackClock, tenths: Binding<Int>, track: Track) {
        self.clock = clock
        _tenths = tenths
        self.track = track
        _lyrics = State(initialValue: track.videoId.flatMap { Self.memory[Self.memoryKey($0)] })
    }

    /// The text of the recording that actually plays (an album clip is played as its audio).
    private static func memoryKey(_ listed: String) -> String {
        (AudioVersions.shared.known(listed) ?? listed) + (LRCLib.enabled ? "+lrclib" : "")
            + (WordLyricsSource.enabled ? "+words" : "")
    }

    private var offset: Double { Double(tenths + routeTenths) / 10 }
    private var mismatched: Bool { lyrics?.mismatch(duration: player.duration) == true }
    /// Word-timed text is filled by word unless the person chose otherwise.
    private var fills: Bool {
        if UserDefaults.standard.object(forKey: "phone.lyrics.progressive") != nil { return progressive }
        return lyrics?.hasWords == true && !mismatched
    }

    var body: some View {
        VStack(spacing: 8) {
            if askLRCLib { lrclibQuestion.transition(.phoneFade) }
            if let lyrics {
                lines(lyrics).id(imported).transition(.phoneFade)
                    .modifier(LyricsTranslating(trackID: track.id, lines: lyrics.textLines, translated: $translated))
            } else if loading {
                PhoneLoading(rows: 5, delay: 0.3, ink: 0.12).frame(maxHeight: .infinity).transition(.phoneFade)
            } else if failed {
                LoadError(message: T("Не вдалося завантажити текст")) { attempt += 1 }.transition(.phoneFade)
            } else {
                PhoneEmptyState(title: T("Тексту немає"), symbol: "text.quote",
                                message: T("Додайте файл із часовими мітками для цієї версії пісні.")) {
                    Button(T("Імпортувати LRC")) { importing = true }.phoneAction()
                }
                .transition(.phoneFade)
            }
        }
        // The full panel also while there is no text: the button appears in the same corner once there is.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(PM.standard, value: lyrics == nil)
        .animation(PM.standard, value: loading)
        .animation(PM.standard, value: askLRCLib)
        .overlay(alignment: .topTrailing) { if lyrics?.hasText == true { controls.id(track.id).transition(.phoneFade) } }
        .overlay(alignment: .bottom) { if showOffset && timed { offsetStrip } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [
            UTType(filenameExtension: "lrc") ?? .data, .plainText
        ]) { result in
            do { selectedFile = try result.get(); attempt += 1 } catch { fileError = true }
        }
        .alert(T("Не вдалося прочитати або зберегти текст"), isPresented: $fileError) {
            Button(T("Готово"), role: .cancel) {}
        } message: {
            Text(T("Виберіть LRC до 256 КБ із часовими мітками у форматі [00:15.20]."))
        }
        .confirmationDialog(T("Видалити імпортований текст цієї пісні?"), isPresented: $confirmRemove,
                            titleVisibility: .visible) {
            Button(T("Видалити"), role: .destructive) {
                do {
                    try FileManager.default.removeItem(at: PhonePlayerLRC(trackID: track.id).file)
                    lyrics = nil
                    imported = false
                    tenths = 0
                    attempt += 1
                } catch { fileError = true }
            }
        }
        .task(id: attempt) {
            await loadLyrics()
            await applyWordTimes()
        }
        .wordModelQuestion($askMobile, on: $wordAlign)
        // The switch works on the song that is open; while its text still loads, the task above goes on to the words.
        .task(id: WordRun(on: wordAlign, ready: wordModel.state == .ready, retry: wordRetry)) {
            guard wordAlign else {
                wordState = .none
                await WordAlignQueue.shared.cancelAll(why: "switch")
                return
            }
            if !loading { await applyWordTimes() }
        }
        .onAppear { routeTenths = LyricRouteOffset.load(LyricRouteOffset.current) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in routeTenths = LyricRouteOffset.load(LyricRouteOffset.current) }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            shown = nil
            // The work ends in the background, so it starts anew.
            if wordAlign, wordState == .stopped || wordState == .lowPower || wordModel.state == .failed { wordRetry += 1 }
        }
    }

    private var askLRCLib: Bool {
        !lrclibAnswered && !loading && !imported && !PhonePolicy.offline && track.videoId != nil && lyrics?.estimated != false
    }

    private var lrclibQuestion: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("Шукати синхронні тексти в LRCLIB? Сервіс отримує лише назву, виконавця й довжину пісні."))
                .font(.subheadline)
            HStack(spacing: 10) {
                Button(T("Так")) { answerLRCLib(true) }.buttonStyle(.pmPrimary)
                Button(T("Ні")) { answerLRCLib(false) }.buttonStyle(.pmSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).phoneGlass(radius: PD.cardRadius)
        // Leaves room for the text-size button in the corner.
        .padding(.top, 52)
    }

    private func answerLRCLib(_ yes: Bool) {
        UserDefaults.standard.set(yes, forKey: "phone.lrclib")
        lrclibAnswered = true
        if yes { attempt += 1 }
    }

    /// Whether there is any text for the song: what «Відкривати текст автоматично» asks before opening the panel.
    /// The answer stays in memory, so the panel does not ask the network again.
    @MainActor static func exists(_ track: Track, player: PlayerController) async -> Bool {
        if (try? await PhonePlayerLRC(trackID: track.id).load()) != nil { return true }
        guard !PhonePolicy.offline, let listed = track.videoId else { return false }
        let id = AudioVersions.shared.known(listed) ?? listed
        return (try? await online(track, listed: listed, id: id, player: player)) != nil
    }

    /// Word by word (Better Lyrics, NetEase; opt-in) → synced YouTube (same recording) → synced LRCLIB →
    /// plain YouTube → plain LRCLIB.
    @MainActor private static func online(_ track: Track, listed: String, id: String,
                                          player: PlayerController) async throws -> PhoneLyrics? {
        // Opening and closing the panel must not ask for the same text again (F3).
        let key = memoryKey(listed)
        if let hit = memory[key] { return hit }
        let none = key + (LRCLib.enabled ? "+lrclib" : "") + (WordLyricsSource.enabled ? "+words" : "")
        if absent.contains(none) { return nil }
        var youtube: PhoneLyrics?
        var youtubeError: Error?
        // Asked alongside YouTube, and only when the person turned it on.
        let askWords = WordLyricsSource.enabled && !PhonePolicy.offline
        let artists = (track.artists ?? []).map(\.name)
        let known = player.duration > 0 ? player.duration : LengthBook.shared.seconds(for: track)
        let title = track.title, album = track.album
        let singers = artists.isEmpty ? [track.displayArtist] : artists
        var byWord: Task<PhoneLyrics?, Never>?
        if askWords {
            byWord = Task {
                await WordLyricsSource.shared.lyrics(id: id, title: title, artists: singers, album: album,
                                                     duration: known)
            }
        }
        do { youtube = try await PhoneLyrics.load(id) } catch { youtubeError = error }
        var result = youtube
        // Synced text already in hand is not held back by a slow word service.
        var patience: Task<Void, Never>?
        if youtube?.estimated == false, let byWord {
            patience = Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !Task.isCancelled { byWord.cancel() }
            }
        }
        let asked = byWord
        let worded = await withTaskCancellationHandler {
            await asked?.value
        } onCancel: {
            asked?.cancel()
        }
        patience?.cancel()
        if let words = worded, words.hasWords, !words.mismatch(duration: player.duration) {
            result = words
        } else if youtube?.estimated != false, LRCLib.enabled, !Task.isCancelled {
            let length = player.duration > 0 ? player.duration : LengthBook.shared.seconds(for: track)
            let found = await LRCLib.shared.lyrics(id: id, title: track.title, artist: track.displayArtist,
                                                   album: track.album, duration: length)
            if let found, !found.estimated || youtube == nil { result = found }
        }
        if result == nil, let youtubeError { throw youtubeError }
        if !Task.isCancelled {
            if memory.count >= 60 { memory.removeAll() }
            memory[key] = result
            if absent.count >= 500 { absent.removeAll() }
            if result == nil { absent.insert(none) }
            Diag.log("lyrics", ["source": Self.sourceName(result),
                                "timing": result.map { $0.hasWords ? "words" : $0.estimated ? "none" : "lines" } ?? "none",
                                "mismatch": "\(result?.mismatch(duration: player.duration) == true)"])
        }
        return result
    }

    /// For the diagnostics report: the service, never the song.
    private static func sourceName(_ lyrics: PhoneLyrics?) -> String {
        switch lyrics?.source {
        case nil, "": return "none"
        case "LRCLIB": return "lrclib"
        case "Better Lyrics": return "betterlyrics"
        case "NetEase": return "netease"
        default: return "youtube"
        }
    }

    @MainActor private func loadLyrics() async {
        loading = true
        failed = false
        defer { if !Task.isCancelled { loading = false } }
        #if DEBUG
        // UI tests only: a timed text without the network.
        if ProcessInfo.processInfo.arguments.contains("-uiTestLyrics") {
            lyrics = PhoneLyrics(lines: (0..<20).map { PhoneLyrics.Line(text: "Рядок \($0)", start: Double($0) * 5) },
                                 source: "LRC")
            return
        }
        #endif
        let local = PhonePlayerLRC(trackID: track.id)
        if let selected = selectedFile {
            selectedFile = nil
            do {
                let song = try await local.store(from: selected)
                guard !Task.isCancelled else { return }
                lyrics = song
                imported = true
                follow = true
                tenths = 0
                return
            } catch {
                guard !Task.isCancelled else { return }
                fileError = true
                if lyrics != nil { return }
            }
        }
        do {
            if let saved = try await local.load() {
                guard !Task.isCancelled else { return }
                lyrics = saved
                imported = true
            } else if !Task.isCancelled, !PhonePolicy.offline, let listed = track.videoId {
                // The text of the recording that actually plays (an album clip is played as its audio).
                let id = AudioVersions.shared.known(listed) ?? listed
                let result = try await Self.online(track, listed: listed, id: id, player: player)
                if !Task.isCancelled { lyrics = result }
            }
        } catch { if !Task.isCancelled { failed = true } }
    }

    /// A text timed by line only gets its words from the saved song itself (on the phone, once per song). The
    /// highlighting just becomes more exact, so nothing is animated.
    @MainActor private func applyWordTimes() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestLyrics") { return }
        #endif
        guard !Task.isCancelled, let text = lyrics, let listed = track.videoId else { return }
        // The recording that plays (an album clip is played as its audio): the same one the text is for.
        let id = AudioVersions.shared.known(listed) ?? listed
        let why: String? = !UserDefaults.standard.bool(forKey: WordAlignQueue.enabledKey) ? "switchOff"
            : text.hasWords ? "hasWords"
            : text.estimated ? "noLineTimes"
            : text.mismatch(duration: player.duration) ? "mismatch"
            : ProcessInfo.processInfo.isLowPowerModeEnabled ? "lowPower" : nil
        if let why {
            wordState = why == "noLineTimes" ? .noLineTimes : why == "lowPower" ? .lowPower
                : why == "hasWords" && wordState == .done ? .done : .none
            await WordAlignQueue.shared.noteSkipped(id, why: why)
            return
        }
        // The switch is on, but its download was broken off: gone on with, not over mobile data. When the model is
        // here this is asked again.
        guard wordModel.state == .ready else {
            wordState = .none
            if !PhoneResources.shared.expensiveNetwork { wordModel.start() }
            return
        }
        // A streamed song may be saved a little later: looked for while its words are on the screen.
        var saved = OfflineAudio.file(id)
        while saved == nil {
            wordState = .noFile
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, wordAlign, player.current?.id == track.id else {
                await WordAlignQueue.shared.noteSkipped(id, why: "noFile")
                return
            }
            saved = OfflineAudio.file(id)
        }
        guard let file = saved else { return }
        let key = WordTimeStore.key(videoId: id, lines: text.lines)
        var times = WordTimeStore().times(for: key)
        if times == nil {
            let length = LengthBook.shared.seconds(for: track) ?? (player.duration > 0 ? player.duration : nil)
            // The queue waits by itself while the phone is hot; here it is only said.
            let watch = Task { @MainActor in
                while !Task.isCancelled {
                    wordState = WordAlignQueue.gate() == .wait("heat") ? .hot : .listening
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            times = await WordAlignQueue.shared.times(for: key, videoId: id, listed: listed, lines: text.lines,
                                                    file: file, expectedLength: length)
            watch.cancel()
        }
        guard !Task.isCancelled, wordAlign, player.current?.id == track.id else { return }
        guard let times else { wordState = .stopped; return }
        guard let lines = WordAlignMath.lines(text.lines, with: times.lines, ends: times.ends) else {
            wordState = .unheard
            return
        }
        wordState = .done
        let filled = PhoneLyrics(lines: lines, source: text.source)
        // Not under a line that is being sung: its fill would jump. The next line starts anew.
        let sung = filled.active(at: player.lyricPosition() - offset, duration: player.duration)
        while player.isPlaying, sung != nil,
              filled.active(at: player.lyricPosition() - offset, duration: player.duration) == sung {
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            guard player.current?.id == track.id else { return }
        }
        lyrics = filled
    }

    private var timed: Bool {
        guard let lyrics else { return false }
        return !lyrics.estimated || estimate
    }

    private var controls: some View {
        Menu {
            if lyrics?.estimated == true {
                Toggle(isOn: $estimate) {
                    Label(T("Приблизне підсвічування"), systemImage: "wand.and.stars")
                }
            }
            Picker(T("Точність підсвічування тексту"), selection: Binding(get: { fills }, set: { progressive = $0 })) {
                Label(T("Рядками"), systemImage: "text.alignleft").tag(false)
                Label(T("Поступово"), systemImage: "text.word.spacing").tag(true)
            }.disabled(!timed)
            Section {
                Toggle(isOn: WordSwitch.binding($wordAlign, asking: $askMobile)) {
                    Label(T("Розпізнавання слів"), systemImage: "waveform")
                }
            } header: {
                if let text = wordModel.text ?? (wordAlign ? wordState.text : nil) { Text(text) }
            }
            if timed {
                Button { withAnimation(PM.standard) { showOffset = true } } label: {
                    Label(T("Зсув тексту"), systemImage: "timer")
                }
            }
            Button { importing = true } label: {
                Label(T("Імпортувати LRC"), systemImage: "square.and.arrow.down")
            }
            if imported {
                Button(role: .destructive) { confirmRemove = true } label: {
                    Label(T("Видалити LRC"), systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "textformat.size").font(.headline).frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if tenths != 0 || mismatched { Circle().fill(palette.tint).frame(width: 8, height: 8).padding(6) } // optical: corner dot
                }
                .phoneGlass(radius: PD.cardRadius, interactive: true, backing: true)
        }
        .accessibilityLabel(T("Точність підсвічування тексту"))
        .padding(.trailing, 12).padding(.top, 4)
    }

    private var offsetStrip: some View {
        HStack(spacing: 0) {
            offsetControls
            Button { withAnimation(PM.standard) { showOffset = false } } label: {
                Image(systemName: "xmark").font(.footnote.bold()).stripTarget()
            }.accessibilityLabel(T("Закрити"))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 6)
        // The whole strip takes the touches: a miss fell through to the line under it and moved the song (IMG_1026).
        .contentShape(Rectangle())
        .onTapGesture {}
        .phoneGlass(radius: PD.cardRadius, backing: true).padding(.bottom, 8)
        .transition(reduceMotion ? .phoneFade : .move(edge: .bottom).combined(with: .opacity))
    }

    /// Headphones and speakers add their own delay: there the shift is remembered for the output, not the song.
    private var shift: Int { LyricRouteOffset.external ? routeTenths : tenths }
    private func setShift(_ value: Int) {
        let value = min(300, max(-300, value))
        if LyricRouteOffset.external {
            routeTenths = value
            LyricRouteOffset.save(value, for: LyricRouteOffset.current)
        } else {
            tenths = value
        }
    }

    private var offsetControls: some View {
        HStack(spacing: 0) {
            Button { setShift(shift - 1) } label: {
                Image(systemName: "minus").stripTarget()
            }.buttonRepeatBehavior(.enabled).accessibilityLabel(T("Текст раніше"))
            Button { setShift(0) } label: {
                VStack(spacing: 0) { // optical: rows keep their own 44-pt height
                    Text(T("{0} с", String(format: "%+.1f", Double(shift) / 10))).font(.body.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if LyricRouteOffset.external {
                        Text(LyricRouteOffset.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.stripTarget()
            }
            .accessibilityLabel(T("Зсув тексту"))
            .accessibilityValue(T("{0} с", String(format: "%+.1f", Double(shift) / 10)))
            .accessibilityHint(T("Скинути"))
            Button { setShift(shift + 1) } label: {
                Image(systemName: "plus").stripTarget()
            }.buttonRepeatBehavior(.enabled).accessibilityLabel(T("Текст пізніше"))
        }
    }

    private var lyricFont: Font {
        .system(lyricsSize == "s" ? .title2 : lyricsSize == "l" ? .largeTitle : .title, design: .default, weight: .bold)
    }

    private func lines(_ song: PhoneLyrics) -> some View {
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(song.lines.indices, id: \.self) { i in
                        if timed {
                            Button {
                                player.seek(to: max(0, song.time(i, duration: player.duration) + offset))
                                follow = true
                            } label: {
                                VStack(alignment: .leading, spacing: 4) { // optical: a line and its translation
                                Group {
                                    if i == active && fills {
                                        ProgressiveLine(clock: clock, player: player, text: song.lines[i].text, offset: offset) {
                                            song.fraction(i, at: $0, duration: player.duration)
                                        }
                                    } else {
                                        Text(verbatim: song.lines[i].text)
                                    }
                                }
                                    .font(lyricFont).multilineTextAlignment(.leading)
                                    .opacity(level(i))
                                    .scaleEffect(i == active ? 1 : 0.97, anchor: .leading)
                                    .animation(reduceMotion ? nil : PM.sheet, value: active)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    translation(i)
                                }
                                .contentShape(Rectangle())
                            }
                            .disabled(song.estimated && player.duration <= 0)
                            .id(i)
                        } else {
                            VStack(alignment: .leading, spacing: 4) { // optical: a line and its translation
                                Text(verbatim: song.lines[i].text).font(lyricFont)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                translation(i)
                            }
                        }
                    }
                    if !song.source.isEmpty { Text(song.source).font(.caption).foregroundStyle(.secondary) }
                    if !LRCLib.enabled && song.estimated && !PhonePolicy.offline && !askLRCLib {
                        Button(T("Синхронізовані тексти (LRCLIB)")) {
                            UserDefaults.standard.set(true, forKey: "phone.lrclib")
                            attempt += 1
                        }.font(.subheadline.bold()).buttonStyle(.pmSecondary)
                        Text(T("LRCLIB (тексти в такт): отримує назву, виконавця й тривалість пісні, текст якої ви відкриваєте."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.top, 52, for: .scrollContent)
            // The last lines can be scrolled out from under the offset strip.
            .contentMargins(.bottom, showOffset ? 88 : 0, for: .scrollContent)
            .background(LyricClock(clock: clock, player: player, song: song, offset: offset, duration: player.duration,
                                   enabled: timed, playing: player.isPlaying && !player.isBuffering, active: $active))
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .modifier(StopFollowingOnScroll(follow: $follow))
            .opacity(placed || !timed ? 1 : 0)
            .onAppear { placed = true }
            .onDisappear { shown = nil; placed = false }
            .onChange(of: active, initial: true) { _, index in
                guard follow, let index else { return }
                let glide = LyricsScrollPlan.decide(from: shown, to: index) == .animate && !reduceMotion
                shown = index
                var transaction = Transaction(animation: glide ? PM.sheet : nil)
                transaction.disablesAnimations = !glide
                withTransaction(transaction) {
                    proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.3))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    if timed && !follow {
                        Button {
                            follow = true
                            if let active { proxy.scrollTo(active, anchor: .center) }
                        } label: {
                            Image(systemName: "waveform").frame(width: 44, height: 44)
                                .background(.regularMaterial, in: Circle())
                        }.accessibilityLabel(T("Текст у такт музиці")).transition(.phoneFade)
                    }
                }
                .animation(PM.quick, value: follow)
            }
        }
    }

    /// Never highlighted: only the original follows the song.
    @ViewBuilder private func translation(_ index: Int) -> some View {
        if let text = translated[index] {
            Text(verbatim: text).font(.callout).foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The line being sung is bright, sung ones are half, coming ones are faint (LY7).
    private func level(_ index: Int) -> Double {
        guard let active else { return 0.35 }
        return index == active ? 1 : index < active ? 0.55 : 0.35
    }
}

/// Follows the playback clock for the lyrics without rebuilding the list on every tick: it reports only
/// a change of the active line, and switches exactly on time between the clock's ticks.
private struct LyricClock: View {
    @ObservedObject var clock: PlaybackClock
    let player: PlayerController
    let song: PhoneLyrics
    let offset: Double
    let duration: Double
    let enabled: Bool
    let playing: Bool
    @Binding var active: Int?

    /// What is heard now, in the lyrics' time.
    private var heard: Double { player.lyricPosition() - offset + Self.lead }
    /// The list starts moving a moment before the line is sung, so the eye gets there first.
    static let lead = 0.15

    private var current: Int? {
        // `clock.position` is read so that every tick of the clock recomputes this.
        _ = clock.position
        return enabled ? song.active(at: heard, duration: duration) : nil
    }

    var body: some View {
        Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: current, initial: true) { _, value in if active != value { active = value } }
            .task(id: "\(active ?? -1)|\(playing)|\(enabled)") {
                guard enabled, playing else { return }
                let next = (active ?? -1) + 1
                guard song.lines.indices.contains(next) else { return }
                let wait = song.time(next, duration: duration) - heard
                guard wait > 0, wait < 10 else { return }
                do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
                active = next
            }
    }
}

/// The active line filled as it is sung (the "progressive" setting). Only this one line follows the clock.
private struct ProgressiveLine: View {
    /// Redraws after a seek while paused.
    @ObservedObject var clock: PlaybackClock
    let player: PlayerController
    let text: String
    let offset: Double
    let fraction: (Double) -> Double
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlayerTransition.self) private var transition: PlayerTransition?
    var body: some View {
        if reduceMotion {
            Text(verbatim: text)
        } else {
            // Only this one line redraws; the rest of the list is still text.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: phase != .active || !player.isPlaying || player.isBuffering || transition?.shown == false)) { _ in
                filled(min(1, max(0, fraction(player.lyricPosition() - offset))))
            }
        }
    }

    @ViewBuilder private func filled(_ part: Double) -> some View {
        if #available(iOS 18.0, *) {
            // Row by row over a wrapped line, with a 12-point soft edge.
            Text(verbatim: text).textRenderer(LyricFill(part: part, characters: text.count))
        } else {
            Text(verbatim: text).opacity(0.35)
                .overlay(alignment: .topLeading) {
                    Text(verbatim: text).mask {
                        GeometryReader { proxy in
                            let end = CGFloat(part) * (proxy.size.width + LyricFillMetrics.edge)
                            HStack(spacing: 0) {
                                Rectangle().frame(width: max(0, end - LyricFillMetrics.edge))
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: min(end, LyricFillMetrics.edge))
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
        }
    }
}

private enum LyricFillMetrics {
    static let edge: CGFloat = 12
}

@available(iOS 18.0, *)
private struct LyricFill: TextRenderer {
    let part: Double
    let characters: Int

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for (line, lit) in zip(layout, ends(of: layout)) {
            var faint = context
            faint.opacity = 0.35
            faint.draw(line)
            if let lit {
                let box = line.typographicBounds.rect
                let end = min(lit, box.maxX + LyricFillMetrics.edge)
                var bright = context
                bright.clipToLayer { layer in
                    layer.fill(Path(box.insetBy(dx: -LyricFillMetrics.edge, dy: -LyricFillMetrics.edge / 2)),
                               with: .linearGradient(Gradient(colors: [.black, .clear]),
                                                     startPoint: CGPoint(x: end - LyricFillMetrics.edge, y: box.midY),
                                                     endPoint: CGPoint(x: end, y: box.midY)))
                }
                bright.draw(line)
            }
        }
    }

    /// Where the bright part of each row ends; nil: the row is still faint. By letters when there is a glyph for
    /// every character, otherwise (ligatures, emoji) by the share of the rows' widths.
    private func ends(of layout: Text.Layout) -> [CGFloat?] {
        let glyphs = layout.map { line in line.flatMap { run in run.map { $0.typographicBounds.rect } } }
        if glyphs.reduce(0, { $0 + $1.count }) == characters {
            return LyricFillMath.edge(lit: part * Double(characters),
                                      glyphWidths: glyphs.map { $0.map(\.width) },
                                      glyphMinX: glyphs.map { $0.map(\.minX) })
        }
        let widths = layout.map { $0.typographicBounds.rect.width }
        var left = CGFloat(part) * widths.reduce(0, +)
        return zip(layout, widths).map { line, width -> CGFloat? in
            defer { left -= width }
            return left > 0 ? line.typographicBounds.rect.minX + min(left, width + LyricFillMetrics.edge) : nil
        }
    }
}

enum LyricFillMath {
    /// `lit` glyphs of all rows are bright. Per row: nil = all faint, `.greatestFiniteMagnitude` = all bright, else
    /// the x where the bright part ends.
    static func edge(lit: Double, glyphWidths: [[CGFloat]], glyphMinX: [[CGFloat]]) -> [CGFloat?] {
        let index = Int(lit.rounded(.down))
        let share = CGFloat(lit - Double(index))
        var offset = 0
        return zip(glyphWidths, glyphMinX).map { widths, starts -> CGFloat? in
            defer { offset += widths.count }
            if index >= offset + widths.count { return .greatestFiniteMagnitude }
            guard index >= offset else { return nil }
            return starts[index - offset] + share * widths[index - offset]
        }
    }
}

/// Stops following the song when the person scrolls the lyrics themselves (not when the app scrolls them).
private struct StopFollowingOnScroll: ViewModifier {
    @Binding var follow: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in if phase == .interacting { follow = false } }
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 15).onChanged { _ in follow = false })
        }
    }
}
