import SwiftUI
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

    @MainActor func testTimeCountsFromTheFirstTickAndNotFromTheTap() {
        let model = PlayerTransition()
        model.miniFrame = CGRect(x: 0, y: 700, width: 360, height: 56)
        model.open()
        XCTAssertEqual(model.progress, 0)
        model.tick(target: 100, duration: 1.0 / 120) // the player is only just built
        XCTAssertEqual(model.progress, 0)
        model.tick(target: 200, duration: 1.0 / 120) // however late, this is the first frame of the way
        XCTAssertGreaterThan(model.progress, 0)
        XCTAssertLessThan(model.progress, 0.2)
        model.tick(target: 300, duration: 1.0 / 120)
        XCTAssertEqual(model.progress, 1)
    }

    @MainActor func testDragWithoutAMeasuredMiniPlayerStillTakesMostOfTheScreen() {
        let model = PlayerTransition()
        model.drag(by: -UIScreen.main.bounds.height * 0.4)
        XCTAssertEqual(model.progress, 0.5, accuracy: 0.001)
    }

    func testCapsuleTracksBothAnchorsAndNeverExtendsPastTheInterpolatedBottom() {
        let screen = CGRect(x: 0, y: 0, width: 393, height: 852)
        for mini in [CGRect(x: 16, y: 694, width: 361, height: 56),
                     CGRect(x: 10, y: 680, width: 373, height: 64)] {
            XCTAssertEqual(PlayerShape(progress: 0, from: mini).frame(in: screen), mini)
            XCTAssertEqual(PlayerShape(progress: 1, from: mini).frame(in: screen), screen)
            for step in 0...100 {
                let t = CGFloat(step) / 100
                let frame = PlayerShape(progress: t, from: mini).frame(in: screen)
                XCTAssertEqual(frame.maxY, mini.maxY + (screen.maxY - mini.maxY) * t, accuracy: 0.001)
                XCTAssertTrue(frame.contains(mini))
            }
        }
        XCTAssertEqual(PlayerShape(progress: 0, from: .zero).frame(in: screen), screen)
    }

    // Two illustrative docks. The simulator is still needed for real font and accessory bounds.
    func testTitleClearsArtAndTransportOnTheWayInAndOut() {
        for side: CGFloat in [32, 40] {
            let start: CGFloat = side == 32 ? 28 : 22
            let left = start + side + 10
            let play: CGFloat = side == 32 ? 305 : 309
            let width = play - 23 - left
            for step in 0...100 {
                let t = CGFloat(step) / 100
                let control = PM.controlTravel(t)
                let size = side + (345 - side) * PM.artTravel(t)
                let x = left + (24 - left) * PM.titleTravel(t)
                let right = x + width + (293 - width) * control
                let button = play + (196.5 - play) * control
                if t < 0.13 { XCTAssertLessThanOrEqual(start + (24 - start) * t + size, x) }
                if t < 0.42 { XCTAssertLessThanOrEqual(right, button - 22 - 16 * control) }
            }
        }
    }
}
