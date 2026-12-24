import AVFoundation
import XCTest
@testable import PrivacyMusic

/// Neighbouring songs of one album lose nothing, whatever list they are played from.
final class AlbumJoinTests: XCTestCase {
    private let suite = "AlbumJoinTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func song(_ id: String, album: NameRef?) -> Song {
        var song = Song(id: id, title: id)
        song.album = album
        return song
    }

    func testListWithoutAlbumStillJoins() {
        let book = AlbumBook(defaults: defaults)
        let album = NameRef(name: "Hurry Up Tomorrow", id: "MPREb_album")
        book.learn([song("wake", album: album), song("cry", album: album)])
        // As played from a shelf or Downloads: no album on the tracks.
        let a = song("wake", album: nil).track, b = song("cry", album: nil).track
        XCTAssertTrue(book.same(a, b))
        XCTAssertTrue(book.same(a, song("cry", album: NameRef(name: "Hurry Up Tomorrow", id: nil)).track))
        XCTAssertTrue(AlbumBook(defaults: defaults).same(a, b), "remembered after a restart")
    }

    func testUnknownAlbumsAreNotOneAlbum() {
        let book = AlbumBook(defaults: defaults)
        XCTAssertFalse(book.same(song("x", album: nil).track, song("y", album: nil).track))
    }

    func testAlbumPairIsStitchedAndNeverOverlapped() {
        XCTAssertNil(MixSettings.overlap(sameAlbum: true, gapless: true, seconds: 8, length: 200, position: 10,
                                         externalRoute: false, repeatOne: false, canMix: true))
        XCTAssertEqual(TransitionPlan.kind(sameAlbum: true, fadeSeconds: 8, length: 200, nextReady: true,
                                           externalRoute: false, repeatOne: false, gapless: true), .stitch)
    }

    /// Full sound to the very last sample: the silence trimming finds nothing to cut, 0 s are lost.
    func testLoudEndIsNotTrimmed() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let rate = 44100.0, seconds = 20.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = AVAudioFrameCount(rate * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) { data[0][i] = Float(0.5 * sin(2 * Double.pi * 220 * Double(i) / rate)) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        XCTAssertNil(QuietTail.end(of: url, duration: seconds))
        XCTAssertNil(QuietTail.silentFrom(url: url))
    }
}
