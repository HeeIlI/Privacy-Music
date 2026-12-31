import AVFoundation
import XCTest
@testable import PrivacyMusic

final class MixPlannerTests: XCTestCase {
    /// A map made by hand: bars of four beats, parts as (kind, bars, has voice).
    private func map(bpm: Double = 120, key: Int? = 0, confidence: Float = 0.9, vocalsKnown: Bool = true,
                     parts: [(TrackMap.Section.Kind, Int, Bool)] = [(.intro, 8, false), (.body, 8, true),
                                                                    (.chorus, 8, true), (.outro, 8, false)]) -> TrackMap {
        let bar = 4 * 60 / bpm
        var bars: [TrackMap.Bar] = [], sections: [TrackMap.Section] = []
        for (kind, count, voice) in parts {
            sections.append(.init(firstBar: bars.count, barCount: count, kind: kind))
            for _ in 0..<count {
                bars.append(.init(start: Double(bars.count) * bar, energy: kind == .chorus ? -8 : kind == .body ? -12 : -16, bass: -18,
                                  vocal: voice ? 0.9 : 0))
            }
        }
        let end = Double(bars.count) * bar
        return TrackMap(duration: end, firstSound: 0, lastSound: end,
                        beats: (0..<(bars.count * 4)).map { Double($0) * bar / 4 }, downbeatPhase: 0, bpm: bpm,
                        beatConfidence: confidence, downbeatConfidence: confidence,
                        phraseStarts: Array(stride(from: 0, to: bars.count, by: 4)), sections: sections, bars: bars,
                        loudness: -12, key: key, vocalsKnown: vocalsKnown, endsWithFade: false)
    }

    func testMatchingSongsAreBeatMixedOnBars() throws {
        let plan = try XCTUnwrap(MixPlanner.plan(a: map(), b: map()))
        XCTAssertEqual(plan.style, .beatMix)
        XCTAssertEqual(plan.bars, 8)
        XCTAssertEqual(plan.aEnd, 64, accuracy: 0.001)
        XCTAssertEqual(plan.aStart, 48, accuracy: 0.001)
        XCTAssertEqual(plan.bEntry, 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(plan.bassSwapAt), 56, accuracy: 0.001)
    }

    func testTempoIsMatched() throws {
        let close = try XCTUnwrap(MixPlanner.plan(a: map(bpm: 124), b: map()))
        XCTAssertEqual(close.bRate, 124.0 / 120, accuracy: 0.001)
        let wide = try XCTUnwrap(MixPlanner.plan(a: map(bpm: 128), b: map(bpm: 118)))
        XCTAssertEqual(wide.bars, 4)
        XCTAssertEqual(wide.bRate * wide.bRate, 128.0 / 118, accuracy: 0.001)
        XCTAssertEqual(wide.aRate * wide.bRate, 1, accuracy: 0.001)
        let double = try XCTUnwrap(MixPlanner.plan(a: map(bpm: 85), b: map(bpm: 170)))
        XCTAssertEqual(double.bRate, 1, accuracy: 0.001)
    }

    func testStartSitsOnADownbeatAndAMovingTempoIsNotBeatMixed() throws {
        var a = map(), b = map()
        // Bars a little longer than the tempo says.
        for i in a.bars.indices { a.bars[i].start *= 1.004 }
        a.beats = a.beats.map { $0 * 1.004 }
        a.lastSound *= 1.004
        a.tempoOut = 120 / 1.004
        let plan = try XCTUnwrap(MixPlanner.plan(a: a, b: b))
        XCTAssertTrue(a.barTimes.contains { abs($0 - plan.aStart) < 0.001 }, "\(plan.aStart)")
        b.tempoIn = 120 / 1.02
        let moving = try XCTUnwrap(MixPlanner.plan(a: map(), b: b))
        XCTAssertNotEqual(moving.style, .beatMix)
        XCTAssertNotEqual(moving.style, .rise)
    }

    func testBeatsThatDoNotFallTogetherGiveThePlainOverlap() throws {
        var b = map()
        // Every second beat of the coming song is 80 ms late: no rate makes these fit.
        b.beats = b.beats.enumerated().map { $0.offset % 2 == 1 ? $0.element + 0.08 : $0.element }
        let plan = try XCTUnwrap(MixPlanner.plan(a: map(), b: b))
        XCTAssertEqual(plan.style, .soft)
        XCTAssertEqual(plan.reason, "beatsApart")
        var gappy = map()
        gappy.beats = gappy.beats.filter { $0 < 40 }
        XCTAssertEqual(try XCTUnwrap(MixPlanner.plan(a: gappy, b: map())).reason, "beatsApart")
    }

