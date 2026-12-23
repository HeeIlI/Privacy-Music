import XCTest
@testable import PrivacyMusic

final class PolishTests: XCTestCase {
    func testPerformerWithoutALinkIsKept() throws {
        let title: JSONObj = ["runs": [["text": "Let It Happen"]]]
        let runs: [JSONObj] = [["text": "Tame Impala"], ["text": " • "], ["text": "7:48"]]
        let details: JSONObj = ["runs": runs]
        let columns: [JSONObj] = [["musicResponsiveListItemFlexColumnRenderer": ["text": title] as JSONObj],
                                  ["musicResponsiveListItemFlexColumnRenderer": ["text": details] as JSONObj]]
        let renderer: JSONObj = ["playlistItemData": ["videoId": "x"], "flexColumns": columns]
        let row: JSONObj = ["musicResponsiveListItemRenderer": renderer]
        let song = try XCTUnwrap(YTParser.item(row)?.song)
        XCTAssertEqual(song.artists.map(\.name), ["Tame Impala"])
        XCTAssertEqual(song.duration, 468)
    }
}
