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
            DiagRecord(line: "12-23 19:00:00 song by=tap ms=800 result=ok src=stream tag=ab"),
            DiagRecord(line: "12-23 19:00:05 song by=tap ms=9000 result=ok src=stream tag=cd"),
            DiagRecord(line: "12-23 19:00:06 song by=auto ms=20 result=ok src=ready tag=ef"),
            DiagRecord(line: "12-23 19:00:07 song by=next ms=100 result=skipped src=- tag=gh"),
            DiagRecord(line: "12-23 19:00:09 fail login=false reason=two words"),
            DiagRecord(line: "12-23 19:00:10 system thermal=2"),
            DiagRecord(line: "12-23 19:00:11 stall ms=2500"),
        ].compactMap { $0 }
        let summary = DiagSummary(records)
        XCTAssertEqual(summary.failures, 1)
        XCTAssertEqual(summary.slow, 1)
        XCTAssertEqual(summary.median, 800)
        XCTAssertEqual(summary.readyMedian, 20, "a buffered song must not hide a slow one")
        XCTAssertEqual(summary.unheard, 1)
        XCTAssertEqual(summary.worstStart?.when, "23.12 19:00")
        XCTAssertEqual(summary.stalls, [2500])
        XCTAssertEqual(summary.thermal, 2)
        XCTAssertEqual(summary.exits, 0)
    }

    func testAnUpdateKeepsTheJournalAndCountsEachBuildApart() {
        let first = DiagLog(salt: "a", journal: DiagJournal(folder: folder))
        first.add("session", ["build": "1"])
        first.add("launch", ["build": "1"])
        first.add("fail", ["reason": "x"])
        first.journal?.flush()

        let second = DiagLog(salt: "b", journal: DiagJournal(folder: folder))
        second.add("session", ["build": "2"])
        second.add("song", ["ms": "900", "result": "ok", "src": "stream"])
        let parts = DiagSummary.report(of: second, build: "2")
        XCTAssertEqual(parts.summary.failures, 0)
        XCTAssertEqual(parts.summary.cold, [900])
        XCTAssertEqual(parts.older.failures, 1)
        second.journal?.flush()

        let third = DiagLog(salt: "c", journal: DiagJournal(folder: folder))
        third.add("session", ["build": "2"])
        XCTAssertEqual(DiagSummary.report(of: third, build: "2").summary.cold, [900], "a restart keeps this build's")
    }

    func testTheCutOfTheJournalKeepsTheLaunchAndItsBuild() {
        let lines = ["12-25 10:00:00 session build=7", "aaaa", "bbbb"]
        XCTAssertEqual(DiagJournal.newest(lines, limit: 10), [lines[0], "aaaa", "bbbb"])
    }

    func testTheSummaryOfABuildLeavesOlderTroublesAside() {
        func records(_ lines: [String]) -> [DiagRecord] { lines.compactMap { DiagRecord(line: "12-25 10:00:00 " + $0) } }
        let earlier = records(["launch build=1", "hitch worst_ms=400", "launch build=2", "exit was=playing",
                               "hitch worst_ms=60"])
        let parts = DiagSummary.split(earlier: earlier, now: records(["exit was=active", "hang ms=300"]), build: "2")
        let mine = DiagSummary(parts.mine), older = DiagSummary(parts.older)
        XCTAssertEqual(mine.hitches, [60])
        XCTAssertEqual(mine.hangs, [300])
        XCTAssertEqual(mine.exits, 1, "the second launch of build 2 found the first one gone")
        XCTAssertEqual(older.hitches, [400])
        XCTAssertEqual(older.exits, 1, "the first launch of build 2 found build 1 gone")
    }
}
