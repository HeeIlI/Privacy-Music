import XCTest
@testable import PrivacyMusic

/// PLAN-ios-mix4 step 10: the rendered bridge, on made-up stems (no models).
final class BridgeRendererTests: XCTestCase {
    func testPreparationBudgetCanChangeWhileTheClockStaysLimited() {
        let warm = WorkState(thermal: .fair)
        let hot = WorkState(thermal: .serious)
        XCTAssertTrue(PhonePolicy.energySaving(warm))
        XCTAssertTrue(PhonePolicy.energySaving(hot))
        XCTAssertNotEqual(MixPreparationBudget(warm), MixPreparationBudget(hot))
        XCTAssertFalse(BridgeRenderer.mayRender(plan(.beatMix), warm))
        for state in [hot, WorkState(thermal: .critical), WorkState(lowPower: true), WorkState(eco: true)] {
            XCTAssertFalse(BridgeRenderer.mayRender(plan(.soft), state))
            XCTAssertFalse(BridgeRenderer.mayRender(plan(.beatMix), state))
        }
        XCTAssertTrue(MixPreparationBudget(WorkState(lowPower: true)).canBufferAhead)
        XCTAssertTrue(BridgeRenderer.mayRender(plan(.soft), WorkState()))
    }

    private let rate = 44100.0

    private func tone(_ frequency: Double, _ amplitude: Float, seconds: Double = 48) -> [Float] {
        var result = [Float](repeating: 0, count: Int(seconds * rate) * 2)
        for i in 0..<result.count / 2 {
            let value = amplitude * Float(sin(2 * Double.pi * frequency * Double(i) / rate))
            result[i * 2] = value
            result[i * 2 + 1] = value
        }
        return result
    }

    /// Short 2 kHz bursts every `period` seconds from `first`.
    private func clicks(first: Double, period: Double, seconds: Double = 48) -> [Float] {
        var result = [Float](repeating: 0, count: Int(seconds * rate) * 2)
        var time = first.truncatingRemainder(dividingBy: period)
        while time < seconds - 0.02 {
            let start = Int((time * rate).rounded())
            for n in 0..<441 {
                let value = Float(0.5 * sin(2 * Double.pi * 2000 * Double(n) / rate) * exp(-Double(n) / 100))
                result[(start + n) * 2] = value
                result[(start + n) * 2 + 1] = value
            }
            time += period
        }
        return result
    }

