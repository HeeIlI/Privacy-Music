#if DEBUG
import AVFoundation
import SwiftUI
import UIKit

/// The editor or the panel alone, with the synthetic pair.
struct UITestMix: View {
    let player: PlayerController

    var body: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("-uiTestMixEditor"), let summary = MixFixture.summary() {
                MixEditor(summary: summary, leaving: Track.testTone)
            } else {
                // A real sheet: the panel is as tall as what it holds, and the frames show that.
                Color.clear.sheet(isPresented: .constant(true)) { MixSheet().phoneSheet() }
            }
        }
        .environmentObject(player)
        .onAppear {
            let summary = MixFixture.summary()
            // Two songs: the panel shows a coming pair only while there is one.
            player.play([Track.testTone] + (summary.map { [$0.next] } ?? []), startAt: 0)
            player.pause()
            // `-uiTestMixNoPlan`: the pair as it is before anything has been planned for it.
            if let summary, !ProcessInfo.processInfo.arguments.contains("-uiTestMixNoPlan") { player.showTestMix(summary) }
            // `-uiTestMixWhy mobileBlocked`: the state that says why the mix will not be heard.
            let arguments = ProcessInfo.processInfo.arguments
            if let flag = arguments.firstIndex(of: "-uiTestMixWhy"), flag + 1 < arguments.count,
               let why = MixWhy(rawValue: arguments[flag + 1]) {
                // Loading the pair clears the reason, at a moment of its own: said again for a while.
                Task { @MainActor in
                    for _ in 0..<20 {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        player.showTestWhy(why)
                    }
                }
            }
        }
    }
}

/// Simulator only: a planned transition between two synthetic songs, so the mix screens can be photographed.
enum MixFixture {
    /// `-uiTestMixForget`: what an earlier test saved for the pair is dropped, once a launch.
    private static let forgotten: Void = {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestMixForget") else { return }
        MixOverrides.shared["uitest", in: nil] = MixOverride()
    }()

    static func summary() -> MixSummary? {
        _ = forgotten
        guard let aFile = tone("mix-a.caf", seed: 1), let bFile = tone("mix-b.caf", seed: 2) else { return nil }
        let a = map(), b = map()
        guard let plan = MixPlanner.plan(a: a, b: b) else { return nil }
        var next = Track.testTone
        next.id = "bundled:test-tone-2"
        next.title = "Starlight"
        return MixSummary(plan: plan, from: a.bpm, to: b.bpm, next: next, automatic: plan, a: a, b: b,
                          aFile: aFile, bFile: bFile, pair: "uitest")
    }

    /// `-uiTestMixFacts`: maps for the first two seeded songs, so that their rows have a tempo and a key.
    static func seedMaps() {
        var seeded = map()
        seeded.bpm = 122
        seeded.key = 21
        for id in ["uiseed0", "uiseed1"] { TrackMapStore().save(seeded, for: id) }
    }

    private static func map() -> TrackMap {
        let bar = 2.0
        var bars: [TrackMap.Bar] = [], sections: [TrackMap.Section] = []
        for (kind, count) in [(TrackMap.Section.Kind.intro, 8), (.body, 8), (.chorus, 8), (.outro, 8)] {
            sections.append(.init(firstBar: bars.count, barCount: count, kind: kind))
            for _ in 0..<count {
                bars.append(.init(start: Double(bars.count) * bar, energy: kind == .chorus ? -8 : -14, bass: -18, vocal: 0))
            }
        }
        let end = Double(bars.count) * bar
        return TrackMap(duration: end, firstSound: 0, lastSound: end, beats: (0..<(bars.count * 4)).map { Double($0) * bar / 4 },
                        downbeatPhase: 0, bpm: 120, beatConfidence: 0.9, downbeatConfidence: 0.9,
                        phraseStarts: Array(stride(from: 0, to: bars.count, by: 4)), sections: sections, bars: bars,
                        loudness: -12, key: 0, vocalsKnown: true, endsWithFade: false)
    }

    /// 64 s of beats at 120 with something in all three bands, so that the waves show their layers.
    private static func tone(_ name: String, seed: UInt32) -> URL? {
        let rate = 22050.0, frames = Int(rate * 64)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        var random = seed
        var smooth: Float = 0
        for i in 0..<frames {
            let time = Double(i) / rate
            let beat = time.truncatingRemainder(dividingBy: 0.5)
            let envelope = beat < 0.01 ? beat / 0.01 : exp(-(beat - 0.01) / 0.2)
            let swell = 0.7 + 0.3 * sin(time * 1.7) * sin(time * 0.31)
            random = random &* 1_664_525 &+ 1_013_904_223
            let noise = Float(random >> 8) / Float(1 << 23) - 1
            smooth += 0.5 * (noise - smooth)
            let tones = 0.5 * sin(2 * .pi * 110 * time) + 0.3 * sin(2 * .pi * 1000 * time)
            data[0][i] = (Float(tones) + 0.15 * (noise - smooth)) * Float(envelope * swell)
        }
        try? FileManager.default.removeItem(at: url)
        do {
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        } catch { return nil }
        return url
    }
}

