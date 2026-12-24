import XCTest
@testable import PrivacyMusic

final class ShuffleSpreadTests: XCTestCase {
    /// A seeded generator (SplitMix64), so a failure can be repeated.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func tracks(_ count: Int, artists: Int) -> [Track] {
        (0..<count).map { i in
            Track(id: "yt:\(i)", title: "\(i)", artist: "Artist \(i % artists)", album: nil, duration: 100, fileName: "",
                  hasCover: false, addedAt: Date(timeIntervalSince1970: 0), videoId: "v\(i)")
        }
    }

    func testNoArtistTwiceInFourAndTheFirstStays() {
        let list = tracks(40, artists: 10)
        let keys = list.map(ShuffleSpread.artistKey)
        for seed in 0..<100 {
            var generator = Seeded(state: UInt64(seed))
            let order = ShuffleSpread.order(list, first: 7, recent: [], using: &generator)
            XCTAssertEqual(order.first, 7)
            XCTAssertEqual(order.sorted(), Array(0..<40), "a permutation, nothing lost")
            XCTAssertEqual(ShuffleSpread.violations(order, keys: keys), 0, "seed \(seed)")
        }
    }

    func testOneArtistStillEnds() {
        let order = ShuffleSpread.order(tracks(12, artists: 1), first: 0, recent: [])
        XCTAssertEqual(order.sorted(), Array(0..<12))
    }

    func testWhatWasJustHeardWaitsForTheSecondHalf() {
        let list = tracks(40, artists: 40)
        let recent = (10..<20).map { "v\($0)" }
        for seed in 0..<30 {
            var generator = Seeded(state: UInt64(seed))
            let order = ShuffleSpread.order(list, first: 0, recent: recent, using: &generator)
            XCTAssertTrue(order.prefix(20).allSatisfy { !(10..<20).contains($0) }, "seed \(seed)")
        }
        XCTAssertFalse((10..<20).contains(ShuffleSpread.start(list, recent: recent)))
    }

    /// Shuffle runs on the main thread: a long queue of few artists must not freeze the screen.
    func testALongQueueOfFewArtistsIsQuick() {
        for artists in [1, 2, 500] {
            let list = tracks(2000, artists: artists)
            let began = Date()
            let order = ShuffleSpread.order(list, first: 3, recent: [])
            XCTAssertLessThan(Date().timeIntervalSince(began), 2, "\(artists) artists")
            XCTAssertEqual(order.sorted(), Array(0..<2000))
            XCTAssertEqual(order.first, 3)
        }
    }

    func testShortQueues() {
        XCTAssertEqual(ShuffleSpread.order([], first: 0, recent: []), [])
        XCTAssertEqual(ShuffleSpread.order(tracks(1, artists: 1), first: 0, recent: []), [0])
    }
}
