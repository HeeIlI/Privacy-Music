import XCTest
@testable import PrivacyMusic

/// The whole way from two maps to the render of the learned mix. Build 1358 never took it: an unchanged pair was
/// asked whether its changes were nil, which they never are.
@MainActor
final class MixChoiceTests: XCTestCase {
    private let a = Mix4Maps.make(bpm: 120, tailSings: Array(1...8))
    private let b = Mix4Maps.make(bpm: 122)

    /// As the player asks it: the pair's changes come from the store, which has none for this pair.
    private func untouched() -> MixOverride {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        return MixOverrides(file: file)[MixOverrides.pair("first", "second")]
    }

    private func choice(change: MixOverride? = nil, a: TrackMap? = nil, engine4: Bool = true, styles: Bool = true,
                        position: Double = 30, healthy: Bool = true) async -> PlayerController.LearnedChoice {
        await PlayerController.learnedChoice(a: a ?? self.a, b: b, change: change ?? untouched(), engine4: engine4,
                                             styles: styles, position: position, healthy: { healthy },
                                             refusal: { .modelsUnhealthy })
    }

    func testAnOrdinaryPairGetsTheLearnedMix() async throws {
        XCTAssertTrue(MixSettings.eligible(sameAlbum: false, externalRoute: false, repeatOne: false, canMix: true,
                                           length: a.duration, position: 30))
        XCTAssertNotNil(MixPlanner.plan(a: a, b: b, style: .soft))
        let plan = try XCTUnwrap(MixPlanner4.plan(a: a, b: b))
        let taken = await choice()
        XCTAssertEqual(taken, .render(plan))
    }

    func testAPairSetByHandKeepsTheOldMix() async {
        var change = MixOverride()
        change.shift = 1
        let taken = await choice(change: change)
        XCTAssertEqual(taken, .old(.oldMix, [:]))
    }

    func testEveryOtherRefusalSaysWhy() async {
        let off = await choice(engine4: false)
        XCTAssertEqual(off, .old(.oldMix, [:]))
        let plain = await choice(styles: false)
        XCTAssertEqual(plain, .old(.oldMix, [:]))
        var old = a
        old.source = "dsp"
        let unread = await choice(a: old)
        XCTAssertEqual(unread, .old(.mapDSP, ["a": "dsp", "b": "model"]))
        var short = a
        short.beats = []
        let unplanned = await choice(a: short)
        XCTAssertEqual(unplanned, .old(.noPlan4, [:]))
        let late = await choice(position: 170)
        XCTAssertEqual(late, .old(.tooLate, [:]))
        let sick = await choice(healthy: false)
        XCTAssertEqual(sick, .old(.modelsUnhealthy, [:]))
        // While the check is still to come the maps are the plain ones: the reason is the waiting, not them.
        let waiting = await PlayerController.learnedChoice(
            a: old, b: b, change: untouched(), engine4: true, styles: true, position: 30, healthy: { false },
            refusal: { .modelsWaiting })
        XCTAssertEqual(waiting, .old(.modelsWaiting, [:]))
    }
}
