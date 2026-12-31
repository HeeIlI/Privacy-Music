import XCTest
@testable import PrivacyMusic

final class InstantFetchTests: XCTestCase {
    func testContiguousStopsAtAGap() {
        XCTAssertEqual(InstantFetch.contiguous([0...9, 20...29, 10...19]), 30)
        XCTAssertEqual(InstantFetch.contiguous([0...9, 11...20]), 10)
    }

    func testHeadHoldsIndexAndTwoSeconds() {
        XCTAssertEqual(InstantFetch.headBytes(indexEnd: 1311, bitrate: 130_000), 1312 + 32_500)
    }

    func testHeadForASlowLinkIsLongerAndCapped() {
        XCTAssertEqual(InstantFetch.headBytes(indexEnd: 1311, bitrate: 130_000, seconds: 6), 1312 + 97_500)
        XCTAssertEqual(InstantFetch.headBytes(indexEnd: 1311, bitrate: 320_000, seconds: 6), 1312 + 112 * 1024)
    }

    func testPaceCarriesWhereThePlayerIs() {
        let pace = InstantFetch.Pace()
        XCTAssertFalse(pace.hurried)
        pace.setPosition(12.5)
        pace.hurry()
        XCTAssertEqual(pace.position, 12.5)
        XCTAssertTrue(pace.hurried)
    }

    func testAnotherClientsAddressMustBeTheSameFile() {
        let head = URL(string: "https://rr1.googlevideo.com/videoplayback?c=VISIONOS&itag=140")!
        func other(_ itag: String, _ length: Int?) -> StreamResolver.Resolved {
            StreamResolver.Resolved(url: URL(string: "https://rr1.googlevideo.com/videoplayback?c=TVHTML5&itag=\(itag)")!,
                                    expires: .distantFuture, duration: nil, contentLength: length)
        }
        XCTAssertTrue(InstantFetch.sameFile(head: 1000, headURL: head, other: other("140", 1000)))
        XCTAssertFalse(InstantFetch.sameFile(head: 1000, headURL: head, other: other("141", 1000)))
        XCTAssertFalse(InstantFetch.sameFile(head: 1000, headURL: head, other: other("140", 999)))
        XCTAssertFalse(InstantFetch.sameFile(head: 1000, headURL: head, other: other("140", nil)))
    }

    func testBytesWrittenTwiceDoNotCountTwice() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let head = InstantFetch.Head(file: dir.appendingPathComponent("head.m4a"), dir: dir, seconds: 2,
                                     data: Data(count: 100), total: 1000, ms: 1, cached: false, audio: 16_250)
        let store = try InstantStore(head: head)
        try await store.write(Data(count: 50), at: 100)
        try await store.write(Data(count: 50), at: 100)
        let contiguous = await store.contiguous
        XCTAssertEqual(contiguous, 150)
        await store.close()
    }

    func testLoadedSecondsCountsOnlySound() {
        XCTAssertEqual(InstantFetch.loadedSeconds(bytes: 34 * 1024, header: 1_300, audio: 16_250), 2.06, accuracy: 0.1)
        XCTAssertEqual(InstantFetch.loadedSeconds(bytes: 100, header: 1_300, audio: 16_250), 0)
    }

    func testOnlyALongHoleIsReported() {
        XCTAssertFalse(PlayerController.shouldReportDropout(gapMs: 13, silentMs: 0))
        XCTAssertTrue(PlayerController.shouldReportDropout(gapMs: 220, silentMs: 0))
        XCTAssertTrue(PlayerController.shouldReportDropout(gapMs: 0, silentMs: 60))
    }

    func testTheFirstReasonAgainstAnInstantStartIsNamed() {
        func why(retry: Bool = false, saver: Bool = false, off: Bool = false) -> String {
            PlayerController.instantSkipReason(noLength: false, retry: retry, position: 0, paused: false, airplay: false,
                                               saver: saver, lowData: false, off: off, cacheLimit: false)
        }
        XCTAssertEqual(why(retry: true, saver: true), "retry")
        XCTAssertEqual(why(saver: true, off: true), "saver")
        XCTAssertEqual(why(off: true), "off")
        XCTAssertEqual(why(), "noCacheFile")
    }

    func testALongerPrefixIsSkippedOnlyWhenTheWholeFileComesInTime() {
        XCTAssertFalse(PlayerController.skipLonger(wholeEta: nil, left: 6))
        XCTAssertTrue(PlayerController.skipLonger(wholeEta: 0.2, left: 5.9))
        XCTAssertFalse(PlayerController.skipLonger(wholeEta: 2, left: 5.9))
    }
}
