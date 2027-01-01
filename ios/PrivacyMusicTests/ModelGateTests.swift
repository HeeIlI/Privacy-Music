@testable import PrivacyMusic
import XCTest

final class ModelGateTests: XCTestCase {
    private actor Count {
        private var inside = 0
        private(set) var most = 0
        private(set) var done = 0

        func up() {
            inside += 1
            most = max(most, inside)
        }

        func down() {
            inside -= 1
            done += 1
        }
    }

    func testOneModelJobAtATimeAndEveryJobGetsItsTurn() async {
        let gate = ModelGate()
        let count = Count()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await gate.enter()
                    await count.up()
                    try? await Task.sleep(nanoseconds: 2_000_000)
                    await count.down()
                    await gate.leave()
                }
            }
        }
        let most = await count.most, done = await count.done
        XCTAssertEqual(most, 1)
        XCTAssertEqual(done, 8)
    }

    func testTheGateNamesWhoIsInside() async {
        let gate = ModelGate()
        await gate.enter("one")
        let second = Task { await gate.enter("two") }
        let first = await gate.holder
        XCTAssertEqual(first, "one")
        await gate.leave()
        await second.value
        let next = await gate.holder
        XCTAssertEqual(next, "two")
        await gate.leave()
        let none = await gate.holder
        XCTAssertNil(none)
    }
}

final class ModelLimitsTests: XCTestCase {
    func testAnHourLongSetIsNotReadWholeForTheModels() {
        XCTAssertFalse(AudioPCM.tooLong(899))
        XCTAssertTrue(AudioPCM.tooLong(3600))
        // A header that says nothing usable does not switch the models off.
        XCTAssertFalse(AudioPCM.tooLong(.nan))
        XCTAssertFalse(AudioPCM.tooLong(0))
    }
}
