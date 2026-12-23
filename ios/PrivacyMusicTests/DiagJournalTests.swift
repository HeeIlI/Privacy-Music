import XCTest
@testable import PrivacyMusic

final class DiagJournalTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func testTheLogSurvivesARestartWithoutTitlesOrAddresses() {
        let first = DiagLog(salt: "a", journal: DiagJournal(folder: folder))
        first.add("fail", ["reason": "https://rr1.googlevideo.com/x", "title": "Secret Song"])
        first.journal?.flush()

        let second = DiagLog(salt: "b", journal: DiagJournal(folder: folder))
        let report = second.report(header: ["h"], titles: true)
        XCTAssertTrue(report.contains("[earlier launches]"))
        XCTAssertTrue(report.contains("fail reason=removed"))
        XCTAssertFalse(report.contains("Secret"))
        XCTAssertEqual(second.records.map(\.kind), ["fail"])

        second.clear()
        XCTAssertTrue(second.records.isEmpty)
    }

    func testOnlyTheNewestLinesAreKept() {
        XCTAssertEqual(DiagJournal.newest(["aaaa", "bbbb", "cccc"], limit: 10), ["bbbb", "cccc"])
    }

    func testSummaryCountsWhatWentWrong() {
        let records = [
            DiagRecord(line: "12-23 19:00:00 started ms=800 tag=ab"),
            DiagRecord(line: "12-23 19:00:05 started ms=9000 tag=cd"),
            DiagRecord(line: "12-23 19:00:09 fail login=false reason=two words"),
            DiagRecord(line: "12-23 19:00:10 system thermal=2"),
            DiagRecord(line: "12-23 19:00:11 stall ms=2500"),
        ].compactMap { $0 }
        let summary = DiagSummary(records)
        XCTAssertEqual(summary.failures, 1)
        XCTAssertEqual(summary.slow, 1)
        XCTAssertEqual(summary.median, 800)
        XCTAssertEqual(summary.stalls, [2500])
        XCTAssertEqual(summary.thermal, 2)
        XCTAssertEqual(summary.exits, 0)
    }
}
