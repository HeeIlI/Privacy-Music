import XCTest
@testable import PrivacyMusic

/// A map as the learned analysis makes it: a perfect grid, voice given bar by bar from the end and from the start.
enum Mix4Maps {
    static let cMajor: [Float] = [6, 1, 2, 1, 4, 3, 1, 5, 1, 2, 1, 1]

    static func make(bpm: Double = 120, seconds: Double = 180, tailSings: [Int] = [], headSings: [Int] = [],
                     quietHead: Int = 0) -> TrackMap {
        let beat = 60 / bpm, bar = 4 * beat
        let beats = (0..<Int(seconds / beat)).map { Double($0) * beat }
        let starts = stride(from: 0, to: beats.count - 3, by: 4).map { beats[$0] }
        let bars = starts.map { TrackMap.Bar(start: $0, energy: -12, bass: -18, vocal: -1) }
        var map = TrackMap(duration: seconds, firstSound: 0, lastSound: seconds - 0.1, beats: beats, downbeatPhase: 0,
                           bpm: bpm, beatConfidence: 1, downbeatConfidence: 1, phraseStarts: [0], sections: [],
                           bars: bars, loudness: -12, key: nil, vocalsKnown: true, endsWithFade: false)
        map.source = "model"
        let headCount = starts.filter { $0 < 60 }.count
        let tailFirst = starts.firstIndex { $0 >= map.lastSound - 60 } ?? 0
        map.tailFirstBar = tailFirst
        let tailCount = starts.count - tailFirst
        // `tailSings` counts back from the last bar (0 = the last one).
        map.voiceTail = (0..<tailCount).map { tailSings.contains(tailCount - 1 - $0) ? 0 : -40 }
        map.voiceHead = (0..<headCount).map { headSings.contains($0) ? 0 : -40 }
        map.levelHead = (0..<headCount).map { $0 < quietHead ? -30 : -12 }
        map.bodyLevel = -12
        map.chromaHead = Array(repeating: cMajor, count: headCount)
        map.chromaTail = Array(repeating: cMajor, count: tailCount)
        map.musicLowTail = Array(repeating: -12, count: tailCount)
        return map
    }
}

