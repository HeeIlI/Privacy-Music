import XCTest
@testable import PrivacyMusic

final class RussianFilterTests: XCTestCase {
    private let suite = "russian-filter-tests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func filter(_ listed: [RussianFilter.Listed] = [.init(c: "UC-list", n: ["Listed Band"])],
                        on: Bool = true) -> RussianFilter {
        let filter = RussianFilter(defaults: defaults, listed: listed)
        filter.enabled = on
        return filter
    }

    private func song(_ id: String, _ title: String, by name: String = "Singer", channel: String? = nil,
                      with others: [NameRef] = []) -> Song {
        Song(id: id, title: title, artists: [NameRef(name: name, id: channel)] + others)
    }

    func testRussianSongsAreHidden() {
        let filter = filter()
        XCTAssertEqual(filter.reason(song("1", "Я тебя люблю")), .language)
        XCTAssertEqual(filter.reason(song("2", "Это любовь")), .language)
        XCTAssertEqual(filter.reason(song("3", "Ещё")), .language)
        XCTAssertEqual(filter.reason(song("4", "English title", by: "Listed Band")), .list)
        XCTAssertEqual(filter.reason(song("5", "Song", by: "Other name", channel: "UC-list")), .list)
        XCTAssertEqual(filter.reason(song("6", "Пісня", by: "Гурт", with: [NameRef(name: "Listed Band", id: nil)])), .joint)
    }

    func testNeighbouringLanguagesStay() {
        let filter = filter()
        let allowed = ["Паралельні", "Секунда", "Ой у лузі червона калина", "Купалінка", "Ўсё будзе добра", "Любов",
                       "Қазақстан әні", "Љубав је све", "Moya"]
        for (i, title) in allowed.enumerated() { XCTAssertNil(filter.reason(song("a\(i)", title)), title) }
        XCTAssertNil(filter.reason(song("en", "Shape of You", by: "Океан Ельзи")))
    }

    /// Belarusian has ы too: a short title without ў or і is a known false hit, cured by «Allow».
    func testManualAllowAndHide() {
        let filter = filter()
        let belarusian = song("by", "Магутны Божа")
        XCTAssertEqual(filter.reason(belarusian), .language)
        filter.setRule("s:by", title: belarusian.title, hide: false)
        XCTAssertNil(filter.reason(belarusian))

        let listed = song("l", "Song", by: "Listed Band")
        filter.setRule(RussianFilter.key(artist: "Listed Band", channel: nil), title: "Listed Band", hide: false)
        XCTAssertNil(filter.reason(listed))

        filter.setRule("s:x", title: "Fine song", hide: true)
        XCTAssertEqual(filter.reason(song("x", "Fine song")), .manual)
        XCTAssertEqual(RussianFilter(defaults: defaults, listed: []).rules.count, 3, "exceptions survive a restart")
    }

    func testTwoSwitches() {
        let filter = filter()
        filter.languageOn = false
        XCTAssertNil(filter.reason(song("1", "Это любовь")))
        XCTAssertEqual(filter.reason(song("2", "Song", by: "Listed Band")), .list)
        filter.languageOn = true
        filter.artistsOn = false
        XCTAssertNil(filter.reason(song("3", "Song", by: "Listed Band")))
        XCTAssertEqual(filter.reason(song("4", "Это любовь")), .language)
        filter.enabled = false
        XCTAssertNil(filter.reason(song("5", "Это любовь")))
    }

    func testQueueSkipsHiddenButKeepsTheTappedSong() {
        let filter = filter()
        let tracks = [song("1", "One"), song("2", "Это любовь"), song("3", "Three"), song("4", "Ещё")].map(\.track)
        let auto = filter.queue(tracks, keeping: 0)
        XCTAssertEqual(auto.tracks.map(\.videoId), ["1", "3"])
        XCTAssertEqual(auto.start, 0)
        let tapped = filter.queue(tracks, keeping: 3)
        XCTAssertEqual(tapped.tracks.map(\.videoId), ["1", "3", "4"])
        XCTAssertEqual(tapped.start, 2)
    }

    func testCountsCarryNoNames() {
        let filter = filter()
        _ = filter.reason(song("1", "Это любовь"))
        _ = filter.reason(song("1", "Это любовь"))
        XCTAssertEqual(filter.counts, [.language: 1])
    }
}