    private func silence(_ seconds: Double = 48) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate) * 2) }

    private func beats(_ first: Double, _ period: Double, _ count: Int) -> [Double] {
        (0..<count).map { first + Double($0) * period }
    }

    func testAWarmPhoneSplitsNoVoices() {
        XCTAssertTrue(BridgeRenderer.maySplit(plan(.beatMix), WorkState()))
        XCTAssertFalse(BridgeRenderer.maySplit(plan(.beatMix), WorkState(thermal: .fair)))
        XCTAssertFalse(BridgeRenderer.maySplit(plan(.beatMix), WorkState(lowPower: true)))
        XCTAssertTrue(BridgeRenderer.maySplit(plan(.soft), WorkState(thermal: .serious)))
    }

    func testALongPairIsNotRendered() {
        XCTAssertLessThanOrEqual(BridgeRenderer.memoryEstimate(plan(.beatMix)), BridgeRenderer.memoryLimit)
        XCTAssertLessThanOrEqual(BridgeRenderer.memoryEstimate(plan(.soft)), BridgeRenderer.memoryLimit)
        var long = plan(.beatMix)
        long.aEnd = long.aStart + 60
        long.mapOut = beats(10, 0.5, 121)
        long.mapIn = beats(4, 0.5, 121)
        XCTAssertGreaterThan(BridgeRenderer.memoryEstimate(long), BridgeRenderer.memoryLimit)
    }

    private func plan(_ style: MixStyle4, voiceA: Float = 0, voiceB: Float = 0, gain: Float = 0) -> MixPlan4 {
        var plan = MixPlan4(style: style, aStart: 10, aEnd: 26, bEntry: 4, gainDb: gain, bar: 2, barB: 2,
                            mapOut: beats(10, 0.5, 33), mapIn: beats(4, 0.5, 33), voiceA: voiceA, voiceB: voiceB,
                            score: 1, diff: 0, reason: "test", bFrom: 4, bDrop: 4)
        switch style {
        case .mashupWords:
            plan.bEntry = 20
            plan.bDrop = 20
        case .mashupMusic:
            plan.bEntry = 20
            plan.bDrop = 20
            plan.mapOut = beats(4, 0.5, 33)
            plan.mapIn = beats(10, 0.5, 33)
        case .acapella:
            plan.aEnd = 18
            plan.barB = 1.8
            plan.mapOut = beats(4, 0.45, 17)
            plan.mapIn = beats(10, 0.5, 17)
        case .soft:
            plan.aEnd = 16
            plan.mapOut = []
            plan.mapIn = []
        case .beatMix, .voiceOverBeat:
            break
        }
        return plan
    }

    /// RMS of each block of `seconds`, in dB.
    private func levels(_ samples: [Float], _ seconds: Double = 0.01) -> [Float] {
        let block = Int(seconds * rate) * 2
        return stride(from: 0, to: samples.count - block + 1, by: block).map { start in
            var sum: Float = 0
            for i in start..<start + block { sum += samples[i] * samples[i] }
            return 10 * log10(max(1e-12, sum / Float(block)))
        }
    }

    private func longest(_ flags: [Bool]) -> Int {
        var best = 0, run = 0
        for flag in flags {
            run = flag ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    private func stems(voice: [Float], music: [Float]) -> Stems { Stems(voice: voice, music: music, start: 0) }

    /// The longest stretch, in seconds, under `floor` dB.
    private func silentRuns(_ samples: [Float], floor: Float = -50) -> Double {
        Double(longest(levels(samples).map { $0 < floor })) * 0.01
    }

    /// Songs without silence give a bridge without silence, and the old words are gone once the new ones start.
    func testNoStyleLeavesAHole() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let b = stems(voice: tone(660, 0.2), music: tone(330, 0.2))
        for style in [MixStyle4.mashupWords, .mashupMusic, .voiceOverBeat, .beatMix, .acapella, .soft] {
            let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(style, voiceA: 1, voiceB: 1), a: a, b: b))
            XCTAssertLessThanOrEqual(silentRuns(out.samples), 0.03, style.rawValue)
            if style == .mashupWords {
                // The output starts a beat before `aStart`; A's voice is out by `aStart`.
                let from = Int(2 * plan(style).bar / 4 * rate) * 2
                XCTAssertEqual(silentRuns(Array(out.aVoice[from...]), floor: -57),
                               Double((out.aVoice.count - from) / 882) * 0.01, accuracy: 0.001)
            }
        }
    }

    /// On a chorus A's bass stays to the switch and leaves there in a short ramp, not in one sample.
    func testTheChorusBassStopsWithoutAClick() throws {
        // 100.3 Hz is at 0.95 of its swing where the window ends, so a hard cut would show.
        let a = stems(voice: silence(), music: tone(100.3, 0.4))
        let b = stems(voice: silence(), music: silence())
        var chorus = plan(.mashupWords, voiceB: 1)
        chorus.reason = "chorus"
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: chorus, a: a, b: b))
        let end = Int(((chorus.aEnd - out.aFrom) * rate).rounded())
        let around = (end - 2205)..<(end + 2205)
        let step = around.map { abs(out.samples[($0 + 1) * 2] - out.samples[$0 * 2]) }.max() ?? 1
        XCTAssertLessThan(step, 0.03)
    }

    /// A's music does not stop in one step on the drop: it falls over the beat before it.
    func testTheLeavingMusicFadesIntoTheDrop() throws {
        let a = stems(voice: silence(), music: tone(1000, 0.3))
        let b = stems(voice: silence(), music: silence())
        for reason in ["drop", "chorus"] {
            var mashup = plan(.mashupWords, voiceB: 1)
            mashup.reason = reason
            let out = try XCTUnwrap(BridgeRenderer.mix(plan: mashup, a: a, b: b))
            let beat = mashup.bar / 4
            let from = Int(((mashup.aEnd - beat - out.aFrom) * rate).rounded()) * 2
            let to = Int(((mashup.aEnd - out.aFrom) * rate).rounded()) * 2
            let bed = levels(Array(out.samples[from..<to]), 0.005)
            XCTAssertLessThanOrEqual(try XCTUnwrap(bed.suffix(2).max()), try XCTUnwrap(bed.first) - 20, reason)
            // A straight fall ends in ever steeper steps of dB: the last 20 ms are left out.
            for (one, two) in zip(bed.dropLast(4), bed.dropLast(4).dropFirst()) {
                XCTAssertLessThanOrEqual(abs(one - two), 6, reason)
            }
        }
    }

    func testNeverTwoVoicesAtOnce() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let sung = stems(voice: tone(660, 0.2), music: tone(330, 0.2))
        let bare = stems(voice: silence(), music: tone(330, 0.2))
        let cases: [(MixPlan4, Stems)] = [
            (plan(.mashupWords, voiceB: 1), sung), (plan(.mashupMusic, voiceA: 1), sung),
            (plan(.voiceOverBeat, voiceA: 1), sung), (plan(.beatMix, voiceA: 0.5, voiceB: 0.5), sung),
            (plan(.beatMix, voiceA: 1), bare), (plan(.acapella, voiceA: 1), sung),
        ]
        for (plan, b) in cases {
            let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan, a: a, b: b))
            let one = levels(out.aVoice), two = levels(out.bVoice)
            XCTAssertLessThanOrEqual(longest(zip(one, two).map { $0 > -30 && $1 > -30 }), 5, plan.style.rawValue)
        }
    }

    func testTheJointsAreTheSongsThemselves() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let b = stems(voice: tone(660, 0.2), music: tone(330, 0.2))
        for style in [MixStyle4.mashupWords, .mashupMusic, .voiceOverBeat, .beatMix, .acapella, .soft] {
            let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(style, voiceA: 1, voiceB: 1, gain: -4), a: a, b: b))
            let count = out.samples.count
            let from = Int((out.aFrom * rate).rounded()) * 2
            let to = Int((out.bTo * rate).rounded()) * 2
            for i in 0..<BridgeRenderer.joint * 2 {
                XCTAssertEqual(out.samples[i], a.voice[from + i] + a.music[from + i], accuracy: 0.003, style.rawValue)
                let back = BridgeRenderer.joint * 2 - i
                XCTAssertEqual(out.samples[count - back], b.voice[to - back] + b.music[to - back], accuracy: 0.003,
                               style.rawValue)
            }
        }
    }

    /// What is heard at both joints: the song under its tap's curve plus the faded file. It must be the song.
    func testNoStepWhereTheSongsAndTheBridgeMeet() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let b = stems(voice: tone(660, 0.2), music: tone(330, 0.2))
        for style in [MixStyle4.mashupWords, .mashupMusic, .voiceOverBeat, .beatMix, .acapella, .soft] {
            let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(style, voiceA: 1, voiceB: 1, gain: -4), a: a, b: b))
            let file = BridgeRenderer.faded(out.samples)
            let frames = file.count / 2
            XCTAssertEqual(file[0], 0, accuracy: 0.0001)
            let leaving = BridgeTiming.leaving(aFrom: out.aFrom), coming = BridgeTiming.coming(bTo: out.bTo)
            let from = Int((out.aFrom * rate).rounded()), to = Int((out.bTo * rate).rounded())
            for i in -100..<BridgeRenderer.joint {
                let own = a.voice[(from + i) * 2] + a.music[(from + i) * 2]
                let gain = leaving.params(at: out.aFrom + Double(i) / rate).gain
                XCTAssertEqual(own * gain + (i >= 0 ? file[i * 2] : 0), own, accuracy: 0.005, style.rawValue)
            }
            for i in -BridgeRenderer.joint..<100 {
                let own = b.voice[(to + i) * 2] + b.music[(to + i) * 2]
                let gain = coming.params(at: out.bTo + Double(i) / rate).gain
                XCTAssertEqual(own * gain + (i < 0 ? file[(frames + i) * 2] : 0), own, accuracy: 0.005, style.rawValue)
            }
        }
    }

    func testBeatsAtOneMomentDoNotCrash() throws {
        var mix = plan(.beatMix)
        mix.mapOut = Array(repeating: 10, count: 33)
        let map = BridgeRenderer.easing(mix, until: 30)
        XCTAssertTrue((map.out + map.into).allSatisfy(\.isFinite))
        let a = stems(voice: silence(), music: tone(220, 0.2))
        _ = BridgeRenderer.mix(plan: mix, a: a, b: a)
    }

    /// A seek plans the same pair again: the file made before serves; a newer one takes its place.
    func testAWaitingBridgeIsReusedAndReplaced() throws {
        let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b")
        func made(_ plan: MixPlan4) throws -> Bridge {
            let file = try XCTUnwrap(BridgeRenderer.write(tone(440, 0.1, seconds: 1)))
            return Bridge(file: file, aFrom: 9, bTo: 20, handOver: 0.5, seconds: 1, plan: plan)
        }
        let one = try made(plan(.beatMix))
        BridgeRenderer.keep(one, a, b)
        XCTAssertEqual(BridgeRenderer.saved(one.plan, a, b)?.file, one.file)
        XCTAssertNil(BridgeRenderer.saved(one.plan, b, a))
        let two = try made(plan(.soft))
        BridgeRenderer.keep(two, a, b)
        XCTAssertFalse(FileManager.default.fileExists(atPath: one.file.path))
        BridgeRenderer.taken(two.file)
        XCTAssertNil(BridgeRenderer.saved(two.plan, a, b))
        XCTAssertTrue(FileManager.default.fileExists(atPath: two.file.path))
        try FileManager.default.removeItem(at: two.file)
    }

    func testBeatMixKeepsTheBeatsTogether() throws {
        var mix = plan(.beatMix)
        mix.mapIn = beats(4, 60 / 123, 33)
        let a = stems(voice: silence(), music: silence())
        let b = stems(voice: silence(), music: clicks(first: 4, period: 60 / 123))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: mix, a: a, b: b))
        var apart: [Double] = []
        for beat in beats(14.5, 0.5, 22) {
            let centre = Int(((beat - out.aFrom) * rate).rounded())
            let reach = Int(0.05 * rate)
            var first = centre - reach
            var top: Float = 0
            for i in (centre - reach)..<(centre + reach) { top = max(top, abs(out.samples[i * 2])) }
            while first < centre + reach && abs(out.samples[first * 2]) < top / 2 { first += 1 }
            apart.append(abs(Double(first - centre) / rate))
        }
        apart.sort()
        XCTAssertLessThanOrEqual(apart[apart.count / 2], 0.005)
        XCTAssertLessThanOrEqual(apart[apart.count - 1], 0.010)
    }

    func testLoudSongsStayUnderTheCeilingWithoutHoles() throws {
        let a = stems(voice: tone(440, 0.4), music: tone(220, 0.4))
        let b = stems(voice: silence(), music: tone(330, 0.7))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(.beatMix, voiceA: 0.5, gain: 4), a: a, b: b))
        let inner = out.samples[BridgeRenderer.joint * 4..<out.samples.count - BridgeRenderer.joint * 4]
        XCTAssertLessThanOrEqual(inner.map { abs($0) }.max() ?? 1, 0.8913)
        let seconds = levels(out.samples, 1)
        let body = seconds.sorted()[seconds.count / 2]
        XCTAssertGreaterThanOrEqual(seconds.min() ?? -99, body - 6)
    }

    func testMashupWordsCutsToTheDrop() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let b = stems(voice: tone(660, 0.2), music: tone(330, 0.3))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(.mashupWords, voiceB: 1), a: a, b: b))
        let one = levels(out.aVoice)
        let start = Int((10 - out.aFrom) * 100)
        XCTAssertGreaterThan(one[start - 40], -30)
        XCTAssertLessThan(one[(start + 52)...].max() ?? 0, -50)
        // From the drop it is B and nothing else.
        let drop = Int(((26 - out.aFrom) * rate).rounded())
        for i in stride(from: drop + 2000, to: out.samples.count / 2, by: 7) {
            let place = Int(((20 - 26 + out.aFrom) * rate).rounded()) + i
            XCTAssertEqual(out.samples[i * 2], b.voice[place * 2] + b.music[place * 2], accuracy: 0.003)
        }
        let blocks = levels(out.samples, 1.0 / 10)
        let cut = Int((26 - out.aFrom) * 10)
        XCTAssertGreaterThanOrEqual(blocks[cut + 1], blocks[cut - 3])
    }

    func testSoftHasOneBassAtATime() throws {
        let a = stems(voice: silence(), music: tone(60, 0.3))
        let b = stems(voice: silence(), music: tone(90, 0.3))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(.soft), a: a, b: b))
        let block = Int(0.1 * rate)
        func strength(_ frequency: Double, _ start: Int) -> Double {
            var re = 0.0, im = 0.0
            for n in 0..<block {
                let value = Double(out.samples[(start + n) * 2])
                re += value * cos(2 * Double.pi * frequency * Double(n) / rate)
                im += value * sin(2 * Double.pi * frequency * Double(n) / rate)
            }
            return 20 * log10(max(1e-9, 2 * (re * re + im * im).squareRoot() / Double(block)))
        }
        let both = stride(from: 0, to: out.samples.count / 2 - block, by: block)
            .map { strength(60, $0) > -20 && strength(90, $0) > -20 }
        XCTAssertLessThanOrEqual(longest(both), 5)
    }

    func testTheLimiterHoldsPeaks() {
        var samples = tone(100, 1.4, seconds: 2)
        BridgeRenderer.limit(&samples)
        XCTAssertLessThanOrEqual(samples.map { abs($0) }.max() ?? 1, 0.8913)
        XCTAssertGreaterThan(samples.map { abs($0) }.max() ?? 0, 0.8)
    }
}
