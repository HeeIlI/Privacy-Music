import XCTest
@testable import PrivacyMusic

final class PlayerColumnTests: XCTestCase {
    func testClosedCoverWindowDoesNotMountNeighboursAndReopensOnTheNewSong() {
        for i in 0..<5 {
            XCTAssertEqual(CoverWindow.indices(current: i, count: 5, wraps: true, closed: true), [i])
        }
        XCTAssertEqual(CoverWindow.indices(current: 4, count: 5, wraps: true, closed: false), [3, 4, 0, 1])
        XCTAssertTrue(CoverWindow.indices(current: 0, count: 0, wraps: false, closed: true).isEmpty)
    }

    private let heights = PlayerColumn.Heights(header: 44, title: 50, timeline: 28, transport: 60, bottom: 44)

    func testColumnFillsTheScreenWithoutNegativeGaps() {
        for size in [CGSize(width: 375, height: 647), CGSize(width: 393, height: 759), CGSize(width: 430, height: 839)] {
            let frames = PlayerColumn.frames(size: size, heights: heights)
            XCTAssertLessThanOrEqual(frames.cover, size.width - 2 * PD.playerMargin)
            XCTAssertEqual(frames.bottom + heights.bottom + frames.used[5], size.height, accuracy: 0.5)
            for (used, base) in zip(frames.used, PlayerColumn.gaps) { XCTAssertGreaterThanOrEqual(used, base) }
            for index in 1...4 { XCTAssertLessThanOrEqual(frames.used[index], 2 * PlayerColumn.gaps[index] + 0.5) }
        }
    }

    func testTallPhoneGivesTheCoverTheFullWidth() {
        let frames = PlayerColumn.frames(size: CGSize(width: 393, height: 759), heights: heights)
        XCTAssertEqual(frames.cover, 393 - 48, accuracy: 0.5)
    }

    func testTimelineAndTransportStayOneBlock() {
        for size in [CGSize(width: 375, height: 647), CGSize(width: 393, height: 759), CGSize(width: 430, height: 839)] {
            let frames = PlayerColumn.frames(size: size, heights: heights)
            XCTAssertEqual(frames.used[2] - frames.used[1], 2, accuracy: 0.01)
            XCTAssertLessThanOrEqual(frames.used[1], 24)
            XCTAssertEqual(frames.used[3], 16)
            XCTAssertEqual(frames.used[4], 28)
        }
    }

    func testScrubIsRelativeAndClamped() {
        XCTAssertEqual(ScrubModel.dragged(from: 120, by: 75, width: 300, duration: 240), 180, accuracy: 0.01)
        XCTAssertEqual(ScrubModel.dragged(from: 10, by: -300, width: 300, duration: 240), 0, accuracy: 0.01)
        XCTAssertEqual(ScrubModel.tapped(150, width: 300, duration: 240), 120, accuracy: 0.01)
        XCTAssertEqual(ScrubModel.tapped(400, width: 300, duration: 240), 240, accuracy: 0.01)
    }

    func testCoverWindow() {
        XCTAssertEqual(CoverWindow.indices(current: 0, count: 5, wraps: false), [0, 1, 2])
        XCTAssertEqual(CoverWindow.indices(current: 4, count: 5, wraps: false), [3, 4])
        XCTAssertEqual(CoverWindow.indices(current: 0, count: 5, wraps: true), [4, 0, 1, 2])
        XCTAssertEqual(CoverWindow.indices(current: 1, count: 2, wraps: true), [0, 1])
        XCTAssertEqual(CoverWindow.indices(current: 0, count: 0, wraps: true), [])
    }
}
