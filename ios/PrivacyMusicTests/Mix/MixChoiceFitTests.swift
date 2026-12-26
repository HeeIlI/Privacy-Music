import XCTest
@testable import PrivacyMusic

/// A style chosen by name is either what gets planned or refused out loud, never swapped unsaid.
final class MixChoiceFitTests: XCTestCase {
    private func map(bpm: Double) -> TrackMap {
        let bar = 4 * 60 / bpm
        var bars: [TrackMap.Bar] = [], sections: [TrackMap.Section] = []
        for (kind, count) in [(TrackMap.Section.Kind.intro, 8), (.body, 8), (.chorus, 8), (.outro, 8)] {
            sections.append(.init(firstBar: bars.count, barCount: count, kind: kind))
            for _ in 0..<count {
                bars.append(.init(start: Double(bars.count) * bar, energy: kind == .chorus ? -8 : -14, bass: -18,
                                  vocal: 0))
            }
        }
        let end = Double(bars.count) * bar
        return TrackMap(duration: end, firstSound: 0, lastSound: end,
                        beats: (0..<(bars.count * 4)).map { Double($0) * bar / 4 }, downbeatPhase: 0, bpm: bpm,
                        beatConfidence: 0.9, downbeatConfidence: 0.9,
                        phraseStarts: Array(stride(from: 0, to: bars.count, by: 4)), sections: sections, bars: bars,
                        loudness: -12, key: 0, vocalsKnown: true, endsWithFade: false)
    }

    func testAMatchingTempoTakesTheChosenStyle() throws {
        let a = map(bpm: 120), b = map(bpm: 120)
        let base = try XCTUnwrap(MixPlanner.plan(a: a, b: b, style: .soft))
        let change = MixOverride(style: MixStyle.beatMix.rawValue)
        XCTAssertNil(MixEdit.refusal(.beatMix, a: a, b: b))
        XCTAssertEqual(MixEdit.usable(change, a: a, b: b), change)
        XCTAssertEqual(MixEdit.apply(change, to: base, a: a, b: b).style, .beatMix)
    }

    func testTooDifferentTempoRefusesTheBeatMixAndKeepsThePlan() throws {
        let a = map(bpm: 125), b = map(bpm: 150)
        let base = try XCTUnwrap(MixPlanner.plan(a: a, b: b, style: .soft))
        let change = MixOverride(style: MixStyle.beatMix.rawValue)
        XCTAssertEqual(MixEdit.refusal(.beatMix, a: a, b: b), .tempo)
        XCTAssertTrue(MixEdit.usable(change, a: a, b: b).isEmpty)
        XCTAssertEqual(MixEdit.apply(change, to: base, a: a, b: b), base)
    }

    func testThePreferredTransitionHoldsWhereThePairCanCarryIt() {
        let a = map(bpm: 120), b = map(bpm: 120)
        let preferred = MixOverride.preferred(MixStyle.echo.rawValue)
        XCTAssertEqual(MixEdit.effective(saved: MixOverride(), preferred: preferred, a: a, b: b), preferred)
    }

    func testAPreferredTransitionThePairCannotCarryLeavesTheAutomaticMix() {
        let preferred = MixOverride.preferred(MixStyle.beatMix.rawValue)
        let effective = MixEdit.effective(saved: MixOverride(), preferred: preferred, a: map(bpm: 125),
                                          b: map(bpm: 150))
        XCTAssertTrue(effective.isEmpty)
    }

    func testAChoiceMadeByHandBeatsThePreferredOne() {
        let a = map(bpm: 120), b = map(bpm: 120)
        let preferred = MixOverride.preferred(MixStyle.echo.rawValue)
        let own = MixOverride(style: MixStyle.filterDown.rawValue)
        XCTAssertEqual(MixEdit.effective(saved: own, preferred: preferred, a: a, b: b), own)
        let auto = MixOverride(style: MixOverride.auto)
        XCTAssertTrue(MixEdit.effective(saved: auto, preferred: preferred, a: a, b: b).isEmpty)
    }

    func testWhatIsKeptInTheSettingsReadsBack() {
        XCTAssertTrue(MixOverride.preferred("").isEmpty)
        XCTAssertEqual(MixOverride.preferred("voice.bOnA"), MixOverride(voice: .bOnA))
        XCTAssertEqual(MixOverride.preferred("rise"), MixOverride(style: "rise"))
    }

    /// The queue names a later pair from what is saved; the panel and the menu name the next one from the plan.
    func testTheSavedNameIsThePlannedName() throws {
        let a = map(bpm: 120), b = map(bpm: 120)
        let base = try XCTUnwrap(MixPlanner.plan(a: a, b: b, style: .soft))
        for style in [MixStyle.soft, .rise, .beatMix, .echo, .filterDown, .cut]
        where MixEdit.refusal(style, a: a, b: b) == nil {
            let change = MixOverride(style: style.rawValue)
            XCTAssertEqual(change.chipTitle, MixEdit.apply(change, to: base, a: a, b: b).style.title, style.rawValue)
        }
    }
}
