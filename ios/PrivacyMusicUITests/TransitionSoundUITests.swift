import XCTest

/// What the sound fixture found, read from a file. Waiting for it on the screen would load the main thread of the
/// very app whose sound is being measured.
enum SoundResult {
    private static let file = "/tmp/pm-sound-result.txt"

    /// Launch arguments; the last answer is thrown away.
    static func arguments() -> [String] {
        try? FileManager.default.removeItem(atPath: file)
        return ["-uiTestSoundFile", file]
    }

    static func wait(_ seconds: TimeInterval, line: UInt = #line) -> String {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let text = try? String(contentsOfFile: file, encoding: .utf8), !text.isEmpty { return text }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("No answer from the sound fixture in \(Int(seconds)) s", line: line)
        return ""
    }
}

/// The transitions as the simulator actually renders them: silence between songs and the old song heard after a
/// skip are measured from the taps (grep "SOUNDTRACE" in the CI log).
final class TransitionSoundUITests: XCTestCase {
    private func run(_ scenario: String, extra: [String] = [],
                     gesture: ((XCUIApplication) -> Void)? = nil) -> (gap: Double, old: Double, text: String) {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-ui_lang", "uk", "-phone.snow", "NO",
                                "-phone.mix.on", "YES",
                                // Another test may have left "repeat one" on: then no second song is ever prepared.
                                "-repeatMode", "0", "-uiTestSoundTrace", scenario] + extra + SoundResult.arguments()
        app.launch()
        if let gesture {
            sleep(15)
            gesture(app)
        }
        let text = SoundResult.wait(150) // a loaded runner alone takes a minute to open the app
        XCTContext.runActivity(named: "SOUNDTRACE \(scenario) \(text)") { _ in }
        print("SOUNDTRACE \(scenario) \(text)")
        XCTAssertTrue(text.contains("ok=YES"), "\(scenario): \(text)")
        func value(_ key: String) -> Double {
            text.split(separator: " ").first { $0.hasPrefix(key + "=") }
                .flatMap { Double($0.dropFirst(key.count + 1)) } ?? .nan
        }
        return (value("gap"), value("oldAfter"), text)
    }

    /// The whole queue, to its last song, with nothing pressed after the start.
    private func playThrough(_ scenario: String, mix: Bool) {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-ui_lang", "uk", "-phone.snow", "NO",
                                "-phone.mix.on", mix ? "YES" : "NO", "-repeatMode", "0",
                                "-uiTestSoundTrace", scenario] + SoundResult.arguments()
        app.launch()
        let text = SoundResult.wait(130)
        print("CHAIN \(scenario) \(text)")
        XCTAssertTrue(text.hasPrefix("ok=YES"), "\(scenario) mix=\(mix): \(text)")
    }

    func testQueuePlaysToItsEndWithMix() { playThrough("chain", mix: true) }
    func testQueuePlaysToItsEndWithoutMix() { playThrough("chain", mix: false) }
    func testQueuePlaysToItsEndAfterQuickSkipsWithMix() { playThrough("chainSkip", mix: true) }
    func testQueuePlaysToItsEndAfterQuickSkipsWithoutMix() { playThrough("chainSkip", mix: false) }

    private func openPlayer(_ app: XCUIApplication) {
        let mini = app.staticTexts.matching(NSPredicate(format: "label == %@", "Trace A")).firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 6), "Не видно міні-плеєра")
        mini.tap()
        XCTAssertTrue(app.buttons["Закрити"].firstMatch.waitForExistence(timeout: 6), "Плеєр не відкрився")
    }

    /// Saved neighbours of a record play on one clock: the renderer has to be the one heard.
    func testAlbumNeighboursJoinWithoutSilence() {
        let result = run("album")
        XCTAssertTrue(result.text.contains("path=renderer"), result.text)
        XCTAssertLessThanOrEqual(result.gap, 0.03, result.text)
    }

    /// With the renderer switched off the same pair goes the two players' way, measured at their taps.
    func testAlbumNeighboursOnTheTwoPlayersJoinWithoutSilence() {
        let result = run("albumOld", extra: ["-phone.albumQueue", "NO"])
        XCTAssertTrue(result.text.contains("path=players"), result.text)
        XCTAssertLessThanOrEqual(result.gap, 0.06, result.text)
    }
    func testAlbumWithSilenceInTheFilesIsOnlyMeasured() { _ = run("albumPadded") }
    func testPairWithMixHasNoSilence() { XCTAssertLessThanOrEqual(run("pair").gap, 0.03) }
    /// Diagnostics 1418: a coming clip row was never prepared, and its start was heard as one or two seconds of nothing.
    func testAComingClipIsReadyLikeAnySong() { XCTAssertLessThanOrEqual(run("clip").gap, 0.03) }
    /// On a hot phone there is no mix, but the coming song is still held ready.
    func testAHotPhoneStillHasTheNextSongReady() {
        XCTAssertLessThanOrEqual(run("hot", extra: ["-PMThermal", "serious"]).gap, 0.25)
    }
    /// The player itself takes the mashup, plays the whole of its bridge, and both songs meet it where they should.
    func testTheMashupIsReallyPlayed() {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-ui_lang", "uk", "-phone.snow", "NO",
                                "-phone.mix.on", "YES", "-phone.mix.style", "auto", "-repeatMode", "0",
                                "-uiTestSoundTrace", "mashup"] + SoundResult.arguments()
        app.launch()
        let text = SoundResult.wait(600) // the bridge is rendered first, by unoptimised code
        print("SOUNDTRACE mashup \(text)")
        XCTAssertTrue(text.hasPrefix("ok=YES style=mashupWords "), text)
        XCTAssertTrue(text.contains(" index=1 "), text)
        func value(_ key: String) -> Double {
            text.split(separator: " ").first { $0.hasPrefix(key + "=") }
                .flatMap { Double($0.dropFirst(key.count + 1)) } ?? .nan
        }
        XCTAssertGreaterThanOrEqual(value("heard"), value("length") - 0.5, text)
        XCTAssertLessThanOrEqual(value("startOff"), 0.03, text)
        XCTAssertLessThanOrEqual(value("endOff"), 0.03, text)
    }

    func testNoTapStillOverlaps() { XCTAssertLessThanOrEqual(run("noTap").gap, 0.03) }
    func testHiddenSliderAtZeroStillOverlaps() { XCTAssertLessThanOrEqual(run("slider0").gap, 0.03) }

    func testSkipSilencesOldSongAtOnce() {
        let result = run("manualNext") { app in
            self.openPlayer(app)
            let next = app.buttons["Наступна"].firstMatch
            XCTAssertTrue(next.waitForExistence(timeout: 6))
            // By coordinate: an element tap first runs XCTest's interruption check, which takes the player's modal
            // elements for alerts and fails while the time on them moves.
            next.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertLessThanOrEqual(result.old, 0.06)
        XCTAssertLessThanOrEqual(result.gap, 0.25)
    }

    func testSwipeSilencesOldSongAtOnce() {
        let result = run("swipe") { app in
            self.openPlayer(app)
            let cover = app.buttons["Збільшити обкладинку"].firstMatch
            XCTAssertTrue(cover.waitForExistence(timeout: 6))
            // By coordinate, as in the test above.
            cover.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
                .press(forDuration: 0.05,
                       thenDragTo: cover.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)),
                       withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertLessThanOrEqual(result.old, 0.06)
        XCTAssertLessThanOrEqual(result.gap, 0.25)
    }
}
