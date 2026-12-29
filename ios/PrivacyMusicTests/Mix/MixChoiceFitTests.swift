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

    /// Each choice of a row's menu is then what the row says, and it changes the sound that is planned.
    func testEveryRowChoiceIsNamedAndHeard() throws {
        let a = map(bpm: 120), b = map(bpm: 120)
        let base = try XCTUnwrap(MixPlanner.plan(a: a, b: b, style: .soft))
        func chosen(_ choice: MixEdit.Choice, _ kind: MixOverride.Kind) -> (MixOverride, MixPlan2) {
            let change = MixEdit.choosing(choice, kind, in: MixOverride(), style: base.style)
            return (change, MixEdit.apply(change, to: base, a: a, b: b))
        }
        let cut = chosen(.hardCut, .volume)
        XCTAssertEqual(MixEdit.volume(cut.0, style: cut.1.style), .hardCut)
        XCTAssertNotEqual(cut.1.a, base.a)
        XCTAssertEqual(MixEdit.volume(chosen(.overlap, .volume).0, style: .soft), .overlap)
        // A cut gets an overlap drawn for it, so the choice is made with the pair's own style.
        let onCut = MixEdit.choosing(.overlap, .volume, in: MixOverride(), style: .cut)
        XCTAssertEqual(MixEdit.volume(onCut, style: .cut), .overlap)
        let swap = chosen(.bassSwap, .bass)
        XCTAssertEqual(MixEdit.bass(swap.1, swap.0), .swap)
        let kept = chosen(.bassKept, .bass)
        XCTAssertEqual(MixEdit.bass(kept.1, kept.0), .kept)
        XCTAssertEqual(kept.1.b.params(at: MixEdit.itemTime(kept.1, .b, x: 0.2)).bass, 0)
        let dip = chosen(.dip, .mid)
        guard case .dip = MixEdit.band(dip.0, .mid, span: MixEdit.span(dip.1), bar: 2) else { return XCTFail("no dip") }
        XCTAssertTrue(MixEdit.choosing(.asIs, .mid, in: dip.0, style: base.style).isEmpty)
    }

    func testARowChoiceLeavesTheSplitVoice() {
        let change = MixEdit.choosing(.dip, .high, in: MixOverride(voice: .bOnA), style: .soft)
        XCTAssertNil(change.voice)
    }

    /// The bass row says what the curves do: one song held back is not a swap.
    func testOnlyTheComingSongHeldBackIsNotCalledASwap() throws {
        let a = map(bpm: 120), b = map(bpm: 120)
        let base = try XCTUnwrap(MixPlanner.plan(a: a, b: b, style: .soft))
        var change = MixOverride()
        change.curves["a.bass"] = [.init(x: 0, y: 1), .init(x: 1, y: 1)]
        change.curves["b.bass"] = [.init(x: 0, y: 0), .init(x: 0.5, y: 0), .init(x: 1, y: 1)]
        XCTAssertEqual(MixEdit.bass(MixEdit.apply(change, to: base, a: a, b: b), change), .comingWaits)
    }

    func testThePresetsOwnEffectIsNamed() throws {
        let a = map(bpm: 120), b = map(bpm: 120)
        let base = try XCTUnwrap(MixPlanner.plan(a: a, b: b, style: .soft))
        XCTAssertEqual(MixEdit.effect(base, MixOverride()), .none)
        let echo = MixOverride(style: MixStyle.echo.rawValue)
        XCTAssertEqual(MixEdit.effect(MixEdit.apply(echo, to: base, a: a, b: b), echo), .echo)
    }
}
