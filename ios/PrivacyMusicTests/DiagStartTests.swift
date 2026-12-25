import XCTest
@testable import PrivacyMusic

/// Every start of a song leaves exactly one "song" line, whatever way it went.
@MainActor
final class DiagStartTests: XCTestCase {
    private let toneDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let resolver = ControlledResolver()
    private var before = 0

    override func setUp() async throws {
        UserDefaults.standard.set(true, forKey: DiagLog.collectKey)
        DiagLog.shared.clear()
        before = 0
    }

    /// The "song" lines written since the test began.
    private var lines: [[String: String]] {
        DiagLog.shared.events.filter { $0.kind == "song" }.dropFirst(before).map(\.fields)
    }

    private func makePlayer(downloaded: [String: URL] = [:]) -> PlayerController {
        let resolver = resolver
        let deps = PlayerController.Dependencies(
            resolve: { try await resolver.resolve($0) },
            prefetch: { _ in },
            downloadedFile: { downloaded[$0] },
            stateFile: nil,
            systemIntegration: false)
        let player = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        let dir = toneDirectory
        addTeardownBlock {
            await player.shutdown()
            await resolver.failAll()
            try? FileManager.default.removeItem(at: dir)
        }
        return player
    }

    private func song(_ id: String) -> Track {
        Track(id: "yt:" + id, title: id, artist: nil, album: nil, duration: 4, fileName: "", hasCover: false,
              addedAt: Date(timeIntervalSince1970: 0), videoId: id)
    }

    private func tone(_ name: String) throws -> URL {
        let source = try XCTUnwrap(Track.testTone.fileURL, "TestTone.wav missing from the app bundle")
        try FileManager.default.createDirectory(at: toneDirectory, withIntermediateDirectories: true)
        let copy = toneDirectory.appendingPathComponent(name + ".wav")
        if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: source, to: copy) }
        return copy
    }

    func testTheWaitIsCountedFromTheTapToTheSound() {
        let trace = StartTrace(by: "tap", began: 10, tag: "ab", from: 0)
        XCTAssertEqual(trace.fields(.ok, at: 12, played: 0.5)["ms"], "1500")
        XCTAssertEqual(trace.fields(.fail, at: 9)["ms"], "0")
    }

    func testASkipBeforeTheSoundIsOneLineAndTheNextSongStartsItsOwn() {
        let player = makePlayer()
        player.play([song("a"), song("b")], startAt: 0)
        XCTAssertEqual(player.trace?.by, "tap")
        player.next()
        XCTAssertEqual(lines.map { $0["result"] }, ["skipped"])
        XCTAssertEqual(player.trace?.by, "next")
    }

    func testAPauseBeforeTheSoundEndsTheStartAndResumingBeginsAnother() {
        let player = makePlayer()
        player.play([song("a")], startAt: 0)
        player.pause()
        XCTAssertEqual(lines.map { $0["result"] }, ["stopped"])
        XCTAssertNil(player.trace)
        player.resume()
        XCTAssertEqual(player.trace?.by, "resume")
        XCTAssertEqual(lines.count, 1)
    }

    func testTheSoundClosesAStartOnce() {
        let player = makePlayer()
        player.play([song("a")], startAt: 0)
        player.noteSound(0)
        XCTAssertTrue(lines.isEmpty, "the clock has not moved yet")
        player.noteSound(0.2)
        player.noteSound(0.4)
        XCTAssertEqual(lines.map { $0["result"] }, ["ok"])
        player.pause()
        XCTAssertEqual(lines.count, 1)
    }

    func testAStartThatFailsIsOneLine() {
        let player = makePlayer()
        let missing = Track(id: "local", title: "local", artist: nil, album: nil, duration: 4,
                            fileName: "missing-\(UUID().uuidString).wav", hasCover: false,
                            addedAt: Date(timeIntervalSince1970: 0))
        player.play([missing], startAt: 0)
        XCTAssertNotNil(player.failure)
        XCTAssertEqual(lines.map { $0["result"] }, ["fail"])
    }

    func testARepeatedSongIsTimedAgain() async throws {
        let player = makePlayer(downloaded: ["a": try tone("a")])
        while player.repeatMode != .one { player.cycleRepeat() }
        defer { while player.repeatMode != .off { player.cycleRepeat() } }
        player.play([song("a")], startAt: 0)
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline, !lines.contains(where: { $0["by"] == "repeat" }) {
            // Without the system integration nothing watches the clock: the test says that the sound is heard.
            player.noteSound(0.2)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(Array(lines.prefix(2).map { $0["by"] }), ["tap", "repeat"])
        XCTAssertEqual(Array(lines.prefix(2).map { $0["result"] }), ["ok", "ok"])
    }
}