    /// The curve of the plain crossfade (mix off): no jump in loudness anywhere, for the shortest setting too.
    func testPlainCrossfadeHasNoJump() {
        let steps = 100 // 30 ms steps over three seconds
        var before = (out: Float(1), in: Float(0))
        for step in 0...steps {
            let x = Float(step) / Float(steps)
            let now = (out: MixCurves.level(x, rising: false), in: MixCurves.level(x, rising: true))
            let power = now.out * now.out + now.in * now.in
            XCTAssertLessThanOrEqual(power, 1.001, "\(x)")
            XCTAssertGreaterThanOrEqual(power, 0.6, "\(x)")
            XCTAssertEqual(now.out, before.out, accuracy: 0.05, "\(x)")
            XCTAssertEqual(now.in, before.in, accuracy: 0.05, "\(x)")
            before = now
        }
        XCTAssertEqual(before.out, 0)
        XCTAssertEqual(before.in, 1)
    }

    func testUnsureDownbeatGivesAShortBeatMix() throws {
        var a = map()
        a.downbeatConfidence = 0.3
        let plan = try XCTUnwrap(MixPlanner.plan(a: a, b: map()))
        XCTAssertEqual(plan.style, .beatMix)
        XCTAssertLessThanOrEqual(plan.bars, 4)
    }

    func testHalfABeatOffAtDoubleTempoGivesThePlainOverlap() throws {
        var b = map(bpm: 170)
        XCTAssertEqual(try XCTUnwrap(MixPlanner.plan(a: map(bpm: 85), b: b)).style, .beatMix)
        b.beats = b.beats.map { $0 + 30.0 / 170 }
        XCTAssertEqual(try XCTUnwrap(MixPlanner.plan(a: map(bpm: 85), b: b)).reason, "beatsApart")
    }

    func testFarTemposAreNotBeatMixed() throws {
        let plan = try XCTUnwrap(MixPlanner.plan(a: map(bpm: 100), b: map(bpm: 140)))
        XCTAssertNotEqual(plan.style, .beatMix)
        XCTAssertNotEqual(plan.style, .rise)
        XCTAssertEqual(plan.bRate, 1)
    }

