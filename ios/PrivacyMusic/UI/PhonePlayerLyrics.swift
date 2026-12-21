import SwiftUI
import UniformTypeIdentifiers

/// Explicit timestamps win. Plain text stays distinguishable from synchronized lyrics.
struct PhoneLyrics {
    struct Line: Equatable {
        let text: String
        let start: Double?
        var end: Double? = nil
    }

    let lines: [Line]
    let source: String
    private let fractions: [Double]

    init(lines: [Line], source: String) {
        self.lines = lines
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
            let text = remaining.trimmingCharacters(in: .whitespaces)
            guard result.count + times.count <= 10_000 else { return nil }
            if text.isEmpty {
                // Empty LRC cues delimit instrumental sections.
                if let last = result.indices.last, let start = result[last].start, let end = times.first, end > start {
                    result[last].end = end
                }
            } else {
                result += times.map { Line(text: text, start: $0) }
            }
        }
        guard !result.isEmpty else { return nil }
        return sorted(result.map { row in
            Line(text: row.text, start: max(0, (row.start ?? 0) - offset), end: row.end.map { max(0, $0 - offset) })
        })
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

    func fraction(_ index: Int, at position: Double, duration: Double) -> Double {
        let start = time(index, duration: duration)
        let next = time(index + 1, duration: duration)
        let end = min(next, lines[index].end ?? next)
        let length = max(0.1, end - start)
        return min(1, max(0, (position - start) / length))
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

struct PhonePlayerLyrics: View {
    @EnvironmentObject private var player: PlayerController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("phone.lyrics.progressive") private var progressive = false
    @AppStorage("phone.lyrics.estimate") private var estimate = false
    @State private var showOffset = false
    var palette = PhonePalette()
    @State private var lyrics: PhoneLyrics?
    @State private var importing = false
    @State private var selectedFile: URL?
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
    let clock: PlaybackClock
    @Binding var tenths: Int
    let track: Track

    private var offset: Double { Double(tenths) / 10 }

    var body: some View {
        VStack(spacing: 8) {
            if askLRCLib { lrclibQuestion }
            if let lyrics {
                lines(lyrics).id(imported)
            } else if loading {
                ProgressView().frame(maxHeight: .infinity)
            } else if failed {
                LoadError(message: T("Не вдалося завантажити текст")) { attempt += 1 }
            } else {
                ContentUnavailableView {
                    Label(T("Тексту немає"), systemImage: "text.quote")
                } description: {
                    Text(phoneText("Додайте файл із часовими мітками для цієї версії пісні.", "Add a timestamped file for this version of the song."))
                } actions: {
                    Button(phoneText("Імпортувати LRC", "Import LRC")) { importing = true }.buttonStyle(.bordered)
                }
            }
        }
        .overlay(alignment: .topTrailing) { controls }
        .overlay(alignment: .bottom) { if showOffset && timed { offsetStrip } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [
            UTType(filenameExtension: "lrc") ?? .data, .plainText
        ]) { result in
            do { selectedFile = try result.get(); attempt += 1 } catch { fileError = true }
        }
        .alert(phoneText("Не вдалося прочитати або зберегти текст", "Could not read or save lyrics"), isPresented: $fileError) {
            Button(T("Готово"), role: .cancel) {}
        } message: {
            Text(phoneText("Виберіть LRC до 256 КБ із часовими мітками у форматі [00:15.20].", "Select an LRC file up to 256 KB with time tags like [00:15.20]."))
        }
        .confirmationDialog(phoneText("Видалити імпортований текст цієї пісні?", "Remove the imported lyrics for this song?"), isPresented: $confirmRemove,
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
        .task(id: attempt) { await loadLyrics() }
    }

    private var askLRCLib: Bool {
        !lrclibAnswered && !loading && !imported && !PhonePolicy.offline && track.videoId != nil && lyrics?.estimated != false
    }

    private var lrclibQuestion: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("Шукати синхронні тексти в LRCLIB? Сервіс отримує лише назву, виконавця й довжину пісні."))
                .font(.subheadline)
            HStack(spacing: 10) {
                Button(T("Так")) { answerLRCLib(true) }.buttonStyle(.borderedProminent)
                Button(T("Ні")) { answerLRCLib(false) }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).phoneGlass(radius: 22)
        // Leaves room for the text-size button in the corner.
        .padding(.top, 52)
    }

    private func answerLRCLib(_ yes: Bool) {
        UserDefaults.standard.set(yes, forKey: "phone.lrclib")
        lrclibAnswered = true
        if yes { attempt += 1 }
    }

    @MainActor private func loadLyrics() async {
        loading = true
        failed = false
        defer { if !Task.isCancelled { loading = false } }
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
            } else if !Task.isCancelled, !PhonePolicy.offline, let id = track.videoId {
                // Synced YouTube (same recording) → synced LRCLIB → plain YouTube → plain LRCLIB.
                var youtube: PhoneLyrics?
                var youtubeError: Error?
                do { youtube = try await PhoneLyrics.load(id) } catch { youtubeError = error }
                var result = youtube
                if youtube?.estimated != false, LRCLib.enabled, !Task.isCancelled {
                    let length = player.duration > 0 ? player.duration : track.duration
                    let found = await LRCLib.shared.lyrics(id: id, title: track.title, artist: track.displayArtist,
                                                           album: track.album, duration: length)
                    if let found, !found.estimated || youtube == nil { result = found }
                }
                if result == nil, let youtubeError { throw youtubeError }
                if !Task.isCancelled { lyrics = result }
            }
        } catch { if !Task.isCancelled { failed = true } }
    }

    private var timed: Bool {
        guard let lyrics else { return false }
        return !lyrics.estimated || estimate
    }

    private var controls: some View {
        Menu {
            if lyrics?.estimated == true {
                Toggle(phoneText("Приблизне підсвічування", "Estimated highlighting"), isOn: $estimate)
            }
            Picker(T("Точність підсвічування тексту"), selection: $progressive) {
                Text(T("Рядками")).tag(false)
                Text(T("Поступово")).tag(true)
            }.disabled(!timed)
            if timed {
                Button { withAnimation(.smooth(duration: 0.25)) { showOffset = true } } label: {
                    Label(T("Зсув тексту"), systemImage: "timer")
                }
            }
            Button { importing = true } label: {
                Label(phoneText("Імпортувати LRC", "Import LRC"), systemImage: "square.and.arrow.down")
            }
            if imported {
                Button(phoneText("Видалити LRC", "Remove LRC"), role: .destructive) { confirmRemove = true }
            }
        } label: {
            Image(systemName: "textformat.size").font(.headline).frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if tenths != 0 { Circle().fill(palette.tint).frame(width: 8, height: 8).padding(6) }
                }
                .phoneGlass(radius: 22, interactive: true)
        }
        .accessibilityLabel(T("Точність підсвічування тексту"))
        .padding(.trailing, 12).padding(.top, 4)
    }

    private var offsetStrip: some View {
        HStack(spacing: 0) {
            offsetControls
            Button { withAnimation(.smooth(duration: 0.25)) { showOffset = false } } label: {
                Image(systemName: "xmark").font(.footnote.bold()).frame(width: 44, height: 44)
            }.accessibilityLabel(T("Закрити"))
        }
        .padding(.horizontal, 6).phoneGlass(radius: 22).padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var offsetControls: some View {
        HStack(spacing: 0) {
            Button { tenths = max(-300, tenths - 1) } label: {
                Image(systemName: "minus").frame(width: 44, height: 44)
            }.buttonRepeatBehavior(.enabled).accessibilityLabel(T("Текст раніше"))
            Button { tenths = 0 } label: {
                Text(String(format: "%+.1f с", offset)).font(.body.monospacedDigit()).frame(minHeight: 44)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .accessibilityLabel(T("Зсув тексту"))
            .accessibilityValue(String(format: "%+.1f с", offset))
            .accessibilityHint(T("Скинути"))
            Button { tenths = min(300, tenths + 1) } label: {
                Image(systemName: "plus").frame(width: 44, height: 44)
            }.buttonRepeatBehavior(.enabled).accessibilityLabel(T("Текст пізніше"))
        }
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
                                Group {
                                    if i == active && progressive {
                                        ProgressiveLine(clock: clock, text: song.lines[i].text, offset: offset + player.outputLatency) {
                                            song.fraction(i, at: $0, duration: player.duration)
                                        }
                                    } else {
                                        lyric(song, i, active: i == active)
                                    }
                                }
                                    .font(.system(.title, design: .default, weight: .bold)).multilineTextAlignment(.leading)
                                    .scaleEffect(i == active ? 1 : 0.97, anchor: .leading)
                                    .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: active)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .disabled(song.estimated && player.duration <= 0)
                            .id(i)
                        } else {
                            Text(verbatim: song.lines[i].text).font(.system(.title, design: .default, weight: .bold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !song.source.isEmpty { Text(song.source).font(.caption).foregroundStyle(.secondary) }
                    if !LRCLib.enabled && song.estimated && !PhonePolicy.offline && !askLRCLib {
                        Button(T("Синхронізовані тексти (LRCLIB)")) {
                            UserDefaults.standard.set(true, forKey: "phone.lrclib")
                            attempt += 1
                        }.font(.subheadline.bold()).buttonStyle(.bordered)
                        Text(T("LRCLIB (тексти в такт): отримує назву, виконавця й тривалість пісні, текст якої ви відкриваєте."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.top, 52, for: .scrollContent)
            .background(LyricClock(clock: clock, player: player, song: song, offset: offset, duration: player.duration,
                                   enabled: timed, playing: player.isPlaying && !player.isBuffering, active: $active))
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .modifier(StopFollowingOnScroll(follow: $follow))
            .onChange(of: active, initial: true) { _, index in
                guard follow, let index else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
                    proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.3))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if timed && !follow {
                    Button {
                        follow = true
                        if let active { proxy.scrollTo(active, anchor: .center) }
                    } label: {
                        Image(systemName: "waveform").frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }.accessibilityLabel(T("Текст у такт музиці"))
                }
            }
        }
    }

    private func lyric(_ song: PhoneLyrics, _ index: Int, active: Bool) -> Text {
        let text = song.lines[index].text
        if !active { return Text(verbatim: text).foregroundColor(.primary.opacity(0.35)) }
        return Text(verbatim: text)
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
    private var heard: Double { player.preciseTime - offset - player.outputLatency }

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
    @ObservedObject var clock: PlaybackClock
    let text: String
    let offset: Double
    let fraction: (Double) -> Double
    var body: some View {
        let f = min(1, max(0, fraction(clock.position - offset)))
        let split = text.index(text.startIndex, offsetBy: Int(f * Double(text.count)))
        return Text(verbatim: String(text[..<split])) + Text(verbatim: String(text[split...])).foregroundColor(.secondary)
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
