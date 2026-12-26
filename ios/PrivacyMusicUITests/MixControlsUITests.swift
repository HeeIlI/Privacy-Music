import XCTest

/// The mix's controls, really tapped, in the classic navigation and at a larger text size: each tap has to change
/// something on the screen (FIX-ios-073-mix-stable).
final class MixControlsUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(_ extra: [String], classic: Bool = true) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.mix.on", "YES", "-repeatMode", "0",
                                "-phone.classicTabs", classic ? "YES" : "NO",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL"] + extra
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func frame(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openQueue(classic: Bool) {
        launch(["-uiTestQueue"], classic: classic)
        let mini = app.staticTexts["Bad Romance"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 20))
        mini.tap()
        let queue = app.buttons["Черга"].firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.tap()
    }

    private func queueChipsOpenThePanel(classic: Bool) {
        openQueue(classic: classic)
        for place in 0...1 {
            let chip = app.descendants(matching: .any).matching(identifier: "mix.chip").element(boundBy: place)
            XCTAssertTrue(chip.waitForExistence(timeout: 10), "chip \(place)")
            frame("controls-queue-\(place)")
            chip.tap()
            let panel = app.switches["mix.switch"].firstMatch
            XCTAssertTrue(panel.waitForExistence(timeout: 3), "chip \(place)")
            frame("controls-panel-\(place)")
            // Down by the grabber: the sheet is as tall as what it holds.
            panel.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        }
    }

    func testQueueChips() { queueChipsOpenThePanel(classic: true) }
    func testQueueChipsWithTheGlassBar() { queueChipsOpenThePanel(classic: false) }

    /// The chip in the panel opens the editor, or says what is happening. Something has to change.
    func testPanelChipAlwaysAnswers() {
        for extra in [["-uiTestMixSheet"], ["-uiTestMixSheet", "-uiTestMixNoPlan", "-uiTestMixWhy", "noFileB"]] {
            launch(extra)
            let chip = element("mix.chip")
            XCTAssertTrue(chip.waitForExistence(timeout: 20))
            chip.tap()
            let answered = element("mix.editor.stage").waitForExistence(timeout: 3)
                || element("mix.coming").exists || element("mix.status.highlighted").exists
            XCTAssertTrue(answered, extra.joined(separator: " "))
            frame("controls-chip")
            app.terminate()
        }
    }

    func testSegmentsAndSwitches() {
        launch(["-uiTestMixSheet"])
        for (first, second) in [("Як діджей", "Лише плавно"), ("Наступну", "Лише Wi‑Fi"), ("Лише Wi‑Fi", "Завжди")] {
            XCTAssertTrue(app.buttons[second].firstMatch.waitForExistence(timeout: 20))
            app.buttons[second].firstMatch.tap()
            XCTAssertTrue(app.buttons[second].firstMatch.isSelected, second)
            XCTAssertFalse(app.buttons[first].firstMatch.isSelected, first)
        }
        let gapless = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Без пауз")).firstMatch
        if !gapless.isHittable { app.swipeUp() }
        let before = gapless.value as? String
        gapless.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertNotEqual(gapless.value as? String, before)
        gapless.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(gapless.value as? String, before)
        app.swipeDown()
        // The launch argument outranks what the switch stores, so only the tap itself is asked for here.
        XCTAssertTrue(app.switches["mix.switch"].firstMatch.isHittable)
        frame("controls-segments")
    }

    /// Two songs heard at once, and «Наступна», pause or the mix switched off in the middle of it: then one song is
    /// heard, or none after pause. `mixOff` launches without `-phone.mix.on`, which would outrank the switch.
    private func interrupted(_ scenario: String, audible: Int) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-ui_lang", "uk", "-phone.snow", "NO",
                                "-repeatMode", "0", "-uiTestSoundTrace", scenario]
        if scenario != "mixOff" { app.launchArguments += ["-phone.mix.on", "YES"] }
        app.launch()
        let label = app.staticTexts["soundtrace"]
        XCTAssertTrue(label.waitForExistence(timeout: 90), scenario)
        print("SOUNDTRACE \(scenario) \(label.label)")
        XCTAssertEqual(label.label, "ok=YES audible=\(audible) main=1", scenario)
    }

    func testNextDuringAMix() { interrupted("mixNext", audible: 1) }
    func testPauseDuringAMix() { interrupted("mixPause", audible: 0) }
    func testMixOffDuringAMix() { interrupted("mixOff", audible: 1) }
    /// «Бажаний перехід» changed in the middle of a mix: the sound of that mix is left as it is.
    func testPreferredChangedDuringAMix() { interrupted("mixPrefer", audible: 2) }

    /// What was chosen and saved in the editor is what the pair is called afterwards. The player's menu shows the
    /// same status as this chip; the queue's name for a later pair is checked in `MixChoiceFitTests`.
    func testASavedStyleNamesThePair() {
        launch(["-uiTestMixSheet", "-uiTestMixForget"])
        let edit = app.buttons["Редагувати"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        edit.tap()
        let presets = element("mix.editor.presets")
        XCTAssertTrue(presets.waitForExistence(timeout: 10))
        let echo = app.buttons["Луна"].firstMatch
        for _ in 0..<5 where !(echo.exists && echo.isHittable) { presets.swipeLeft() }
        echo.tap()
        app.buttons["mix.editor.save"].tap()
        let chip = element("mix.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        let named = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Луна"), object: chip)
        XCTAssertEqual(XCTWaiter().wait(for: [named], timeout: 5), .completed, chip.label)
        frame("controls-saved-style")
    }

    /// The numbers go to the log; a simulator has no real GPU budget, so nothing is asserted on them.
    func testQueueWithChipsScrollHitches() {
        launch(["-uiTestQueue", "-uiTestQueueLong"])
        let mini = app.staticTexts["Bad Romance"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 20))
        mini.tap()
        let queue = app.buttons["Черга"].firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.tap()
        XCTAssertTrue(element("mix.chip").waitForExistence(timeout: 10))
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
        frame("controls-queue-long")
    }

    /// The mark of the status line stands level with its first line.
    func testStatusMarkIsLevel() {
        launch(["-uiTestMixSheet", "-uiTestMixNoPlan", "-uiTestMixWhy", "noFileB"])
        let text = element("mix.status.text"), icon = element("mix.status.icon")
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        XCTAssertTrue(icon.exists)
        // The first line of a text that may wrap: half of one line down from its top.
        let line = min(text.frame.height, 24)
        XCTAssertEqual(icon.frame.midY, text.frame.minY + line / 2, accuracy: 3)
        frame("controls-status")
    }
}
