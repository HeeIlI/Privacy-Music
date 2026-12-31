import Foundation
import XCTest
@testable import PrivacyMusic

final class StreamResolverClientTests: XCTestCase {
    func testLookupsAreSharedOnlyWhenTheyMatchAndATapNeverWaitsForTheBackground() throws {
        let clients = ["tv", "visionos"]
        let key = "uk:UA:high:id"
        let original = StreamResolver.Lookup(key: key, clients: clients, avoiding: nil, epoch: 0)
        var pending = [original: StreamResolver.Request()]
        pending[original]?.join(urgent: false)
        let id = try XCTUnwrap(pending[original]?.id)
        XCTAssertFalse(StreamResolver.joins(nil, urgent: false))
        XCTAssertTrue(StreamResolver.joins(pending[original], urgent: false))
        XCTAssertFalse(StreamResolver.joins(pending[original], urgent: true))
        let tap = StreamResolver.Lookup(key: key, clients: clients, avoiding: nil, epoch: 0)
        pending[tap]?.join(urgent: true)
        XCTAssertEqual(pending[original]?.id, id)
        XCTAssertEqual(pending[original]?.count, 2)
        XCTAssertEqual(pending[original]?.urgent, true)
        XCTAssertTrue(StreamResolver.joins(pending[original], urgent: true))
        XCTAssertNil(pending[.init(key: "uk:UA:low:id", clients: clients, avoiding: nil, epoch: 0)])
        XCTAssertNil(pending[.init(key: key, clients: Array(clients.reversed()), avoiding: nil, epoch: 0)])
        XCTAssertNil(pending[.init(key: key, clients: clients, avoiding: "VISIONOS", epoch: 0)])
        XCTAssertNil(pending[.init(key: key, clients: clients, avoiding: nil, epoch: 1)])
    }

    func testAnAgeLimitDoesNotSetTheClientAside() {
        for kind in [StreamResolver.ErrorKind.ageRestricted, .offline, .cancelled] {
            XCTAssertFalse(StreamResolver.blocksClient(kind), "\(kind)")
        }
        XCTAssertTrue(StreamResolver.blocksClient(.verificationRequired))
        XCTAssertTrue(StreamResolver.blocksClient(.authenticationRequired))
    }

    private func formats(_ items: [JSONObj]) -> JSONObj {
        ["streamingData": ["adaptiveFormats": items]]
    }

    private func mp4(_ itag: Int, _ bitrate: Int) -> JSONObj {
        ["itag": itag, "bitrate": bitrate, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""]
    }

    private func he(_ itag: Int, _ bitrate: Int) -> JSONObj {
        ["itag": itag, "bitrate": bitrate, "mimeType": "audio/mp4; codecs=\"mp4a.40.5\""]
    }

    func testHEAACIsForEconomyOrTheLastResort() throws {
        let both = formats([he(139, 48_000), mp4(140, 128_000)])
        XCTAssertEqual(try XCTUnwrap(StreamResolver.audioFormat(both, quality: "low"))["itag"] as? Int, 139)
        for quality in ["auto", "high"] {
            XCTAssertEqual(try XCTUnwrap(StreamResolver.audioFormat(both, quality: quality))["itag"] as? Int, 140, quality)
        }
        let only = formats([he(139, 48_000)])
        XCTAssertEqual(try XCTUnwrap(StreamResolver.audioFormat(only, quality: "auto"))["itag"] as? Int, 139)
    }

    func testOnlyHEAACStillHasYouTubesLength() throws {
        var format = he(139, 48_000)
        format["approxDurationMs"] = "213159"
        let answer = formats([format])
        let picked = try XCTUnwrap(StreamResolver.audioFormat(answer, quality: "auto"))
        XCTAssertEqual(try XCTUnwrap(StreamResolver.statedLength(format: picked, answer: answer)), 213.159, accuracy: 0.001)
    }

    func testStandardPicksItag140() throws {
        let answer = formats([mp4(139, 48_000), mp4(140, 128_000), mp4(141, 256_000)])
        let picked = try XCTUnwrap(StreamResolver.audioFormat(answer, quality: "auto"))
        XCTAssertEqual(picked["itag"] as? Int, 140)
    }

    func testLowAndHighPickTheEnds() throws {
        let answer = formats([mp4(249, 48_000), mp4(140, 128_000), mp4(141, 256_000)])
        XCTAssertEqual(try XCTUnwrap(StreamResolver.audioFormat(answer, quality: "low"))["itag"] as? Int, 249)
        XCTAssertEqual(try XCTUnwrap(StreamResolver.audioFormat(answer, quality: "high"))["itag"] as? Int, 141)
    }

    func testFallsBackToBestMP4WithoutItag140() throws {
        let answer = formats([mp4(139, 48_000), mp4(141, 256_000)])
        XCTAssertEqual(try XCTUnwrap(StreamResolver.audioFormat(answer, quality: "auto"))["itag"] as? Int, 141)
    }

    func testWebmOnlyHasNoPlayableFormat() {
        let webm: JSONObj = ["itag": 251, "bitrate": 130_000, "mimeType": "audio/webm; codecs=\"opus\""]
        XCTAssertNil(StreamResolver.audioFormat(formats([webm]), quality: "auto"))
    }

    func testVisionOSAddressGetsItsUserAgent() throws {
        let url = try XCTUnwrap(URL(string: "https://rr1.googlevideo.com/videoplayback?expire=1&c=VISIONOS&itag=140"))
        XCTAssertEqual(StreamResolver.mediaHeaders(for: url)["User-Agent"], StreamResolver.Client.vision.userAgent)
    }

    func testTVAndLocalFilesGetNoExtraHeaders() throws {
        let tv = try XCTUnwrap(URL(string: "https://rr1.googlevideo.com/videoplayback?c=TVHTML5&itag=140"))
        XCTAssertTrue(StreamResolver.mediaHeaders(for: tv).isEmpty)
        let file = URL(fileURLWithPath: "/tmp/song.m4a")
        XCTAssertTrue(StreamResolver.mediaHeaders(for: file).isEmpty)
    }
}
