import XCTest
@testable import PrivacyMusic

final class PlayerArtistTests: XCTestCase {
    private let song = Song(id: "aaaaaaaaaa1", title: "Song", artists: [NameRef(name: "Billie Eilish", id: "UC1")],
                            album: NameRef(name: "Test", id: "MPRE1"))

    func testArtistAndAlbumFollowTappedTrackEvenWhenCreditsAreStale() throws {
        let stale = Song(id: "bbbbbbbbbb2", title: "Other", artists: [NameRef(name: "Lana Del Rey", id: "UC2")])
        let artist = try XCTUnwrap(PlayerCredit(.artist, track: song.track, credits: stale))
        XCTAssertEqual(artist.name, "Billie Eilish")
        XCTAssertEqual(artist.channel, "UC1")
        XCTAssertFalse(artist.artist.accepts(PageHeader(title: "Lana Del Rey", kind: .artist)))
        XCTAssertEqual(PlayerCredit(.album, track: song.track)?.channel, "MPRE1")
    }

    func testMissingChannelUsesExactNameAndUnknownHasNoButton() throws {
        var track = song.track
        track.artistID = nil
        track.artists = nil
        let credit = try XCTUnwrap(PlayerCredit(.artist, track: track))
        XCTAssertNil(credit.channel)
        XCTAssertTrue(credit.artist.accepts(PageHeader(title: "  BILLIE EILISH ", kind: .artist)))
        track.artist = "   "
        XCTAssertNil(PlayerCredit(.artist, track: track))
        XCTAssertEqual(PlayerCredit(.artist, track: track, credits: song)?.channel, "UC1")
    }

    func testPrivateAndImportedTracksStayLocal() throws {
        let credit = try XCTUnwrap(PlayerCredit(.artist, track: song.track))
        XCTAssertTrue(credit.useLocal(offline: true))
        XCTAssertFalse(credit.useLocal(offline: false))
        var local = song.track
        local.videoId = nil
        XCTAssertTrue(try XCTUnwrap(PlayerCredit(.artist, track: local)).useLocal(offline: false))
        XCTAssertTrue(credit.matches(local))
        local.artistID = "UC2"
        XCTAssertFalse(credit.matches(local))
    }

    func testCommaInStageNameIsNotAnArtistSeparator() throws {
        var duo = song
        duo.artists = [NameRef(name: "Tyler, The Creator", id: "UC3"), NameRef(name: "Guest", id: "UC4")]
        let credit = try XCTUnwrap(PlayerCredit(.artist, track: duo.track, credits: duo))
        XCTAssertEqual(credit.name, "Tyler, The Creator")
        XCTAssertEqual(credit.channel, "UC3")
    }

    func testEveryPerformerIsACandidateWithItsOwnChannel() throws {
        var duo = song
        duo.artists = [NameRef(name: "The Weeknd", id: "UC1"), NameRef(name: "Future", id: "UC2")]
        let credit = try XCTUnwrap(PlayerCredit(.artist, track: duo.track))
        XCTAssertEqual(credit.people.map(\.name), ["The Weeknd", "Future"])
        XCTAssertEqual(credit.people.map(\.browseID), ["UC1", "UC2"])
        XCTAssertTrue(credit.people[0].accepts(PageHeader(title: "The Weeknd", kind: .artist)))
    }

    func testWholeLabelWinsOverSplitting() async {
        let found = await ArtistCandidates.resolve("Tyler, The Creator") { name in
            [ArtistItem(browseId: "UC3", name: name, subtitle: "", thumbnail: nil)]
        }
        XCTAssertEqual(found.map(\.name), ["Tyler, The Creator"])
    }

    func testJoinedLabelIsSplitWhenTheWholeIsNotFound() async {
        var asked: [String] = []
        let found = await ArtistCandidates.resolve("The Weeknd, Future") { name in
            asked.append(name)
            return name.contains(",") ? [] : [ArtistItem(browseId: "UC" + name, name: name, subtitle: "", thumbnail: nil)]
        }
        XCTAssertEqual(found.map(\.name), ["The Weeknd", "Future"])
        XCTAssertEqual(asked, ["The Weeknd, Future", "The Weeknd", "Future"])
    }

    func testEarlierSavedTracksStillDecode() throws {
        let old = #"{"id":"yt:a","title":"t","fileName":"","hasCover":false,"addedAt":0}"#
        let track = try JSONDecoder().decode(Track.self, from: Data(old.utf8))
        XCTAssertNil(track.artists)
        XCTAssertNil(track.videoType)
    }
}
