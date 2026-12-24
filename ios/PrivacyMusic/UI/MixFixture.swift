#if DEBUG
import AVFoundation
import SwiftUI

/// The editor or the sheet alone, with the synthetic pair.
struct UITestMix: View {
    let player: PlayerController

    var body: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("-uiTestMixEditor"), let summary = MixFixture.summary() {
                MixEditor(summary: summary, leaving: Track.testTone)
            } else {
                MixSheet()
            }
        }
        .environmentObject(player)
        .onAppear {
            player.play([Track.testTone], startAt: 0)
            player.pause()
            if let summary = MixFixture.summary() { player.showTestMix(summary) }
        }
    }
}

/// Simulator only: a planned transition between two synthetic songs, so the mix screens can be photographed.
enum MixFixture {
    static func summary() -> MixSummary? {
        guard let aFile = tone("mix-a.caf", pitch: 220), let bFile = tone("mix-b.caf", pitch: 330) else { return nil }
        let a = map(), b = map()
        guard let plan = MixPlanner.plan(a: a, b: b) else { return nil }
        var next = Track.testTone
        next.id = "bundled:test-tone-2"
        next.title = "Starlight"
        return MixSummary(plan: plan, from: a.bpm, to: b.bpm, next: next, automatic: plan, a: a, b: b,
                          aFile: aFile, bFile: bFile, pair: "uitest")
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

    /// 64 s of beats, so that the outline has a shape.
    private static func tone(_ name: String, pitch: Double) -> URL? {
        let rate = 22050.0, frames = Int(rate * 64)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            let time = Double(i) / rate
            let beat = time.truncatingRemainder(dividingBy: 0.5)
            let swell = 0.6 + 0.4 * sin(time * 1.7) * sin(time * 0.31)
            data[0][i] = Float(sin(2 * .pi * pitch * time) * (0.15 + 0.6 * exp(-beat * 14)) * swell)
        }
        try? FileManager.default.removeItem(at: url)
        do {
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        } catch { return nil }
        return url
    }
}
#endif
