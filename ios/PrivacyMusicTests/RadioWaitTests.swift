import XCTest
@testable import PrivacyMusic

/// A song tapped past in a list asks for no radio; "Next" before the radio was asked for does not lose it.
@MainActor
final class RadioWaitTests: XCTestCase {
    private var asked: [String] = []

    private func makePlayer() -> PlayerController {
        let deps = PlayerController.Dependencies(
            resolve: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() },
            prefetch: { _ in },
            downloadedFile: { _ in nil },
            stateFile: nil,
            systemIntegration: false)
        let player = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        player.fetchRadio = { [weak self] id in
            self?.asked.append(id)
            return [Song(id: "after-" + id, title: "after " + id)]
        }
        addTeardownBlock { await player.shutdown() }
        return player
    }

    func testASongTappedPastAsksForNoRadio() async throws {
        let player = makePlayer()
        player.radioWait = 0.5
        player.playRadio(Song(id: "radio-a", title: "a"))
        player.playRadio(Song(id: "radio-b", title: "b"))
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(asked, ["radio-b"])
        XCTAssertEqual(player.queue.compactMap(\.videoId), ["radio-b", "after-radio-b"])
    }

    func testAPauseDuringTheWaitKeepsTheRadio() async throws {
        let player = makePlayer()
        player.radioWait = 0.5
        player.playRadio(Song(id: "radio-d", title: "d"))
        player.pause()
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(player.queue.compactMap(\.videoId), ["radio-d", "after-radio-d"])
    }

    func testNextBeforeTheRadioWasAskedForStillGoesOn() async throws {
        let player = makePlayer()
        player.radioWait = 30
        player.playRadio(Song(id: "radio-c", title: "c"))
        XCTAssertTrue(player.canAdvance, "the button stays on while the radio is due")
        player.next()
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline, player.current?.videoId != "after-radio-c" {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(player.current?.videoId, "after-radio-c")
    }
}