    func testTheFirstSoundOfAFile() throws {
        for (silence, expected) in [(1.2, 1.2), (0.0, 0.0), (6.0, 4.0)] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100 * 20))
            buffer.frameLength = buffer.frameCapacity
            let samples = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<Int(buffer.frameLength) {
                samples[i] = Double(i) < silence * 44100 ? 0 : 0.2 * Float(sin(Double(i) * 0.06))
            }
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
            XCTAssertEqual(try XCTUnwrap(QuietTail.firstSound(url)), expected, accuracy: 0.02)
        }
        let plan = MixPlanner.fallback(lastSound: 100, bEntry: 1.2)
        XCTAssertEqual(plan.bEntry, 1.2)
    }

    func testNoCutWithoutBeingChosen() throws {
        // Far tempos, and no room for an overlap: with echo used twice running, a cut used to win.
        let full = map(parts: [(.intro, 8, false), (.body, 8, true), (.chorus, 16, true)])
        let pairs = [(map(bpm: 100), map(bpm: 140)), (full, map())]
        for (a, b) in pairs {
            let plan = try XCTUnwrap(MixPlanner.plan(a: a, b: b, recent: [.echo, .echo]))
            XCTAssertNotEqual(plan.style, .cut)
        }
        XCTAssertEqual(try XCTUnwrap(MixPlanner.plan(a: map(), b: map(), style: .cut)).style, .cut)
    }

    func testLastChorusStaysWhole() throws {
        let a = map(parts: [(.intro, 8, false), (.body, 8, true), (.chorus, 16, true)])
        let plan = try XCTUnwrap(MixPlanner.plan(a: a, b: map()))
        XCTAssertTrue(plan.style == .echo || plan.style == .cut, "\(plan.style)")
        XCTAssertEqual(plan.aEnd, a.lastSound, accuracy: 0.001)
        XCTAssertEqual(plan.bStart, plan.aEnd)
    }

    func testClashingKeysAreShort() throws {
        XCTAssertLessThanOrEqual(try XCTUnwrap(MixPlanner.plan(a: map(key: 0), b: map(key: 6))).bars, 4)
    }

    func testDoubtGivesSafeSoftWithinTheSound() throws {
        let a = map(confidence: 0.3)
        let plan = try XCTUnwrap(MixPlanner.plan(a: a, b: map()))
        XCTAssertEqual(plan.style, .soft)
        XCTAssertEqual(plan.aEnd, a.lastSound, accuracy: 0.001)
        XCTAssertEqual(plan.aEnd - plan.aStart, 8, accuracy: 0.001)
        XCTAssertGreaterThan(plan.b.params(at: plan.bEntry + 3).gain, 0.5)
    }

    /// The words of a song that sings to its end stay whole; the other one waits low under them.
    func testNoWordIsFadedAway() throws {
        let singing = map(confidence: 0.3, parts: [(.intro, 8, false), (.body, 8, true), (.chorus, 8, true)])
        let sure = map(parts: [(.intro, 8, false), (.body, 8, true), (.chorus, 8, true)])
        for a in [singing, sure] {
            let plan = try XCTUnwrap(MixPlanner.plan(a: a, b: map(), style: .soft))
            XCTAssertEqual(plan.style, .soft)
            let hold = try XCTUnwrap(plan.hold)
            XCTAssertEqual(hold, a.lastSound - MixPlanner.release, accuracy: 0.01)
            var t = plan.aStart
            while t < hold {
                XCTAssertGreaterThan(plan.a.params(at: t).gain, 0.75, "\(t)")
                XCTAssertLessThan(plan.b.params(at: plan.bEntry + t - plan.bStart).gain, 0.35, "\(t)")
                t += 0.1
            }
            XCTAssertEqual(plan.a.params(at: plan.aEnd).gain, 0, accuracy: 0.001)
            XCTAssertGreaterThan(plan.b.params(at: plan.bEntry + plan.aEnd - plan.bStart).gain, 0.9)
        }
    }

    /// A song that sings from its first bar comes in later, so that its first words are not under the other's.
    func testTheComingVoiceWaitsForTheWords() throws {
        let a = map(confidence: 0.3, parts: [(.body, 16, true), (.outro, 2, false)])
        let b = map(parts: [(.body, 16, true)])
        let plan = try XCTUnwrap(MixPlanner.plan(a: a, b: b))
        XCTAssertEqual(plan.aStart, 32, accuracy: 0.01)
        XCTAssertEqual(plan.aEnd - plan.aStart, MixPlanner.shortestWords, accuracy: 0.01)
        XCTAssertNil(plan.hold)
    }

    func testAHeldOverlapHasNoJump() {
        var before = (out: Float(1), in: Float(0))
        for step in 0...400 {
            let x = Float(step) / 400
            let now = (out: MixCurves.level(x, rising: false, hold: 0.6), in: MixCurves.level(x, rising: true, hold: 0.6))
            XCTAssertLessThan(now.out + now.in, 1.2, "\(x)")
            XCTAssertEqual(now.out, before.out, accuracy: 0.03, "\(x)")
            XCTAssertEqual(now.in, before.in, accuracy: 0.03, "\(x)")
            before = now
        }
        XCTAssertEqual(before.out, 0)
        XCTAssertEqual(before.in, 1)
    }

    func testAlbumNeighboursAreNeverMixed() {
        XCTAssertNil(MixPlanner.plan(a: map(), b: map(), context: MixContext(sameAlbum: true)))
    }

    func testBeatMixCurves() throws {
        let plan = try XCTUnwrap(MixPlanner.plan(a: map(), b: map()))
        let swap = try XCTUnwrap(plan.bassSwapAt)
        XCTAssertEqual(plan.a.params(at: plan.aStart).gain, 1, accuracy: 0.001)
        XCTAssertEqual(plan.a.params(at: swap).gain, 1, accuracy: 0.001)
        XCTAssertEqual(plan.a.params(at: plan.aEnd).gain, 0, accuracy: 0.001)
        XCTAssertEqual(plan.a.params(at: swap).bass, 0, accuracy: 0.001)
        XCTAssertEqual(plan.a.params(at: swap + plan.beat).bass, -24, accuracy: 0.001)
        XCTAssertEqual(plan.b.params(at: plan.bEntry).gain, 0, accuracy: 0.001)
        XCTAssertEqual(plan.b.params(at: plan.bEntry + swap - plan.aStart).gain, 1, accuracy: 0.001)
        XCTAssertEqual(plan.b.params(at: plan.bEntry + swap - plan.aStart).bass, -24, accuracy: 0.001)
        XCTAssertEqual(plan.b.params(at: plan.bEntry + swap + plan.beat - plan.aStart).bass, 0, accuracy: 0.001)
    }

    /// PLAN-ios-mix2, forbidden: A silent before B is heard.
    func testNoStyleLeavesAHole() throws {
        for style in [MixStyle.beatMix, .rise, .filterDown, .soft, .echo, .cut] {
            let plan = try XCTUnwrap(MixPlanner.plan(a: map(), b: map(), style: style))
            var t = plan.aStart
            while t < plan.aEnd {
                let a = plan.a.params(at: t)
                let b = t >= plan.bStart ? plan.b.params(at: plan.bEntry + t - plan.bStart).gain : 0
                XCTAssertGreaterThan(max(a.gain * max(a.dry, a.echo), b), 0.3, "\(style) at \(t - plan.aStart)")
                t += 0.1
            }
            XCTAssertGreaterThan(plan.b.params(at: plan.bEntry + plan.aEnd - plan.bStart + 0.05).gain, 0.9, "\(style)")
        }
    }
}
