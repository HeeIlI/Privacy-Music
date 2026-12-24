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
        var ends = VocalEnds(seconds: Double(samples.count) / AudioFeatures.rate)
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
            XCTAssertFalse(heard.contains { $0.start > 80 && $0.start < 160 })
        }
        print(String(format: "MIXCOST analysis: features %.2f s, map %.2f s, voice %.2f s whole, %.2f s ends, "
                     + "for 240 s of sound", featureSeconds, mapSeconds, wholeSeconds, endsSeconds))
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