/// Where each tapped item is in its song against the host clock, read off the main thread: a busy main thread must
/// not be measured as silence. A CMTimebase may be read from any thread, and follows stalls and pauses.
private final class SoundClock: @unchecked Sendable {
    private let lock = NSLock()
    private var bases: [ObjectIdentifier: CMTimebase] = [:]
    private var samples: [ObjectIdentifier: [(at: Double, host: Double)]] = [:]
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "soundclock", qos: .userInteractive))

    init() {
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.read() }
        timer.resume()
    }

    /// nil: silenced, and no longer counted as heard.
    func follow(_ id: ObjectIdentifier, _ base: CMTimebase?) {
        lock.lock()
        defer { lock.unlock() }
        bases[id] = base
    }

    private func read() {
        lock.lock()
        defer { lock.unlock() }
        for (id, base) in bases where CMTimebaseGetRate(base) > 0 {
            let at = CMTimebaseGetTime(base).seconds
            if at.isFinite, at > 0 { samples[id, default: []].append((at, CACurrentMediaTime())) }
        }
    }

    func stop() -> [ObjectIdentifier: [(at: Double, host: Double)]] {
        timer.cancel()
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
}

/// `-uiTestSoundTrace <scenario>`: two local songs played over a transition, and what was heard of them measured
/// from the taps and the players. The result is shown as "gap=0.012 oldAfter=0.000 ok=YES".
@MainActor
final class SoundTraceFixture {
    private static var running: SoundTraceFixture?

