import XCTest
@testable import PrivacyMusic

final class PlayerTransitionTests: XCTestCase {
    @MainActor func testHostStartsEmptyAndIgnoresRedundantClose() {
        let model = PlayerTransition()
        XCTAssertFalse(model.mounted)
        model.close()
        XCTAssertFalse(model.mounted)
        XCTAssertFalse(model.shown)
    }

    func testFlightIsBoundedSymmetricAndStopsAtTheTarget() {
        for v in [-5.0, 0, 1, 3, 100] {
            let samples = (0...100).map { PM.flight(CGFloat($0) / 100, tangent: CGFloat(v)) }
            XCTAssertEqual(samples.first, 0)
            XCTAssertEqual(samples.last, 1)
            XCTAssertEqual(samples, samples.sorted())
            XCTAssertLessThan(1 - samples[99], 0.001)
        }
        XCTAssertEqual(PM.flight(0.5, tangent: 0), 0.5)
        XCTAssertGreaterThan(PM.flight(0.5, tangent: 1), 0.5)
    }

    @MainActor func testDragReversalAndRelease() {
        let model = PlayerTransition()
        model.miniFrame = CGRect(x: 0, y: 700, width: 360, height: 56)
        model.drag(by: -350)
        XCTAssertEqual(model.progress, 0.5)
        model.drag(by: -140)
        XCTAssertEqual(model.progress, 0.2, accuracy: 0.001)
        model.endDrag(velocity: -900)
        XCTAssertTrue(model.shown)
        model.drag(by: 70)
        XCTAssertEqual(model.progress, 0.1, accuracy: 0.001)
        model.drag(by: 700)
        model.endDrag(velocity: 900)
        XCTAssertFalse(model.mounted)
        model.open()
        model.open()
        model.close()
        XCTAssertFalse(model.mounted)
    }
}
