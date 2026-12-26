import XCTest

/// The transitions as the simulator actually renders them: silence between songs and the old song heard after a
/// skip are measured from the taps (grep "SOUNDTRACE" in the CI log).
final class TransitionSoundUITests: XCTestCase {
    private func run(_ scenario: String, gesture: ((XCUIApplication) -> Void)? = nil) -> (gap: Double, old: Double) {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-ui_lang", "uk", "-phone.snow", "NO",
                                "-phone.mix.on", "YES",
                                // Another test may have left "repeat one" on: then no second song is ever prepared.
                                "-repeatMode", "0", "-uiTestSoundTrace", scenario]
        app.launch()
        if let gesture {
            sleep(15)
            gesture(app)
        }
        let label = app.staticTexts["soundtrace"]
        XCTAssertTrue(label.waitForExistence(timeout: 70), scenario)
        let text = label.label
        XCTContext.runActivity(named: "SOUNDTRACE \(scenario) \(text)") { _ in }
        print("SOUNDTRACE \(scenario) \(text)")
        XCTAssertTrue(text.contains("ok=YES"), "\(scenario): \(text)")
        func value(_ key: String) -> Double {
            text.split(separator: " ").first { $0.hasPrefix(key + "=") }
                .flatMap { Double($0.dropFirst(key.count + 1)) } ?? .nan
        }
        return (value("gap"), value("oldAfter"))
    }

    private func openPlayer(_ app: XCUIApplication) {
        let mini = app.staticTexts.matching(NSPredicate(format: "label == %@", "Trace A")).firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 6), "Не видно міні-плеєра")
        mini.tap()
        XCTAssertTrue(app.buttons["Закрити"].firstMatch.waitForExistence(timeout: 6), "Плеєр не відкрився")
    }

    func testAlbumNeighboursJoinWithoutSilence() { XCTAssertLessThanOrEqual(run("album").gap, 0.06) }
    func testAlbumWithSilenceInTheFilesIsOnlyMeasured() { _ = run("albumPadded") }
    func testPairWithMixHasNoSilence() { XCTAssertLessThanOrEqual(run("pair").gap, 0.03) }
    func testNoTapStillOverlaps() { XCTAssertLessThanOrEqual(run("noTap").gap, 0.03) }
    func testHiddenSliderAtZeroStillOverlaps() { XCTAssertLessThanOrEqual(run("slider0").gap, 0.03) }

    func testSkipSilencesOldSongAtOnce() {
        let result = run("manualNext") { app in
            self.openPlayer(app)
            app.buttons["Наступна"].firstMatch.tap()
        }
        XCTAssertLessThanOrEqual(result.old, 0.06)
        XCTAssertLessThanOrEqual(result.gap, 0.25)
    }

    func testSwipeSilencesOldSongAtOnce() {
        let result = run("swipe") { app in
            self.openPlayer(app)
            app.buttons["Збільшити обкладинку"].firstMatch.swipeLeft()
        }
        XCTAssertLessThanOrEqual(result.old, 0.06)
    }
}