    static func startIfAsked(_ player: PlayerController) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-uiTestSoundTrace"), flag + 1 < arguments.count else { return }
        let fixture = SoundTraceFixture(player: player, scenario: arguments[flag + 1])
        running = fixture
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            fixture.start()
        }
    }

    private static let ids = ["traceAAAAAA", "traceBBBBBB"]
    private static let clipID = "traceCLIPBB"
    private let player: PlayerController
    private let scenario: String
    private var manual: Bool { scenario == "manualNext" || scenario == "swipe" }
    /// `mixNext`, `mixPause`, `mixOff`, `mixPrefer`: that is done in the middle of a mix, and then who is still
    /// heard counted.
    private var interrupts: Bool { ["mixNext", "mixPause", "mixOff", "mixPrefer"].contains(scenario) }
    private var both: Double?
    private var acted: Double?
    private var actedPosition = 0.0
    /// For a red run: when the first song was heard at all, and how long two were heard at most.
    private var firstHeard: Double?
    private var longestBoth = 0.0
    private var strayHeard = false // someone but the queue's own player, after the action
    private var after: Set<ObjectIdentifier> = []
    private var timer: Timer?
    private var sampled: Double?
    private var waiting: [ObjectIdentifier: String] = [:]
    private var began = CACurrentMediaTime()
    /// Song time against host time of each tapped item, while it was heard.
    private let clock = SoundClock()
    private var seen: Set<ObjectIdentifier> = []
    private var stopped: [ObjectIdentifier: Double] = [:]
    private var watched: [ObjectIdentifier: [NSKeyValueObservation]] = [:]
    private var playing: [ObjectIdentifier: ObjectIdentifier] = [:]
    private var changed: Double?
    private var window: UIWindow?
    private var mashup: MashupTrace?

    private init(player: PlayerController, scenario: String) {
        self.player = player
        self.scenario = scenario
    }

    private func start() {
        let defaults = UserDefaults.standard
        // `mixOff` too: what follows the switch is then only the song itself, not the slider's own overlap near its end.
        defaults.set(["slider0", "mixOff"].contains(scenario) ? 0.0 : 3.0, forKey: "phone.transition")
        defaults.set(scenario == "noTap" || scenario == "slider0", forKey: "phone.debug.noTap")
        if scenario.hasPrefix("chain") { return startChain(skipping: scenario == "chainSkip") }
        if scenario == "mashup" {
            defaults.removeObject(forKey: MixSettings.preferredKey)
            let trace = MashupTrace(player: player) { [weak self] in self?.show($0) }
            mashup = trace
            return trace.start()
        }
        let album = scenario.hasPrefix("album")
        let padded = scenario == "albumPadded"
        var tracks: [Track] = []
        // «Наступна» after the hand-over needs a song to go to.
        let ids = interrupts ? Self.ids + ["traceCCCCCC"] : Self.ids
        if scenario == "mixOff" { defaults.set(true, forKey: MixSettings.onKey) }
        for (i, pitch) in [440.0, 660.0, 880.0].prefix(ids.count).enumerated() {
            guard write(ids[i], pitch: pitch, lead: padded && i == 1 ? 0.4 : 0,
                        tail: padded && i == 0 ? 0.6 : 0) else { return show("ok=NO file") }
            var track = Track(id: "yt:" + ids[i], title: ["Trace A", "Trace B", "Trace C"][i], artist: "Privacy Music",
                              album: album ? "Trace" : nil, duration: nil, fileName: "", hasCover: false,
                              addedAt: Date(timeIntervalSince1970: 0))
            track.videoId = ids[i]
            if album { track.albumID = "test-album" }
            // `clip`: the coming row is a clip, and only its paired album audio is on the phone.
            if scenario == "clip", i == 1 {
                track.videoId = Self.clipID
                track.videoType = "MUSIC_VIDEO_TYPE_OMV"
                track.album = "Trace"
                AudioVersions.shared.remember(clip: Self.clipID, audio: ids[i])
            }
            tracks.append(track)
        }
        if album { AlbumBook.shared.learnOrder(albumID: "test-album", ids: Self.ids) }
        SoundTrace.shared.enabled = true
        began = CACurrentMediaTime()
        player.play(tracks, startAt: 0)
        // Near enough the end for a short test, early enough for the next song to be buffered first.
        if !manual {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self.player.seek(to: 15)
            }
        }
        let timer = Timer(timeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Four songs that have to follow one another to the last one by themselves (build 1375 fell silent 18 s
    /// before an end). Each is moved near its end once; `skipping` first presses Next twice in a row.
    private func startChain(skipping: Bool) {
        let ids = ["chainAAAAAA", "chainBBBBBB", "chainCCCCCC", "chainDDDDDD"]
        var tracks: [Track] = []
        for (i, id) in ids.enumerated() {
            guard write(id, pitch: 330 + 110 * Double(i), lead: 0, tail: 0) else { return show("ok=NO file") }
            var track = Track(id: "yt:" + id, title: "Chain \(i + 1)", artist: "Privacy Music", album: nil,
                              duration: nil, fileName: "", hasCover: false, addedAt: Date(timeIntervalSince1970: 0))
            track.videoId = id
            tracks.append(track)
        }
        player.play(tracks, startAt: 0)
        let last = ids.count - 1
        Task { @MainActor in
            var skipped = !skipping, moved = -1
            let begun = CACurrentMediaTime()
            while CACurrentMediaTime() - begun < 110 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let index = player.index
                guard player.isPlaying, player.position > 2 else { continue }
                if !skipped {
                    skipped = true
                    player.next()
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    player.next()
                } else if index == last, player.position > 4 {
                    return show("ok=YES index=\(index) mix=\(MixSettings.on ? 1 : 0)")
                } else if index < last, moved != index, player.position < 20 {
                    moved = index
                    player.seek(to: 28)
                }
            }
            show(String(format: "ok=NO index=%d position=%.1f length=%.1f playing=%d mix=%d", player.index,
                        player.position, player.duration, player.isPlaying ? 1 : 0, MixSettings.on ? 1 : 0))
        }
    }

    /// 40 s of noise and a tone, loud from the first sample to the last, but for the silence asked for.
    private func write(_ id: String, pitch: Double, lead: Double, tail: Double) -> Bool {
        let rate = 44100.0, seconds = 40.0
        guard let url = AheadCache.file(id),
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * seconds)),
              let data = buffer.floatChannelData else { return false }
        buffer.frameLength = AVAudioFrameCount(rate * seconds)
        var noise: Float = 0
        var random = SystemRandomNumberGenerator()
        for i in 0..<Int(buffer.frameLength) {
            let time = Double(i) / rate
            noise = noise * 0.9 + Float.random(in: -0.1...0.1, using: &random)
            let quiet = time < lead || time > seconds - tail
            data[0][i] = quiet ? 0 : Float(0.2 * sin(2 * .pi * pitch * time)) + noise * 0.3
        }
        try? FileManager.default.createDirectory(at: AheadCache.directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        // Lossless: no encoder delay to be taken for silence.
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate,
                                       AVNumberOfChannelsKey: 1]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            // A skip has to find its song still playing, however late it comes.
            for _ in 0..<(manual ? 8 : 1) { try file.write(from: buffer) }
        } catch { return false }
        return true
    }

    private func act() {
        switch scenario {
        case "mixNext": player.next()
        case "mixPause": player.pause()
        case "mixPrefer":
            UserDefaults.standard.set(MixStyle.echo.rawValue, forKey: MixSettings.preferredKey)
            player.mixPreferenceChanged()
        default:
            UserDefaults.standard.set(false, forKey: MixSettings.onKey)
            player.mixChanged()
        }
    }

    /// Who is heard: playing and not silenced. A second after the action there is one player at most, the queue's.
    private func interrupt(_ now: Double) {
        let heard = player.tracedPlayers.filter {
            $0.timeControlStatus == .playing && $0.rate > 0 && $0.volume > 0 && !$0.isMuted
        }
        if firstHeard == nil, !heard.isEmpty { firstHeard = now - began }
        if let acted {
            // A new preferred transition is not for the one being heard: both songs go on right after it.
            if scenario == "mixPrefer" {
                guard now - acted >= 0.5 else { return }
                UserDefaults.standard.removeObject(forKey: MixSettings.preferredKey)
                return report("ok=YES audible=\(heard.count) main=1")
            }
            if now - acted >= 2 {
                after.formUnion(heard.map(ObjectIdentifier.init))
                // Asked at this very moment: on a busy simulator the queue may move on before the report.
                let main = player.tracedPlayers.first
                if heard.contains(where: { $0 !== main }) { strayHeard = true }
            }
            guard now - acted >= 3 else { return }
            let only = !strayHeard
            var text = "ok=YES audible=\(after.count) main=\(only ? 1 : 0)"
            // More than one: says where the songs were, so that a red run names its cause.
            if after.count > 1 || !only {
                text += String(format: " actedAt=%.1f at=%.1f index=%d step=%@", actedPosition, player.position,
                               player.index, player.debugLastStep)
                text += SoundTraceFixture.path(since: began)
            }
            report(text)
        } else if heard.count < 2 {
            both = nil
            // Says why no mix began, so that a red run names its cause (MixWhy and the player's last step).
            if now - began > 60 {
                var text = "ok=NO noOverlap why=\(player.mixWhy?.rawValue ?? "none") step=\(player.debugLastStep)"
                text += " mix=\(MixSettings.on ? 1 : 0) working=\(MixSettings.working ? 1 : 0)"
                text += String(format: " firstSound=%.1f longest=%.1f index=%d at=%.1f", firstHeard ?? -1, longestBoth,
                               player.index, player.position)
                report(text + SoundTraceFixture.path(since: began))
            }
        } else {
            let since = both ?? now
            both = since
            longestBoth = max(longestBoth, now - since)
            // The coming player counts as playing from the moment it is scheduled, `lead` before its sound.
            if now - since >= MixSettings.lead + 1.5 {
                acted = now
                actedPosition = player.position
                act()
            }
        }
    }

    /// What the player did, for a red run: every step and stall with its second.
    static func path(since began: Double) -> String {
        " PATH " + SoundTrace.shared.marks().map { $0.name + String(format: "@%.1f", $0.host - began) }
            .joined(separator: " ")
    }

    private func report(_ text: String) {
        timer?.invalidate()
        _ = clock.stop()
        SoundTrace.shared.enabled = false
        if scenario == "mixOff" { UserDefaults.standard.set(false, forKey: MixSettings.onKey) }
        show(text)
    }

    private func sample() {
        let now = CACurrentMediaTime()
        if let sampled, now - sampled > 0.2 { SoundTrace.shared.mark(String(format: "main.blocked(%.2f)", now - sampled)) }
        sampled = now
        if interrupts { return interrupt(now) }
        for (id, album) in SoundTrace.shared.albumRuns() { clock.follow(id, album.timebase) }
        for candidate in player.tracedPlayers {
            let reason = candidate.timeControlStatus == .waitingToPlayAtSpecifiedRate && candidate.rate > 0
                ? candidate.reasonForWaitingToPlay?.rawValue : nil
            if waiting[ObjectIdentifier(candidate)] != reason {
                waiting[ObjectIdentifier(candidate)] = reason
                SoundTrace.shared.mark(reason.map { "waiting(\($0))" } ?? "waiting.end")
            }
            guard let item = candidate.currentItem, let tap = Equalizer.shared.tap(for: item) else { continue }
            let id = ObjectIdentifier(tap.mix), owner = ObjectIdentifier(candidate)
            playing[owner] = id
            watch(candidate, owner: owner)
            // Followed before it starts, so that its start is measured even if this thread is busy then.
            guard candidate.volume > 0, !candidate.isMuted else { continue }
            clock.follow(id, item.timebase)
            if candidate.timeControlStatus == .playing {
                seen.insert(id)
                stopped[id] = nil
            }
        }
        if changed == nil, [Self.ids[1], Self.clipID].contains(player.current?.videoId) { changed = now }
        if manual, let gesture = SoundTrace.shared.host(of: "gesture") {
            if now - gesture >= 3 { finish(from: gesture - 0.5, to: gesture + 2.5, gesture: gesture) }
        } else if !manual, let changed, now - changed >= 3 {
            finish(from: changed - 3, to: changed + 2.5, gesture: nil)
        } else if manual {
            // XCUITest may get to the gesture minutes late: without it there is nothing to measure.
            if now - began > 240, SoundTrace.shared.host(of: "gesture") == nil { report("ok=NO noGesture") }
        } else if now - began > 50 {
            finish(from: now - 10, to: now - 0.5, gesture: nil)
        }
    }

    /// A pause or a volume of nothing ends what is heard at that very moment, whatever the timer sees.
    private func watch(_ candidate: AVPlayer, owner: ObjectIdentifier) {
        guard watched[owner] == nil else { return }
        let silenced: (AVPlayer) -> Void = { [weak self] changed in
            let now = CACurrentMediaTime()
            guard Thread.isMainThread, changed.rate == 0 || changed.volume == 0 else { return }
            MainActor.assumeIsolated {
                guard let self, let id = self.playing[owner], self.seen.contains(id) else { return }
                // A pause needs nothing: the reader skips a timebase that stands.
                if changed.volume == 0 { self.clock.follow(id, nil) }
                if self.stopped[id] == nil { self.stopped[id] = now }
            }
        }
        watched[owner] = [candidate.observe(\.rate) { player, _ in silenced(player) },
                          candidate.observe(\.volume) { player, _ in silenced(player) }]
    }

    /// When a moment of the song was heard, between the samples around it: the simulator may play slower than the
    /// clock, so one offset for a whole song puts holes where there are none.
    private static func host(of at: Double, _ samples: [(at: Double, host: Double)]) -> Double {
        guard let i = samples.firstIndex(where: { $0.at >= at }) else {
            let last = samples[samples.count - 1]
            return last.host + (at - last.at)
        }
        if i == 0 { return samples[0].host - (samples[0].at - at) }
        let a = samples[i - 1], b = samples[i]
        return a.host + (b.host - a.host) * (at - a.at) / max(b.at - a.at, 1e-6)
    }

    /// The first song's seconds played per second of the clock over the last ten of its own samples before the
    /// names changed: it may end well before they do.
    private static func rate(_ all: [(at: Double, host: Double)], before moment: Double) -> Double {
        let before = all.filter { $0.host <= moment }
        guard let last = before.map(\.host).max() else { return .nan }
        let samples = before.filter { $0.host >= last - 10 }
        guard let start = samples.first, let end = samples.last, end.host - start.host > 1 else { return .nan }
        return (end.at - start.at) / (end.host - start.host)
    }

    private func finish(from given: Double, to: Double, gesture: Double?) {
        timer?.invalidate()
        SoundTrace.shared.enabled = false
        let all = clock.stop()
        let albums = SoundTrace.shared.albumRuns()
        // A record that went to the renderer has no taps: it is measured by what the renderer was handed.
        if let run = albums.first(where: { $0.value.joint != nil }) {
            return finishAlbum(run.value, clock: all[run.key] ?? [])
        }
        let followed = all.filter { albums[$0.key] == nil }
        // The songs in the order they were first heard.
        let order = followed.keys.sorted { followed[$0]![0].host < followed[$1]![0].host }
        let first = order.first.flatMap { followed[$0] } ?? []
        // Without a gesture the window opens where the first song passes its 26th second.
        let from = gesture == nil ? first.first(where: { $0.at >= 26 })?.host ?? given : given
        var heard: [(Double, Double)] = []
        var old = 0.0
        var spans: [ObjectIdentifier: [(Double, Double)]] = [:]
        let sorted = followed.mapValues { $0.sorted { $0.at < $1.at } }
        for block in SoundTrace.shared.snapshot() where block.db > -50 {
            guard let samples = sorted[block.item], let played = followed[block.item]?.last?.host else { continue }
            // A pause that playing followed (a seek) ended nothing.
            let silenced = stopped[block.item].flatMap { $0 > played - 0.05 ? $0 : nil }
            let start = Self.host(of: block.at, samples)
            let end = min(Self.host(of: block.at + block.seconds, samples), silenced ?? played + 0.02)
            guard end > start else { continue }
            heard.append((start, end))
            spans[block.item, default: []].append((start, end))
            if let gesture, block.item == order.first { old = max(old, end - gesture) }
        }
        let gap = SoundTrace.longestSilence(heard, from: from, to: to)
        let ok = order.count >= 2
        NSLog("SOUNDTRACE %@ gap=%.3f oldAfter=%.3f songs=%d", scenario, gap, old, order.count)
        // When each song was heard, in seconds of the window: says where a hole lies and whose it is.
        let when = order.enumerated().map { number, id -> String in
            var joined: [(Double, Double)] = []
            for span in (spans[id] ?? []).sorted(by: { $0.0 < $1.0 }) {
                if let last = joined.last, span.0 - last.1 < 0.03 {
                    joined[joined.count - 1].1 = max(last.1, span.1)
                } else {
                    joined.append(span)
                }
            }
            let shown = joined.filter { $0.1 > from && $0.0 < to }
                .map { String(format: "%.2f~%.2f", $0.0 - from, $0.1 - from) }
            return "s\(number)=" + shown.joined(separator: ",")
        }.joined(separator: " ")
        // The coming song alone around the moment the queue moves to it: a hole in it is heard as a stumble even
        // where the old song covers it, so `gap` does not see it.
        let loads = ["load(mix)", "load(mix4)", "load(gapless)", "load(next)"]
        var coming = Double.nan
        var kicks = -1
        if let moved = SoundTrace.shared.marks().first(where: { loads.contains($0.name) })?.host {
            if order.count >= 2, let own = spans[order[1]], let begins = own.map({ $0.0 }).min() {
                coming = SoundTrace.longestSilence(own, from: max(moved - 1, begins), to: moved + 1)
            }
            kicks = SoundTrace.shared.marks()
                .filter { $0.name.hasPrefix("kick") && $0.host >= moved && $0.host <= moved + 1 }.count
        }
        let head = "path=players " + String(format: "bgap=%.3f kick=%d ", coming, kicks) + String(format: "gap=%.3f oldAfter=%.3f ok=%@ songs=%d blocks=%d mix=%d window=%.2f repeat=%d", gap, old,
                          ok ? "YES" : "NO", order.count, SoundTrace.shared.snapshot().count, MixSettings.on ? 1 : 0,
                          to - from, player.repeatMode.rawValue)
        let speed = String(format: "rateA=%.3f", Self.rate(first, before: changed ?? to))
        let marks: [String] = SoundTrace.shared.marks().map { $0.name + String(format: "@%.2f", $0.host - from) }
        show([head, when, speed, "SOUNDMARKS", marks.joined(separator: " ")].joined(separator: " "))
    }

    private func finishAlbum(_ run: SoundTrace.Album, clock: [(at: Double, host: Double)]) {
        let joint = run.joint ?? 0
        let from = max(0, joint - 3), to = joint + 2.5
        let silence = SoundTrace.albumSilence(run.blocks, clock: clock, from: from, to: to)
        let heard = run.blocks.filter { $0.db > -50 }
        let reached = clock.map(\.at).max() ?? 0
        // Both songs have to have sounded: a run that was fed and never played proves nothing.
        let songs = (heard.contains { $0.at < joint } ? 1 : 0)
            + (reached > joint + 1 && heard.contains { $0.at > joint } ? 1 : 0)
        // Where a hole came from: handed over late (the feeding stood) or silent in the sound itself.
        let window = run.blocks.filter { $0.at + $0.seconds > from && $0.at < to }
        let late = window.filter { $0.db > -50 && $0.fed > $0.at + 0.01 }
        let quiet = window.filter { $0.db <= -50 }
        let why = String(format: " late=%d lateAt=%.2f lateBy=%.3f silent=%d silentAt=%.2f reached=%.2f", late.count,
                         late.first.map { $0.at - joint } ?? 0, late.map { $0.fed - $0.at }.max() ?? 0,
                         quiet.count, quiet.first.map { $0.at - joint } ?? 0, reached - joint)
        let text = String(format: "path=renderer gap=%.3f pcm=%.3f stall=%.3f oldAfter=0.000 ok=%@ songs=%d blocks=%d window=%.2f",
                          max(silence.pcm, silence.stall), silence.pcm, silence.stall, songs == 2 ? "YES" : "NO",
                          songs, run.blocks.count, to - from) + why
        NSLog("SOUNDTRACE %@ %@", scenario, text)
        show(text)
    }

    /// In a window of its own: the player covers the app's screens.
    private func show(_ text: String) {
        // Also into a file: a test that looks for the label asks for the screen's whole tree every second, and each
        // time the main thread stands for about a second. The song's ends then came late because of the test.
        if let file = UserDefaults.standard.string(forKey: "uiTestSoundFile") {
            try? text.write(toFile: file, atomically: true, encoding: .utf8)
        }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.isUserInteractionEnabled = false
        window.frame = CGRect(x: 0, y: 60, width: scene.coordinateSpace.bounds.width, height: 30)
        let label = UILabel(frame: window.bounds)
        label.text = text
        label.textAlignment = .center
        label.backgroundColor = .systemBackground
        label.accessibilityIdentifier = "soundtrace"
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(label)
        window.isHidden = false
        self.window = window
    }
}

