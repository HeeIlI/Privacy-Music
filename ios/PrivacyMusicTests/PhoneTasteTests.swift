import XCTest
@testable import PrivacyMusic

final class PhoneTasteTests: XCTestCase {
    func testMixBalancesSourcesAndExcludesHiddenLocalDuplicateAndVideo() {
        let recent = [Song(id: "local:demo", title: "Demo"), song("a"), song("b")]
        let liked = [song("a"), song("blocked"), song("c"), song("e")]
        let chosen = [Song(id: "video", title: "Video", isVideo: true), song("d")]
        let mixed = TasteMix.weave([recent, liked, chosen], excluding: ["blocked"], limit: 4)
        XCTAssertEqual(mixed.map(\.id), ["a", "c", "d", "b"])
        XCTAssertTrue(TasteMix.weave([recent], excluding: [], limit: 0).isEmpty)
        XCTAssertTrue(TasteMix.weave([[]], excluding: [], limit: 4).isEmpty)
    }

    func testLocalDiscoveryAndCatalogueDeduplication() throws {
        let seed = TasteArtist(name: try XCTUnwrap(TasteArtist.seeds.first).name)
        let neighbours = TasteArtist.neighbours(of: seed)
        XCTAssertFalse(neighbours.isEmpty)
        XCTAssertFalse(neighbours.contains(seed))
        let artist = ArtistItem(browseId: "UC123", name: seed.name.uppercased(), subtitle: "", thumbnail: "art")
        let other = Song(id: "two", title: "Title", artists: [NameRef(name: "Guest", id: "UC456")])
        let shelves = [Shelf(items: [.artist(artist), .artist(artist), .song(other)], style: .list)]
        let found = TasteArtist.catalogue(shelves)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(try XCTUnwrap(found.first).matches(seed))
        XCTAssertEqual(TasteArtist.catalogue(shelves, includeCredits: true).map(\.browseID), ["UC123", "UC456"])
        XCTAssertEqual(TasteArtist.unique(found + [seed, TasteArtist(name: "Alias", browseID: "UC123")]), found)
    }

    @MainActor func testProfileIsolationAndMutuallyExclusivePinHide() async throws {
        let suite = "test.taste." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var profile = "first"
        let taste = PhoneTaste(defaults: defaults, currentProfile: { profile })
        let a = song("a"), b = song("b")
        taste.togglePin(a)
        taste.toggleHidden(a)
        XCTAssertFalse(taste.isPinned(a.id))
        XCTAssertTrue(taste.isHidden(a.id))
        taste.togglePin(a)
        taste.toggleHidden(b)
        taste.setArtists([TasteArtist(name: "Band")])
        profile = "second"
        taste.reload()
        XCTAssertTrue(taste.artists.isEmpty && taste.pins.isEmpty && taste.hidden.isEmpty)
        taste.togglePin(b)
        profile = "first"
        taste.reload()
        XCTAssertEqual(taste.pins, [a])
        XCTAssertEqual(taste.hidden, [b])
        XCTAssertEqual(taste.artists.map(\.name), ["Band"])
        taste.togglePin(a)
        taste.setArtists([], restoring: [b.id])
        XCTAssertTrue(taste.pins.isEmpty && taste.hidden.isEmpty && taste.artists.isEmpty)
    }

    func testNameKeyIgnoresHowYouTubeWritesIt() {
        let key = ArtistName.key("Billie Eilish")
        for other in ["billie\u{00A0}eilish", "Billie Eilish - Topic", "  BILLIE   EILISH ", "Billie\u{200B} Eilish"] {
            XCTAssertEqual(ArtistName.key(other), key, other)
        }
        XCTAssertNotEqual(ArtistName.key("Billie Eilish & Khalid"), key)
        XCTAssertEqual(ArtistName.key("ROSALÍA"), ArtistName.key("Rosalia"))
    }

    func testOneChannelUnderTwoNamesIsOneArtist() {
        let original = TasteArtist(name: "Billie Eilish", browseID: "UCx")
        let localised = TasteArtist(name: "Біллі Ейліш", browseID: "UCx", thumbnail: "art")
        XCTAssertTrue(original.matches(localised))
        XCTAssertEqual(TasteArtist.unique([original, localised]),
                       [TasteArtist(name: "Billie Eilish", browseID: "UCx", thumbnail: "art")])
    }

    func testPageOfTheExpectedChannelIsAcceptedInAnyLanguage() {
        let artist = TasteArtist(name: "Billie Eilish", browseID: "UCx")
        XCTAssertTrue(artist.accepts(PageHeader(title: "Біллі Ейліш", kind: .artist, browseId: "UCx")))
        XCTAssertFalse(artist.accepts(PageHeader(title: "Біллі Ейліш", kind: .artist, browseId: "UCy")))
    }

    func testResolutionUsesTheTopCardThenTheArtistFilterAndNeverHidesAFailure() async {
        let card = Shelf(items: [.artist(ArtistItem(browseId: "UC1", name: "Solo", subtitle: "", thumbnail: "p"))],
                         style: .list, isTopResult: true)
        let top = await TasteArtist(name: "Solo").resolve(search: { _, filtered in filtered ? [] : [card] },
                                                          missing: MissingArtists())
        guard case .found(let first) = top else { return XCTFail("top card") }
        XCTAssertEqual(first.browseID, "UC1")

        let filtered = await TasteArtist(name: "Solo").resolve(search: { _, filtered in filtered ? [card] : [] },
                                                               missing: MissingArtists())
        guard case .found(let second) = filtered else { return XCTFail("artist filter") }
        XCTAssertEqual(second.thumbnail, "p")

        let missing = MissingArtists()
        let failed = await TasteArtist(name: "Solo").resolve(search: { _, _ in throw URLError(.timedOut) },
                                                             missing: missing)
        guard case .failed = failed else { return XCTFail("a timeout is not 'not found'") }
        let remembered = await missing.contains("solo")
        XCTAssertFalse(remembered)

        let none = await TasteArtist(name: "Solo").resolve(search: { _, _ in [] }, missing: missing)
        guard case .notFound = none else { return XCTFail("nothing found") }
        let negative = await missing.contains("solo")
        XCTAssertTrue(negative)
    }

    func testPageAndCardsShowTheNameTheSongsCarry() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ArtistNameStore(file: dir.appendingPathComponent("names.json"))
        let track = Song(id: "s", title: "S", artists: [NameRef(name: "Billie Eilish", id: "UCx")])
        let page = Page(header: PageHeader(title: "Біллі Ейліш", kind: .artist),
                        shelves: [Shelf(items: [.song(track)], style: .list)])
        XCTAssertEqual(store.apply(page, channel: "UCx").header?.title, "Billie Eilish")
        let card = Shelf(items: [.artist(ArtistItem(browseId: "UCx", name: "Біллі Ейліш", subtitle: "", thumbnail: nil))],
                         style: .list)
        guard case .artist(let shown) = try XCTUnwrap(store.apply([card]).first?.items.first) else { return XCTFail() }
        XCTAssertEqual(shown.name, "Billie Eilish")
    }

    private func song(_ id: String) -> Song { Song(id: id, title: id) }
}
