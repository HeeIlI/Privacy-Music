import XCTest
@testable import PrivacyMusic

/// PF0: how long one person listened to one artist, from this phone's own plays only.
final class ArtistBondTests: XCTestCase {
    private let hour: Int64 = 3_600_000
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return calendar
    }

    private func at(_ year: Int, _ month: Int, _ day: Int) -> Int64 {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        return Int64(date.timeIntervalSince1970 * 1000)
    }

    private func song(_ id: String, _ artists: [(String, String?)], duration: Int = 200) -> Song {
        Song(id: id, title: id, artists: artists.map { NameRef(name: $0.0, id: $0.1) }, duration: duration)
    }

    private func bonds(_ ms: Int64) -> ArtistBond? {
        let songs = ["a": song("a", [("Mira", nil)])]
        return ArtistBonds.compute(plays: [PlayRecord(song: "a", at: at(2026, 3, 3), ms: ms)], songs: songs,
                                   now: at(2026, 12, 1), calendar: calendar)[ArtistName.key("Mira")]
    }

    func testRingsAtTheirHours() {
        XCTAssertEqual(bonds(10 * hour - 60_000)?.ring, ArtistBond.Ring.none)
        XCTAssertEqual(bonds(10 * hour)?.ring, .steady)
        XCTAssertEqual(bonds(50 * hour)?.ring, .devoted)
        XCTAssertEqual(bonds(150 * hour)?.ring, .loyal)
    }

    func testProgressWithinTheCurrentSegment() {
        XCTAssertEqual(bonds(10 * hour)!.progress, 0, accuracy: 0.001)
        XCTAssertEqual(bonds(30 * hour)!.progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(bonds(5 * hour)!.progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(bonds(150 * hour)!.progress, 1, accuracy: 0.001)
        XCTAssertEqual(bonds(400 * hour)!.progress, 1, accuracy: 0.001)
    }

    func testTwoNamesOfOneChannelAreOneArtist() {
        let songs = ["a": song("a", [("Billie Eilish", "UC1")]), "b": song("b", [("Біллі Ейліш", "UC1")])]
        let plays = [PlayRecord(song: "a", at: at(2026, 3, 3), ms: 6 * hour),
                     PlayRecord(song: "b", at: at(2026, 3, 4), ms: 5 * hour)]
        let found = ArtistBonds.compute(plays: plays, songs: songs, now: at(2026, 4, 1), calendar: calendar)
        XCTAssertEqual(found[ArtistName.key("Billie Eilish")]?.ms, 11 * hour)
        XCTAssertEqual(found[ArtistName.key("Біллі Ейліш")], found[ArtistName.key("Billie Eilish")])
        XCTAssertEqual(found["channel:UC1"]?.days, 2)
    }

    func testADuetCountsForBothAndShortStartsAreNotPlays() {
        let songs = ["a": song("a", [("Mira", nil), ("North", nil)])]
        let plays = [PlayRecord(song: "a", at: at(2026, 3, 3), ms: 29_000),
                     PlayRecord(song: "a", at: at(2026, 3, 3) + 1, ms: 31_000)]
        let found = ArtistBonds.compute(plays: plays, songs: songs, now: at(2026, 4, 1), calendar: calendar)
        for name in ["Mira", "North"] {
            let bond = found[ArtistName.key(name)]
            XCTAssertEqual(bond?.ms, 60_000, name)
            XCTAssertEqual(bond?.plays, 1, name)
            XCTAssertEqual(bond?.days, 1, name)
            XCTAssertEqual(bond?.topSongID, "a", name)
            XCTAssertEqual(bond?.topSongPlays, 1, name)
            XCTAssertEqual(bond?.since, at(2026, 3, 3), name)
        }
    }

    func testMonthsNeedFiveHoursAndComeNewestFirst() {
        let songs = ["a": song("a", [("Mira", nil)]), "b": song("b", [("North", nil)])]
        let plays = [PlayRecord(song: "a", at: at(2026, 10, 3), ms: 5 * hour - 60_000),
                     PlayRecord(song: "b", at: at(2026, 11, 3), ms: 6 * hour),
                     PlayRecord(song: "a", at: at(2026, 12, 3), ms: 7 * hour),
                     PlayRecord(song: "b", at: at(2026, 12, 4), ms: 2 * hour)]
        let months = ArtistBonds.monthly(plays: plays, songs: songs, calendar: calendar)
        XCTAssertEqual(months.map(\.month), [12, 11])
        XCTAssertEqual(months.map(\.name), ["Mira", "North"])
        XCTAssertEqual(months.first?.ms, 7 * hour)
    }

    func testEmptyHistoryGivesNothing() {
        XCTAssertTrue(ArtistBonds.compute(plays: [], songs: [:], now: 1, calendar: calendar).isEmpty)
        XCTAssertTrue(ArtistBonds.monthly(plays: [], songs: [:], calendar: calendar).isEmpty)
    }

    func testTwentyThousandPlaysAreQuick() {
        let songs = Dictionary(uniqueKeysWithValues: (0..<500).map {
            ("s\($0)", song("s\($0)", [("Artist \($0 % 60)", "UC\($0 % 60)")]))
        })
        let start = at(2025, 1, 1)
        let plays = (0..<20_000).map { PlayRecord(song: "s\($0 % 500)", at: start + Int64($0) * 1_800_000, ms: 180_000) }
        let began = Date()
        _ = ArtistBonds.compute(plays: plays, songs: songs, now: at(2026, 12, 1), calendar: calendar)
        _ = ArtistBonds.monthly(plays: plays, songs: songs, calendar: calendar)
        // The simulator build is unoptimised: this only catches a quadratic mistake.
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
    }

    @MainActor func testOneArtistUnderSeveralCreditsStandsOnce() {
        let songs = ["a": song("a", [("The Weeknd", "UC1")]), "b": song("b", [("The Weeknd - Topic", nil)]),
                     "c": song("c", [("The Weeknd, Someone Else", nil)])]
        let plays = ["a", "b", "c"].map { PlayRecord(song: $0, at: at(2026, 3, 3), ms: hour) }
        let month = StatsView.calc(plays: plays, songs: songs, days: 30, now: at(2026, 3, 4))
        XCTAssertEqual(month.artists.map(\.0).filter { $0.hasPrefix("The Weeknd") }.count, 1)
        XCTAssertEqual(month.artists.first?.1, 3 * hour)
        XCTAssertEqual(month.artists.count, 2)
    }

    @MainActor func testADuetNameStaysOneArtist() {
        for channel in ["UC2", nil] {
            let songs = ["a": song("a", [("Nico & Vinz", channel)])]
            let plays = [PlayRecord(song: "a", at: at(2026, 3, 3), ms: hour)]
            XCTAssertEqual(StatsView.calc(plays: plays, songs: songs, days: 30, now: at(2026, 3, 4)).artists.map(\.0),
                           ["Nico & Vinz"])
            let found = ArtistBonds.compute(plays: plays, songs: songs, now: at(2026, 3, 4), calendar: calendar)
            XCTAssertEqual(found[ArtistName.key("Nico & Vinz")]?.ms, hour)
            XCTAssertNil(found[ArtistName.key("Nico")])
        }
    }

    @MainActor func testAPairOfKnownArtistsCountsForBoth() {
        let songs = ["a": song("a", [("Ada", "UC3")]), "b": song("b", [("Bo", "UC4")]), "c": song("c", [("Ada & Bo", nil)])]
        let plays = [PlayRecord(song: "c", at: at(2026, 3, 3), ms: hour)]
        let artists = StatsView.calc(plays: plays, songs: songs, days: 30, now: at(2026, 3, 4)).artists
        XCTAssertEqual(artists.map(\.0).sorted(), ["Ada", "Bo"])
    }

    func testUnderAnHourShowsMinutes() {
        XCTAssertEqual(Bonds.heard(5 * 60_000), T("{0} хв", 5))
        XCTAssertEqual(Bonds.heard(20_000), T("{0} хв", 1))
        XCTAssertEqual(Bonds.heard(2 * hour), T("{0} год", 2))
        XCTAssertNil(Bonds.heard(0))
    }
}