/// `-uiTestSoundTrace mashup`: the learned mix in the player itself, from two saved maps to the queue on the second
/// song: the player's own choice, the rendered bridge and both joints. The voice model cannot run on the simulator,
/// so the two songs' stems are made here; everything after them is what the phone does.
@MainActor
private final class MashupTrace {
    private struct Song: Sendable {
        var id: String
        var bpm: Double
        var seconds: Double
        /// Its bars that sing, and the bar it gets loud on.
        var sung: Range<Int>
        var drop: Int
        var root: Double
        var loudness: Float

        func map() -> TrackMap {
            let beat = 60 / bpm
            let beats = (0..<Int(seconds / beat)).map { Double($0) * beat }
            let starts = stride(from: 0, to: beats.count - 3, by: 4).map { beats[$0] }
            func level(_ bar: Int) -> Float { bar < drop ? -18 : -12 }
            var map = TrackMap(duration: seconds, firstSound: 0, lastSound: seconds - 0.1, beats: beats,
                               downbeatPhase: 0, bpm: bpm, beatConfidence: 1, downbeatConfidence: 1,
                               phraseStarts: Array(stride(from: 0, to: starts.count, by: 4)), sections: [],
                               bars: starts.indices.map {
                                   TrackMap.Bar(start: starts[$0], energy: level($0), bass: -18,
                                                vocal: sung.contains($0) ? 0.9 : 0)
                               },
                               loudness: loudness, key: nil, vocalsKnown: true, endsWithFade: false)
            map.source = "model"
            let head = starts.filter { $0 < 60 }.count
            let tail = starts.firstIndex { $0 >= map.lastSound - 60 } ?? 0
            let chroma: [Float] = [6, 1, 2, 1, 4, 3, 1, 5, 1, 2, 1, 1]
            map.tailFirstBar = tail
            map.voiceHead = (0..<head).map { sung.contains($0) ? 0 : -40 }
            map.voiceTail = (tail..<starts.count).map { sung.contains($0) ? 0 : -40 }
            map.levelHead = (0..<head).map(level)
            map.bodyLevel = -12
            map.chromaHead = Array(repeating: chroma, count: head)
            map.chromaTail = Array(repeating: chroma, count: starts.count - tail)
            map.musicLowTail = Array(repeating: -12, count: starts.count - tail)
            return map
        }

