import XCTest
@testable import PrivacyMusic

final class SearchSectionsTests: XCTestCase {
    func testMoodsAreTheFirstGridOfButtons() throws {
        let json = """
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":
        {"contents":[{"gridRenderer":{"items":[{"musicNavigationButtonRenderer":{"buttonText":{"runs":[{"text":"Chill"}]},
        "clickCommand":{"browseEndpoint":{"browseId":"FEmusic_moods_and_genres_category","params":"abc"}}}}]}},
        {"gridRenderer":{"items":[{"musicNavigationButtonRenderer":{"buttonText":{"runs":[{"text":"Pop"}]},
        "clickCommand":{"browseEndpoint":{"browseId":"x"}}}}]}}]}}}}]}}}
        """
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(YTParser.moods(object),
                       [MoodLink(title: "Chill", browseId: "FEmusic_moods_and_genres_category", params: "abc")])
    }

    func testSavedSectionsExpire() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertTrue(SearchSections.fresh(now.addingTimeInterval(-3600), life: SearchSections.chartLife, now: now))
        XCTAssertFalse(SearchSections.fresh(now.addingTimeInterval(-13 * 3600), life: SearchSections.chartLife, now: now))
    }

    func testReleasesAreOfThisYearAndTopArtistsComeFromPlays() {
        let old = Item.album(AlbumItem(browseId: "a", playlistId: nil, title: "Old", subtitle: "Album • 2019", thumbnail: nil))
        let new = Item.album(AlbumItem(browseId: "b", playlistId: nil, title: "New", subtitle: "Single • 2033", thumbnail: nil))
        // 2 000 000 000 is May 2033.
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertEqual(SearchSections.newRelease([Shelf(title: nil, items: [old, new], style: .carousel)], now: now)?.id, new.id)
        XCTAssertNil(SearchSections.newRelease([Shelf(title: nil, items: [old], style: .carousel)], now: now))

        let song = Song(id: "s", title: "s", artists: [NameRef(name: "A", id: "UC1")], thumbnail: nil)
        let plays = [PlayRecord(song: "s", at: 1, ms: 40_000), PlayRecord(song: "missing", at: 2, ms: 40_000)]
        XCTAssertEqual(SearchSections.topChannels(plays: plays, songs: ["s": song]), ["UC1"])
    }

    func testNewReleasesAskFiveArtistsAtATime() {
        let channels = (1...7).map { "UC\($0)" }
        XCTAssertEqual(SearchSections.turns(channels), [Array(channels[0..<5]), ["UC6", "UC7"]])
        XCTAssertTrue(SearchSections.turns([]).isEmpty)
    }
}
