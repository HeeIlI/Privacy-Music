import AVFoundation
import XCTest
@testable import PrivacyMusic

/// What the mix costs. The numbers go to the CI log (grep "MIXCOST"); the simulator only compares, the phone decides.
final class MixCostTests: XCTestCase {
    func testAnalysisOfAFourMinuteSong() throws {
        // 120 bars at 120: four minutes.
        let samples = SynthSong(parts: [(.intro, 24), (.verse, 32), (.chorus, 32), (.outro, 32)]).make().samples
        var began = Date()
        let features = AudioFeatures.of(mono: samples)
        let featureSeconds = Date().timeIntervalSince(began)
        began = Date()
        XCTAssertNotNil(TrackAnalyzer.map(features))
        let mapSeconds = Date().timeIntervalSince(began)
        // The whole song against only its ends, which is what the app does.
        began = Date()
        let whole = VocalFinder()
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + 8192)
            whole?.add(Array(samples[start..<end]), at: AVAudioFramePosition(start))
            start = end
        }
        _ = whole?.finish()
        let wholeSeconds = Date().timeIntervalSince(began)
        began = Date()
        var ends = VocalEnds()
        start = 0
        while start < samples.count {
            let end = min(samples.count, start + 8192)
            ends.add(Array(samples[start..<end]))
            start = end
        }
        let heard = ends.finish()
        let endsSeconds = Date().timeIntervalSince(began)
        if let heard {
            // Times stay the song's own, also for the second half.
            XCTAssertLessThan(heard.map(\.start).min() ?? 99, 2)
            XCTAssertGreaterThan(heard.map(\.end).max() ?? 0, 230)
            XCTAssertFalse(heard.contains { $0.start > 50 && $0.start < 190 })
        }
        print(String(format: "MIXCOST analysis: features %.2f s, map %.2f s, voice %.2f s whole, %.2f s ends, "
                     + "for 240 s of sound", featureSeconds, mapSeconds, wholeSeconds, endsSeconds))
    }

    /// PLAN-ios-mix4: what the learned analysis costs. The simulator has no Neural Engine: for comparison only.
    func testLearnedAnalysis() throws {
        // Both models on the simulator's processor: 641 s on one Intel runner (run 392), over 900 s on a slower one.
        executionTimeAllowance = 1800
        MixModels.noteMusic(false) // left by a test that played
        let beatsModel = try XCTUnwrap(MixModels.beats())
        let vocalsModel = try XCTUnwrap(MixModels.vocals())
        // 215 s at 22 050 Hz: a tone with a click twice a second.
        let samples = (0..<215 * 22050).map { i -> Float in
            Float(0.2 * sin(Double(i) * 0.12)) + (i % 11025 < 200 ? 0.5 : 0)
        }
        var began = Date()
        let spect = MelSpectrogram.compute(samples)
        let melSeconds = Date().timeIntervalSince(began)
        began = Date()
        _ = try LearnedBeats.analyse(spect: spect.values, frames: spect.frames, model: beatsModel)
        let beatSeconds = Date().timeIntervalSince(began)
        let minute = (0..<60 * 44100 * 2).map { Float(0.2 * sin(Double($0 / 2) * 0.03)) }
        began = Date()
        _ = try VocalSplitter.split(minute, model: vocalsModel)
        let splitSeconds = Date().timeIntervalSince(began)
        let twenty = Array(minute.prefix(20 * 44100 * 2))
        began = Date()
        _ = Wsola.stretch(twenty, channels: 2, outputFrames: 19 * 44100, map: { $0 * 1.03 })
        let wsolaSeconds = Date().timeIntervalSince(began)
        // The bridge of a beat mix: eight bars at 120 BPM over 124, from stems already split.
        let stems = Stems(voice: minute.map { $0 * 0.5 }, music: minute, start: 0)
        let plan = MixPlan4(style: .beatMix, aStart: 10, aEnd: 26, bEntry: 4, gainDb: 0, bar: 2, barB: 240 / 124,
                            mapOut: (0..<33).map { 10 + Double($0) * 0.5 },
                            mapIn: (0..<33).map { 4 + Double($0) * 60 / 124 }, voiceA: 0.5, voiceB: 0, score: 0,
                            diff: 0.033, reason: "cost", bFrom: 4, bDrop: 4)
        began = Date()
        XCTAssertNotNil(BridgeRenderer.mix(plan: plan, a: stems, b: stems))
        let bridgeSeconds = Date().timeIntervalSince(began)
        print(String(format: "MIXCOST mix4 mel: %.2f s for 215 s; beats model: %.2f s; splitter 60 s: %.2f s; "
                     + "wsola 20 s: %.2f s; bridge: %.2f s",
                     melSeconds, beatSeconds, splitSeconds, wsolaSeconds, bridgeSeconds))
    }

    func testTapOnSixtySeconds() {
        let rate = 44100.0, frames = 4096
        let curves = MixCurves.soft(aExit: 0, length: 60)
        var samples = [Float](repeating: 0.1, count: frames * 2)
        for (label, armed) in [("idle", false), ("mixing", true)] {
            let processor = MixProcessor()
            processor.prepare(rate: rate)
            if armed { processor.arm(curves.a) }
            let began = Date()
            samples.withUnsafeMutableBufferPointer { data in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 2, mDataByteSize: UInt32(data.count * MemoryLayout<Float>.size),
                    mData: UnsafeMutableRawPointer(data.baseAddress)))
                withUnsafeMutablePointer(to: &list) { pointer in
                    let buffers = UnsafeMutableAudioBufferListPointer(pointer)
                    for block in 0..<Int(rate * 60) / frames {
                        processor.process(buffers, frames: frames, rate: rate, itemTime: Double(block * frames) / rate)
                    }
                }
            }
            print(String(format: "MIXCOST tap %@: %.3f s for 60 s of sound", label, Date().timeIntervalSince(began)))
        }
    }
}
