import XCTest
@testable import PrivacyMusic

/// A map as the learned analysis makes it: a perfect grid, voice given bar by bar from the end and from the start.
enum Mix4Maps {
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

    func testTenPercentApartIsAcapella() throws {
        let a = Mix4Maps.make(bpm: 120, tailSings: Array(1...8))
        let b = Mix4Maps.make(bpm: 132)
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .acapella)
        XCTAssertGreaterThanOrEqual(plan.mapOut.count, 8)
    }

    func testFarTemposEchoIntoTheFirstLoudBar() throws {
        let a = Mix4Maps.make(bpm: 120)
        let b = Mix4Maps.make(bpm: 150, quietHead: 3)
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        XCTAssertEqual(plan.style, .echo)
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
        XCTAssertEqual(try XCTUnwrap(MixPlanner4.plan(a: a, b: far)).style, .echo)
    }

    func testAlbumsAndOldMapsAreLeftAlone() {
        let a = Mix4Maps.make(), b = Mix4Maps.make()
        XCTAssertNil(MixPlanner4.plan(a: a, b: b, context: MixContext(sameAlbum: true)))
        var old = b
        old.source = "dsp"
        XCTAssertNil(MixPlanner4.plan(a: a, b: old))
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
