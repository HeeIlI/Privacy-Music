import XCTest
@testable import PrivacyMusic

final class TrackMapTests: XCTestCase {
    private func sample() -> TrackMap {
        TrackMap(duration: 180, firstSound: 0.1, lastSound: 179, beats: [0.5, 1], downbeatPhase: 0, bpm: 120,
                 beatConfidence: 0.9, downbeatConfidence: 0.8, phraseStarts: [0, 4],
                 sections: [.init(firstBar: 0, barCount: 4, kind: .intro)],
                 bars: [.init(start: 0.5, energy: -12, bass: -18, vocal: -1)], loudness: -11, key: nil,
                 vocalsKnown: false, endsWithFade: false)
    }

    func testCodableRoundTrip() throws {
        let map = sample()
        XCTAssertEqual(try JSONDecoder().decode(TrackMap.self, from: JSONEncoder().encode(map)), map)
    }

    func testStoreEvictsOldest() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TrackMapStore(folder: folder, limit: 2)
        store.save(sample(), for: "one")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)],
                                              ofItemAtPath: store.url(for: "one").path)
        store.save(sample(), for: "two")
        store.save(sample(), for: "/a path/with spaces.m4a")
        XCTAssertNil(store.map(for: "one"))
        XCTAssertNotNil(store.map(for: "two"))
        XCTAssertNotNil(store.map(for: "/a path/with spaces.m4a"))
    }

    func testOlderVersionIsDropped() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TrackMapStore(folder: folder)
        var map = sample()
        map.version = 1
        store.save(map, for: "old")
        XCTAssertNil(store.map(for: "old"))
    }
}