        func sound(_ time: Double) -> (voice: Float, music: Float) {
            guard time >= 0, time < seconds else { return (0, 0) }
            let beat = 60 / bpm
            let bar = Int(time / (4 * beat))
            let since = time.truncatingRemainder(dividingBy: beat)
            let turn: Double = 2 * Double.pi
            var music: Double = 0.12 * sin(turn * root * time)
            music += 0.12 * sin(turn * root / 4 * time)
            if since < 0.02 { music += 0.2 * sin(turn * 2000 * since) * exp(-since * 300) }
            if bar < drop { music *= 0.5 }
            let voice: Double = sung.contains(bar) ? 0.15 * sin(turn * 700 * time) : 0
            return (Float(voice), Float(music))
        }

        func write() -> Bool {
            let rate = 44100.0
            guard let url = AheadCache.file(id),
                  let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * seconds)),
                  let data = buffer.floatChannelData else { return false }
            buffer.frameLength = AVAudioFrameCount(rate * seconds)
            for i in 0..<Int(buffer.frameLength) {
                let one = sound(Double(i) / rate)
                data[0][i] = one.voice + one.music
            }
            try? FileManager.default.createDirectory(at: AheadCache.directory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: url)
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate,
                                           AVNumberOfChannelsKey: 1]
            do { try AVAudioFile(forWriting: url, settings: settings).write(from: buffer) } catch { return false }
            return true
        }

        func stems(from: Double, length: Double) -> Stems {
            let start = max(0, from), count = Int(length * 44100)
            var voice = [Float](repeating: 0, count: count * 2), music = voice
            for i in 0..<count {
                let one = sound(start + Double(i) / 44100)
                voice[i * 2] = one.voice
                voice[i * 2 + 1] = one.voice
                music[i * 2] = one.music
                music[i * 2 + 1] = one.music
            }
            return Stems(voice: voice, music: music, start: start)
        }
    }

    private let player: PlayerController
    private let done: (String) -> Void
    private let leaving = Song(id: "mashAAAAAAA", bpm: 120, seconds: 120, sung: 0..<0, drop: 0, root: 262,
                               loudness: -12)
    /// Three decibels apart: the bridge then goes on for two bars after the drop, long enough to measure B under it.
    private let coming = Song(id: "mashBBBBBBB", bpm: 124, seconds: 110, sung: 8..<16, drop: 16, root: 330,
                              loudness: -15)
    private var timer: Timer?
    private var sampled: Double?
    private var rendered = 0.0
    private var style = "none", why = "none", heard = 0.0, over: Double?
    /// How far A at the start, and B at the end, are from where the bridge has them.
    private var first: [Double] = [], last: [Double] = []

    init(player: PlayerController, done: @escaping (String) -> Void) {
        self.player = player
        self.done = done
    }

    func start() {
        guard MixModels.available else { return done("ok=NO noModels") }
        let a = leaving, b = coming
        let one = a.map(), two = b.map()
        guard let plan = MixPlanner4.plan(a: one, b: two) else { return done("ok=NO noPlan") }
        TrackMapStore().save(one, for: a.id)
        TrackMapStore().save(two, for: b.id)
        PlayerController.debugModelsHealthy = true
        VocalSplitter.debugSplit = { url, from, length in
            (url.lastPathComponent.contains(a.id) ? a : b).stems(from: from, length: length)
        }
        Task { @MainActor in
            let written = await Task.detached { a.write() && b.write() }.value
            guard written, let aFile = AheadCache.file(a.id), let bFile = AheadCache.file(b.id) else { return done("ok=NO file") }
            // Rendered before the music: unoptimised code takes minutes for what a phone does in seconds, and the
            // song would be over. The player still chooses, plans and asks for the bridge itself, and finds it made.
            let asked = CACurrentMediaTime()
            guard await BridgeRenderer.render(plan: plan, a: one, b: two, aFile: aFile, bFile: bFile) != nil else {
                return done("ok=NO noRender after=\(Int(CACurrentMediaTime() - asked))")
            }
            rendered = CACurrentMediaTime() - asked
            var tracks: [Track] = []
            for song in [a, b] {
                var track = Track(id: "yt:" + song.id, title: song.id, artist: "Privacy Music", album: nil, duration: nil,
                                  fileName: "", hasCover: false, addedAt: Date(timeIntervalSince1970: 0))
                track.videoId = song.id
                tracks.append(track)
            }
            SoundTrace.shared.enabled = true
            player.play(tracks, startAt: 0)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            player.seek(to: 50)
            watch(plan)
        }
    }

    private func watch(_ plan: MixPlan4) {
        let window = BridgeRenderer.times(plan), began = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample(window, began: began) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sample(_ window: (start: Double, end: Double, bTo: Double, handOver: Double), began: Double) {
        guard timer != nil else { return }
        let now = CACurrentMediaTime()
        if let sampled, now - sampled > 0.2 { SoundTrace.shared.mark(String(format: "main.blocked(%.2f)", now - sampled)) }
        sampled = now
        let length = window.end - window.start
        if let learned = player.mixNext?.learned { style = learned.rawValue }
        if let reason = player.mixWhy { why = reason.rawValue }
        let main = player.debugPlayer
        if let bridge = player.debugBridge, bridge.timeControlStatus == .playing {
            let at = bridge.currentTime().seconds, place = main.currentTime().seconds
            if at > 0.2, at < length - 0.05 {
                heard = max(heard, at)
                if player.index == 0, at < window.handOver - 0.2 {
                    first.append(abs(place - (window.start + at)))
                } else if player.index == 1, main.timeControlStatus == .playing {
                    last.append(abs(place - (window.bTo - length + at)))
                }
            }
        } else if heard > 0, over == nil {
            over = now
        }
        if let over, now - over >= 2 {
            let sounding = main.timeControlStatus == .playing && main.volume > 0 && !main.isMuted
            finish(String(format: "ok=%@ style=%@ heard=%.2f length=%.2f startOff=%.3f endOff=%.3f index=%d at=%.1f render=%.0f",
                          sounding ? "YES" : "NO", style, heard, length, middle(first), middle(last), player.index,
                          main.currentTime().seconds, rendered))
        } else if now - began > 140 {
            finish("ok=NO noBridge style=\(style) why=\(why) step=\(player.debugLastStep) "
                + "index=\(player.index) at=\(Int(player.position)) render=\(Int(rendered))" + SoundTraceFixture.path(since: began))
        }
    }

    private func middle(_ values: [Double]) -> Double {
        values.isEmpty ? 9 : values.sorted()[values.count / 2]
    }

    private func finish(_ text: String) {
        timer?.invalidate()
        timer = nil
        SoundTrace.shared.enabled = false
        PlayerController.debugModelsHealthy = nil
        VocalSplitter.debugSplit = nil
        done(text)
    }
}
#endif
