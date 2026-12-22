import XCTest
@testable import PrivacyMusic

final class PolishTests: XCTestCase {
    func testPerformerWithoutALinkIsKept() throws {
        let runs: [JSONObj] = [["text": "Tame Impala"], ["text": " • "], ["text": "7:48"]]
        let row: JSONObj = ["musicResponsiveListItemRenderer": [
            "playlistItemData": ["videoId": "x"],
            "flexColumns": [
                ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Let It Happen"]]]]],
                ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": runs]]]]] as JSONObj]
        let song = try XCTUnwrap(YTParser.item(row)?.song)
        XCTAssertEqual(song.artists.map(\.name), ["Tame Impala"])
        XCTAssertEqual(song.duration, 468)
    }
}
