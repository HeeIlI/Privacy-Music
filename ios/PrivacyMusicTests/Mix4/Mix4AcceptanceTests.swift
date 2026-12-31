import XCTest
@testable import PrivacyMusic

/// PLAN-ios-mix4 step 14: whole pairs through the planner and the renderer, on made-up stems.
final class Mix4AcceptanceTests: XCTestCase {
    private let rate = 44100.0

    private struct Sound {
        var voice = false, pad: Double? = nil, clicks = false
    }

    /// The stems of the part of a song a plan needs: a voice tone where the map says it sings, a pad and a click on
    /// every beat.
    private func stems(_ map: TrackMap, _ span: ClosedRange<Double>, singing: Set<Int>, voiceTone: Double,
                       _ sound: Sound) -> Stems {
        let count = Int((span.upperBound - span.lowerBound) * rate)
        var voice = [Float](repeating: 0, count: count * 2), music = voice
        let beat = 60 / map.bpm
        var bar = 0
        for i in 0..<count {
            let time = span.lowerBound + Double(i) / rate
            while bar + 1 < map.bars.count && map.bars[bar + 1].start <= time { bar += 1 }
            var value: Float = 0, sung: Float = 0
            if let pad = sound.pad { value += Float(0.2 * sin(2 * Double.pi * pad * time)) }
            if sound.clicks {
                let since = time - (time / beat).rounded(.down) * beat
                if since < 0.01 { value += Float(0.3 * sin(2 * Double.pi * 2000 * since) * exp(-since * 440)) }
            }
            if sound.voice && singing.contains(bar) { sung = Float(0.2 * sin(2 * Double.pi * voiceTone * time)) }
            music[i * 2] = value
            music[i * 2 + 1] = value
            voice[i * 2] = sung
            voice[i * 2 + 1] = sung
        }
        return Stems(voice: voice, music: music, start: span.lowerBound)
    }

    private func levels(_ samples: [Float], _ seconds: Double) -> [Float] {
        let block = Int(seconds * rate) * 2
        return stride(from: 0, to: samples.count - block + 1, by: block)
            .map { VocalSplitter.level(samples[$0..<$0 + block]) }
    }

    private func longest(_ flags: [Bool]) -> Int {
        var best = 0, run = 0
        for flag in flags {
            run = flag ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    /// Seconds during which both tones are above −20 dB.
    private func twoBasses(_ samples: [Float]) -> Double {
        let block = Int(0.1 * rate)
        func strength(_ frequency: Double, _ start: Int) -> Double {
            var re = 0.0, im = 0.0
            for n in 0..<block {
                let value = Double(samples[(start + n) * 2])
                re += value * cos(2 * Double.pi * frequency * Double(n) / rate)
                im += value * sin(2 * Double.pi * frequency * Double(n) / rate)
            }
            return 20 * log10(max(1e-9, 2 * (re * re + im * im).squareRoot() / Double(block)))
        }
        let both = stride(from: 0, to: samples.count / 2 - block, by: block)
            .map { strength(60, $0) > -20 && strength(90, $0) > -20 }
        return Double(longest(both)) * 0.1
    }

    private func check(_ name: String, a: TrackMap, b: TrackMap, singsA: Set<Int>, singsB: Set<Int>) throws {
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b), name)
        let span = BridgeRenderer.spans(plan)
        func render(_ one: Sound, _ two: Sound) throws -> BridgeRenderer.Output {
            try XCTUnwrap(BridgeRenderer.mix(plan: plan,
                                             a: stems(a, span.a, singing: singsA, voiceTone: 440, one),
                                             b: stems(b, span.b, singing: singsB, voiceTone: 660, two)), name)
        }
        let full = try render(Sound(voice: true, pad: 220, clicks: true), Sound(voice: true, pad: 330, clicks: true))
        let voices = zip(levels(full.aVoice, 0.01), levels(full.bVoice, 0.01)).map { $0 > -30 && $1 > -30 }
        let together = Double(longest(voices)) * 0.01
        XCTAssertLessThanOrEqual(together, 0.05 + 1e-9, name)
        let silent = longest(levels(full.samples, 0.01).map { $0 < -45 })
        XCTAssertLessThanOrEqual(silent, 15, name)
        let peak = 20 * log10(max(1e-9, full.samples.map { abs($0) }.max() ?? 0))
        XCTAssertLessThanOrEqual(peak, -0.5, name)

        let low = try render(Sound(pad: 60), Sound(pad: 90))
        let bass = twoBasses(low.samples)
        XCTAssertLessThanOrEqual(bass, 60 / a.bpm + 0.1, name)

        let beatStyle = plan.style == .beatMix || plan.style == .voiceOverBeat
        var apart: [Double] = [0]
        if beatStyle {
            // A silent: what clicks are heard are B's, and they belong on A's beats.
            let coming = try render(Sound(), Sound(clicks: true))
            let reach = Int(0.05 * rate)
            apart = []
            for beat in plan.mapOut where beat >= plan.aStart + 2 * plan.bar + 0.1 && beat < plan.aEnd - 0.1 {
                let centre = Int(((beat - coming.aFrom) * rate).rounded())
                var top: Float = 0
                for i in (centre - reach)..<(centre + reach) { top = max(top, abs(coming.samples[i * 2])) }
                XCTAssertGreaterThan(top, 0.02, name)
                var first = centre - reach
                while first < centre + reach && abs(coming.samples[first * 2]) < top / 2 { first += 1 }
                apart.append(abs(Double(first - centre) / rate))
            }
            apart.sort()
            XCTAssertLessThanOrEqual(apart[apart.count / 2], 0.005, name)
            XCTAssertLessThanOrEqual(apart[apart.count - 1], 0.015, name)
        }
        let seconds = levels(full.samples, 1)
        let body = seconds.sorted()[seconds.count / 2]
        let dip = body - (seconds.min() ?? body)
        if beatStyle || plan.style == .acapella { XCTAssertLessThanOrEqual(dip, 6, name) }
        print(String(format: "MIXACCEPT style=%@ voice=%.2f bass=%.1f apart=%.1f dip=%.1f peak=%.1f %@",
                     plan.style.rawValue, together, bass, (apart.last ?? 0) * 1000, dip, peak, name))
    }

