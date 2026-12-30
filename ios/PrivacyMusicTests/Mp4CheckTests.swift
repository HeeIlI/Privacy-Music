import XCTest
@testable import PrivacyMusic

final class Mp4CheckTests: XCTestCase {
    private func fixture() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Mp4CheckTests.self)
            .url(forResource: "fmp4-sidx-40s", withExtension: "m4a", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func write(_ data: Data) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try data.write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    func testWholeFileCutFileAndWrongLength() throws {
        let data = try fixture()
        XCTAssertNil(Mp4Check.whole(try write(data), total: data.count, stated: 40.02))
        XCTAssertEqual(Mp4Check.whole(try write(data.dropLast(1024)), total: data.count, stated: nil), .size)
        XCTAssertEqual(Mp4Check.whole(try write(data), total: data.count, stated: 45), .length)
        let junk = Data(repeating: 7, count: 4096)
        XCTAssertEqual(Mp4Check.whole(try write(junk), total: junk.count, stated: nil), .parse)
    }

    @MainActor
    func testADownloadIsReplacedOnlyByAWholeFile() throws {
        let old = try write(Data([1, 2, 3]))
        let bad = try write(Data(repeating: 7, count: 4096))
        XCTAssertFalse(Downloads.swapIn(bad, for: old, total: 4096, recording: "sound"))
        XCTAssertEqual(try Data(contentsOf: old), Data([1, 2, 3]))
        let data = try fixture()
        XCTAssertTrue(Downloads.swapIn(try write(data), for: old, total: data.count, recording: "sound"))
        XCTAssertEqual(try Data(contentsOf: old), data)
        XCTAssertEqual(OfflineAudio.recording(of: old), "sound")
    }

    func testTwoFetchesOfOneSongHaveTheirOwnTemporaryNames() {
        let file = TripCache.directory.appendingPathComponent("abc.m4a")
        XCTAssertNotEqual(TripCache.temporary(for: file), TripCache.temporary(for: file))
    }
}
