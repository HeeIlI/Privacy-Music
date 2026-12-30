import XCTest
@testable import PrivacyMusic

@MainActor
final class HeartPickerTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 393, height: 852)

    private func library() throws -> (MusicLibrary, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (MusicLibrary(directory: directory), directory)
    }

    func testChoicesStartWithLikedThenFourNewest() {
        let lists = [3, 6, 1, 5, 2, 4].map { UserPlaylist(id: "p\($0)", name: "P\($0)", created: 0, modified: Int64($0)) }
        let choices = HeartPickerModel.choices(lists, liked: "L")
        XCTAssertEqual(choices.map(\.id), ["", "p6", "p5", "p4", "p3"])
        XCTAssertEqual(choices.first?.name, "L")
    }

    func testNoPlaylistsGivesOnlyLiked() {
        XCTAssertEqual(HeartPickerModel.choices([], liked: "L"), [HeartChoice(id: "", name: "L")])
    }

    func testRowHitTest() {
        let frames = [0: CGRect(x: 0, y: 0, width: 300, height: 52), 1: CGRect(x: 0, y: 52, width: 300, height: 52)]
        XCTAssertEqual(HeartPickerModel.row(at: CGPoint(x: 10, y: 60), in: frames), 1)
        XCTAssertNil(HeartPickerModel.row(at: CGPoint(x: 10, y: 200), in: frames))
        XCTAssertNil(HeartPickerModel.row(at: CGPoint(x: 400, y: 10), in: frames))
    }

    private func origin(heartY: CGFloat, height: CGFloat) -> CGPoint {
        HeartPickerModel.origin(panel: CGSize(width: 300, height: height),
                                heart: CGRect(x: 330, y: heartY, width: 44, height: 44), bounds: bounds, margin: 16)
    }

    func testOriginAboveRightAligned() {
        XCTAssertEqual(origin(heartY: 470, height: 300), CGPoint(x: 77, y: 162))
    }

    func testOriginFlipsBelowWhenNoRoom() {
        XCTAssertEqual(origin(heartY: 100, height: 300), CGPoint(x: 77, y: 152))
    }

    func testOriginClampsWhenTallerThanBoth() {
        XCTAssertEqual(origin(heartY: 400, height: 800), CGPoint(x: 77, y: 36))
    }

    func testApplyTogglesLikedAndPlaylist() throws {
        let (music, directory) = try library()
        defer { try? FileManager.default.removeItem(at: directory) }
        let song = Song(id: "aaaaaaaaaaa", title: "A")
        XCTAssertTrue(HeartPickerModel.apply("", song: song, music: music))
        XCTAssertTrue(music.isLiked(song.id))
        XCTAssertFalse(HeartPickerModel.apply("", song: song, music: music))
        XCTAssertFalse(music.isLiked(song.id))

        let list = music.createPlaylist("Road")
        XCTAssertTrue(HeartPickerModel.apply(list.id, song: song, music: music))
        XCTAssertTrue(music.inPlaylist(song.id, list.id))
        XCTAssertFalse(HeartPickerModel.apply(list.id, song: song, music: music))
        XCTAssertFalse(music.inPlaylist(song.id, list.id))
        XCTAssertTrue(music.liked.isEmpty)
    }
}
