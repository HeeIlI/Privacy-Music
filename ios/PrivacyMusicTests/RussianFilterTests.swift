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

    /// Owner 23.12 (IMG_1024): «егор крид» in search. Every spelling and every row of that screen is hidden by the
    /// built-in list or the language; Ukrainian songs stay.
    func testEgorKreedSearchIsHiddenInEverySpelling() {
        let filter = RussianFilter(defaults: defaults, listed: RussianFilter.builtIn(Bundle(for: PlayerController.self)))
        filter.enabled = true
        let artist = Item.artist(ArtistItem(browseId: "UCW0m-ZQqxy4DgtiEZm7ryPg", name: "Егор Крид", subtitle: "", thumbnail: nil))
        XCTAssertEqual(filter.reason(artist), .list)
        XCTAssertEqual(filter.reason(song("k1", "We Gotta Get Love", by: "ЕГОР КРИД")), .list)
        XCTAssertEqual(filter.reason(song("k2", "PUSSY BOY", by: "EGOR KREED")), .list)
        XCTAssertEqual(filter.reason(song("k3", "Coco L'Eau", by: "Unknown", channel: "UCZeinbsBPa37qf4HPj_w-lw")), .list)
        XCTAssertEqual(filter.reason(song("k4", "Риски", by: "Дора", with: [NameRef(name: "ЕГОР КРИД", id: nil)])), .list)
        XCTAssertEqual(filter.reason(Song(id: "k5", title: "Миллион алых роз", artists: [])), .language)
        XCTAssertEqual(filter.reason(Song(id: "k6", title: "милый ублюдок", artists: [])), .language)
        let album = Item.album(AlbumItem(browseId: "MPREb_k", title: "Холостяк", subtitle: "Альбом • Егор Крид • 2015", thumbnail: nil))
        XCTAssertEqual(filter.reason(album), .list)
        for (i, title) in ["Стефанія", "Обійми", "Їжачок", "Вона", "Шум"].enumerated() {
            XCTAssertNil(filter.reason(song("ua\(i)", title, by: ["Kalush Orchestra", "Океан Ельзи", "Сестри Feel", "KAZKA", "Go_A"][i])), title)
        }
    }

    func testSwitchingOnTurnsBothKindsOnAndTheLastOneOffTurnsItOff() {
        let filter = RussianFilter(defaults: defaults, listed: [])
        filter.enabled = true
        filter.languageOn = false
        XCTAssertTrue(filter.enabled)
        XCTAssertFalse(filter.languageOn)
        XCTAssertTrue(filter.artistsOn)
        filter.artistsOn = false
        XCTAssertFalse(filter.enabled)
        filter.enabled = true
        XCTAssertTrue(filter.languageOn)
        XCTAssertTrue(filter.artistsOn)
    }

    /// Owner 23.12 (IMG_1027): the filter was on with both kinds off, so it hid nothing.
    func testOnWithBothKindsOffCountsAsBothOn() {
        defaults.set(true, forKey: RussianFilter.enabledKey)
        defaults.set(false, forKey: RussianFilter.languageKey)
        defaults.set(false, forKey: RussianFilter.artistsKey)
        let filter = RussianFilter(defaults: defaults, listed: [])
        XCTAssertTrue(filter.languageOn)
        XCTAssertTrue(filter.artistsOn)
        XCTAssertEqual(filter.reason(song("r3", "Я тебя люблю")), .language)
    }

    /// A launch before the first unlock reads the switch as off. The verdict follows the stored switch later on.
    func testSwitchIsReadEachTimeNotKeptFromLaunch() {
        let filter = RussianFilter(defaults: defaults, listed: [])
        XCTAssertNil(filter.reason(song("r1", "Я тебя люблю")))
        defaults.set(true, forKey: RussianFilter.enabledKey)
        XCTAssertEqual(filter.reason(song("r2", "Я тебя люблю")), .language)
    }
}