    /// The bars of A that `tailSings` of the map helper marks: the eight before the last one.
    private func singingTail(_ map: TrackMap) -> Set<Int> {
        Set(map.voiceTail.indices.filter { map.voiceTail[$0] > MixPlanner4.sing }.map { map.tailFirstBar + $0 })
    }

    func testSixPairs() throws {
        for (one, two) in [(120.0, 121.0), (120, 124), (120, 128), (120, 132), (120, 150), (95, 190)] {
            let a = Mix4Maps.make(bpm: one, tailSings: Array(1...8))
            let b = Mix4Maps.make(bpm: two)
            try check("\(Int(one))/\(Int(two))", a: a, b: b, singsA: singingTail(a), singsB: [])
        }
    }

    func testTheMashupPair() throws {
        let a = Mix4Maps.make(bpm: 120)
        var b = Mix4Maps.make(bpm: 124, headSings: Array(8..<16))
        for i in 0..<b.levelHead.count {
            b.levelHead[i] = i < 16 ? -18 : -12
            b.bars[i].energy = b.levelHead[i]
        }
        try check("mashup 120/124", a: a, b: b, singsA: [], singsB: Set(8..<16))
    }

    /// The complaint of build 1418: "words are cut by the fade". Every sung bar of the leaving song up to where its
    /// words end is heard as loud as in the song, and the coming voice waits for them.
    func testThePlainOverlapKeepsEveryWord() throws {
        var checked = 0
        for tail in [Array(1...8), Array(1...3), Array(2...9), Array(0...10)] {
            for voice in [2, 4, 6] {
                let a = Mix4Maps.make(bpm: 120, tailSings: tail)
                let b = Mix4Maps.make(bpm: 150, headSings: Array(voice..<(voice + 8)))
                let name = "tail \(tail) voice \(voice)"
                let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b), name)
                XCTAssertEqual(plan.style, .soft, name)
                XCTAssertTrue(a.bars.contains { abs($0.start - plan.aStart) < 0.001 }, name)
                let singing = singingTail(a), last = try XCTUnwrap(singing.max())
                let wordsEnd = min(last + 1 < a.bars.count ? a.bars[last + 1].start : a.lastSound,
                                   plan.aEnd - MixPlanner.release)
                let comes = plan.aStart + b.bars[voice].start - plan.bEntry
                XCTAssertGreaterThanOrEqual(comes, wordsEnd - 0.3, name)
                let span = BridgeRenderer.spans(plan)
                let out = try XCTUnwrap(BridgeRenderer.mix(
                    plan: plan, a: stems(a, span.a, singing: singing, voiceTone: 440, Sound(voice: true)),
                    b: stems(b, span.b, singing: [], voiceTone: 660, Sound())), name)
                let whole = Float(20 * log10(0.2 / 2.0.squareRoot()))
                for (i, level) in levels(out.samples, 0.1).enumerated() {
                    let from = out.aFrom + Double(i) * 0.1, to = from + 0.1
                    guard to <= wordsEnd - 0.05,
                          let bar = a.bars.lastIndex(where: { $0.start <= from }), singing.contains(bar),
                          let end = a.bars.lastIndex(where: { $0.start <= to }), singing.contains(end) else { continue }
                    XCTAssertGreaterThan(level, whole - 2, "\(name) at \(from)")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 100, "the words were not looked at")
    }
}