final class MixPlanner4Tests: XCTestCase {
    func testCloseTemposCarryTheVoiceOverTheBeat() throws {
        let a = Mix4Maps.make(bpm: 120, tailSings: Array(1...8))
        let b = Mix4Maps.make(bpm: 122)
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .voiceOverBeat)
        XCTAssertTrue(a.barTimes.contains(plan.aEnd))
        XCTAssertEqual(plan.aEnd - plan.aStart, 16, accuracy: 0.01)
        XCTAssertEqual(plan.voiceB, 0)
        XCTAssertGreaterThanOrEqual(plan.mapOut.count, 32)
        XCTAssertEqual(plan.mapOut.count, plan.mapIn.count)
    }

    func testDoubleTempoKeepsTheComingSongAtItsSpeed() throws {
        for (one, two) in [(95.0, 190.0), (190.0, 95.0)] {
            let a = Mix4Maps.make(bpm: one, tailSings: Array(1...8))
            let b = Mix4Maps.make(bpm: two)
            let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
            XCTAssertEqual(plan.mapIn[8] - plan.mapIn[0], plan.mapOut[8] - plan.mapOut[0], accuracy: 0.05)
        }
    }

    func testTenPercentApartIsAcapella() throws {
        let a = Mix4Maps.make(bpm: 120, tailSings: Array(1...8))
        let b = Mix4Maps.make(bpm: 132)
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .acapella)
        XCTAssertGreaterThanOrEqual(plan.mapOut.count, 8)
    }

    func testFarTemposGoSoftPastTheQuietIntro() throws {
        let a = Mix4Maps.make(bpm: 120)
        let b = Mix4Maps.make(bpm: 150, quietHead: 3)
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .soft)
        XCTAssertEqual(plan.bEntry, b.bars[3].start, accuracy: 0.001)
    }

    func testClashingKeysDropTheVoiceStyles() throws {
        var a = Mix4Maps.make(bpm: 120, tailSings: Array(1...8))
        var b = Mix4Maps.make(bpm: 122)
        a.key = 0
        b.key = 6
        XCTAssertEqual(try XCTUnwrap(MixPlanner4.plan(a: a, b: b)).style, .beatMix)
        var far = Mix4Maps.make(bpm: 132)
        far.key = 6
        XCTAssertEqual(try XCTUnwrap(MixPlanner4.plan(a: a, b: far)).style, .soft)
    }

    /// B jumps by 6 dB on its bar 16 and sings in the eight bars before it.
    private func dropping(bpm: Double = 124) -> TrackMap {
        var b = Mix4Maps.make(bpm: bpm, headSings: Array(8..<16))
        for i in 0..<b.levelHead.count {
            b.levelHead[i] = i < 16 ? -18 : -12
            b.bars[i].energy = b.levelHead[i]
        }
        return b
    }

    func testWordsOfTheComingSongOverTheLeavingOne() throws {
        let a = Mix4Maps.make(bpm: 120), b = dropping()
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .mashupWords)
        XCTAssertEqual(plan.bDrop, b.bars[16].start, accuracy: 0.001)
        XCTAssertEqual(plan.bFrom, b.bars[8].start, accuracy: 0.001)
        XCTAssertTrue(a.barTimes.contains(plan.aEnd))
    }

    func testNoMashupAcrossATritoneOrALeakingVoice() throws {
        let a = Mix4Maps.make(bpm: 120)
        var b = dropping()
        b.chromaHead = b.chromaHead.map { chroma in (0..<12).map { chroma[($0 + 6) % 12] } }
        XCTAssertNotEqual(try XCTUnwrap(MixPlanner4.plan(a: a, b: b)).style, .mashupWords)
        var leaking = dropping()
        leaking.voiceBleed = -10
        XCTAssertNotEqual(try XCTUnwrap(MixPlanner4.plan(a: a, b: leaking)).style, .mashupWords)
    }

    func testNoMashupWhenTheComingBarsAreTwiceAsLong() {
        let a = Mix4Maps.make(bpm: 120)
        var b = dropping()
        // The tracker missed every other downbeat of B: its "bars" are two bars long.
        b.bars = stride(from: 0, to: b.bars.count, by: 2).map { b.bars[$0] }
        b.voiceHead = Array(b.voiceHead.prefix(b.bars.count))
        b.levelHead = Array(b.levelHead.prefix(b.bars.count))
        b.chromaHead = Array(b.chromaHead.prefix(b.bars.count))
        XCTAssertNotEqual(MixPlanner4.plan(a: a, b: b)?.style, .mashupWords)
    }

    func testNoDropButAChorusGivesAMashup() throws {
        let a = Mix4Maps.make(bpm: 120)
        var b = Mix4Maps.make(bpm: 124, headSings: Array(8..<24))
        // +1.5 dB on bar 16: no drop.
        for i in 0..<b.levelHead.count {
            b.levelHead[i] = i < 16 ? -13.5 : -12
            b.bars[i].energy = b.levelHead[i]
        }
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .mashupWords)
        XCTAssertEqual(plan.reason, "chorus")
        XCTAssertEqual(plan.bDrop, b.bars[16].start, accuracy: 0.001)
    }

    func testWordsOneSemitoneAwayAreMoved() throws {
        let a = Mix4Maps.make(bpm: 120)
        var b = dropping()
        b.chromaHead = b.chromaHead.map { c in (0..<12).map { c[($0 + 11) % 12] } }   // B a semitone up
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .mashupWords)
        XCTAssertEqual(abs(plan.shift), 1)
    }

    /// A window never starts inside a sung line.
    func testTheWindowDoesNotCutIntoASungLine() throws {
        let quiet = Mix4Maps.make(bpm: 120)
        let count = quiet.voiceTail.count
        var sung = quiet
        sung.voiceTail = sung.voiceTail.map { _ in 0 }
        XCTAssertNil(MixPlanner4.plan(a: sung, b: dropping(), voice: .bOnA))
        let gap = count - 20
        sung.voiceTail[gap] = -40
        let plan = try XCTUnwrap(MixPlanner4.plan(a: sung, b: dropping(), voice: .bOnA))
        // Right after the quiet bar, where A's voice leaves.
        XCTAssertEqual(plan.aStart, sung.bars[sung.tailFirstBar + gap + 1].start, accuracy: 0.001)
    }

    func testTheComingSongIsNotEnteredNearItsEnd() {
        let table: [(duration: Double, entry: Double, onlyDrop: Bool, late: Bool)] = [
            (200, 79, false, false), (200, 81, false, true), (200, 81, true, true),
            (100, 41, false, true), (100, 41, true, false),
        ]
        var map = Mix4Maps.make()
        for row in table {
            map.duration = row.duration
            XCTAssertEqual(map.entersTooLate(row.entry, onlyDrop: row.onlyDrop), row.late, "\(row)")
        }
    }

    func testNoWordsOverAStop() throws {
        var a = Mix4Maps.make(bpm: 120)
        a.musicLowTail = a.musicLowTail.map { _ in -40 }
        XCTAssertNotEqual(try XCTUnwrap(MixPlanner4.plan(a: a, b: dropping())).style, .mashupWords)
    }

    func testAlbumsAndOldMapsAreLeftAlone() {
        let a = Mix4Maps.make(), b = Mix4Maps.make()
        XCTAssertNil(MixPlanner4.plan(a: a, b: b, context: MixContext(sameAlbum: true)))
        var old = b
        old.source = "dsp"
        XCTAssertNil(MixPlanner4.plan(a: a, b: old))
    }

    func testAChosenVoiceGivesOnlyThatVoiceOrNothing() throws {
        let quiet = Mix4Maps.make(bpm: 120)
        XCTAssertEqual(try XCTUnwrap(MixPlanner4.plan(a: quiet, b: dropping(), voice: .bOnA)).style, .mashupWords)
        let singing = Mix4Maps.make(bpm: 120, tailSings: Array(1...8))
        let over = try XCTUnwrap(MixPlanner4.plan(a: singing, b: Mix4Maps.make(bpm: 122), voice: .aOnB))
        XCTAssertEqual(over.style, .voiceOverBeat)
        // Too far apart in tempo, and nothing sung to lay over: no plan instead of another style.
        XCTAssertNil(MixPlanner4.plan(a: singing, b: Mix4Maps.make(bpm: 150), voice: .aOnB))
        XCTAssertNil(MixPlanner4.plan(a: quiet, b: Mix4Maps.make(bpm: 122), voice: .aOnB))
        XCTAssertNil(MixPlanner4.plan(a: quiet, b: Mix4Maps.make(bpm: 122), voice: .bOnA))
    }

    /// Phrases of four bars that begin on bars 1, 5, 9…, as the analysis lists them (with the first and last bar).
    private func phrased(_ map: TrackMap, offset: Int) -> TrackMap {
        var map = map
        map.phraseStarts = Set(Array(stride(from: offset, to: map.bars.count, by: 4)) + [0, map.bars.count - 1]).sorted()
        return map
    }

    func testTheMixStartsWithAPhrase() throws {
        for offset in 0..<4 {
            let a = phrased(Mix4Maps.make(bpm: 120), offset: offset)
            let pairs = [(dropping(), MixStyle4.mashupWords), (Mix4Maps.make(bpm: 122), .beatMix),
                         (Mix4Maps.make(bpm: 150), .soft)]
            for (b, style) in pairs {
                let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
                XCTAssertEqual(plan.style, style)
                let bar = try XCTUnwrap(a.bars.firstIndex { abs($0.start - plan.aStart) < 0.001 }, "\(style)")
                if style != .soft { XCTAssertEqual(bar % 4, offset, "\(style)") }
            }
        }
        XCTAssertEqual(Mix4Maps.make().phraseFit(0), 0, "one known phrase is no grid")
    }

    func testClashingKeysMeetWhereTheDrumsAre() throws {
        var a = Mix4Maps.make(bpm: 120), b = Mix4Maps.make(bpm: 122)
        a.key = 0
        b.key = 6
        // B's bars 8…15 are drums alone.
        for i in 8..<16 { b.chromaHead[i] = [Float](repeating: 1, count: 12) }
        XCTAssertEqual(MixPlanner4.melody(b.chromaHead, 8, 8), 0, accuracy: 0.001)
        let plain = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan(plain, enters: b), 0)
        for i in a.chromaTail.indices { a.chromaTail[i] = [9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] }
        for i in 0..<8 { b.chromaHead[i] = [0, 0, 0, 0, 0, 0, 9, 0, 0, 0, 0, 0] }
        XCTAssertEqual(plan(try XCTUnwrap(MixPlanner4.plan(a: a, b: b)), enters: b), 8)
    }

    private func plan(_ plan: MixPlan4, enters b: TrackMap) -> Int? {
        b.bars.firstIndex { abs($0.start - plan.bEntry) < 0.001 }
    }

    func testThePlainOverlapKeepsTheLastWords() throws {
        let a = Mix4Maps.make(bpm: 120, tailSings: Array(0...10)), b = Mix4Maps.make(bpm: 150)
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .soft)
        XCTAssertEqual(try XCTUnwrap(plan.hold), plan.aEnd - MixPlanner.release, accuracy: 0.001)
        XCTAssertNil(try XCTUnwrap(MixPlanner4.plan(a: Mix4Maps.make(bpm: 120), b: b)).hold)
    }

    func testInvariantsOnManyPairs() {
        var random: UInt32 = 42
        func next(_ limit: Int) -> Int {
            random = random &* 1664525 &+ 1013904223
            return Int(random >> 8) % limit
        }
        for _ in 0..<200 {
            let a = Mix4Maps.make(bpm: 90 + Double(next(60)), seconds: 90 + Double(next(120)),
                                  tailSings: (0..<30).filter { _ in next(2) == 0 })
            let b = Mix4Maps.make(bpm: 90 + Double(next(60)), headSings: (0..<30).filter { _ in next(3) == 0 },
                                  quietHead: next(4))
            guard let plan = MixPlanner4.plan(a: a, b: b) else { continue }
            XCTAssertLessThanOrEqual(plan.aEnd, a.lastSound + 0.1)
            XCTAssertLessThan(plan.aStart, plan.aEnd)
            XCTAssertTrue(b.barTimes.contains(plan.bEntry))
            if plan.style == .voiceOverBeat || plan.style == .acapella { XCTAssertEqual(plan.voiceB, 0) }
        }
    }
}
