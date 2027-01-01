import XCTest

/// The mix's controls, really tapped, in the classic navigation and at a larger text size: each tap has to change
/// something on the screen (FIX-ios-073-mix-stable).
final class MixControlsUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(_ extra: [String], classic: Bool = true, textSize: String? = "UICTContentSizeCategoryXL") {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.mix.on", "YES", "-repeatMode", "0",
                                "-phone.classicTabs", classic ? "YES" : "NO"] + extra
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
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
            // The header starts 22 pt below the top. Drag the indicator, outside the switch and scroll content.
            let scroll = app.scrollViews.containing(.switch, identifier: "mix.switch").firstMatch
            guard scroll.waitForExistence(timeout: 3) else { return XCTFail("Missing mix scroll view") }
            let top = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            let grabber = top.withOffset(CGVector(dx: 0, dy: 9))
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96))
            grabber.press(forDuration: 0.1, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0)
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
        // The switch says its new value when its slide ends, which a loaded runner draws late.
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before ?? ""), object: gapless)],
             timeout: 5)
        gapless.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", before ?? ""), object: gapless)],
             timeout: 5)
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
        app.launchArguments += SoundResult.arguments()
        app.launch()
        let text = SoundResult.wait(90)
        print("SOUNDTRACE \(scenario) \(text)")
        XCTAssertEqual(text, "ok=YES audible=\(audible) main=1", scenario)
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
        preset("echo").tap()
        app.buttons["mix.editor.save"].tap()
        let chip = element("mix.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        let named = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Луна"), object: chip)
        XCTAssertEqual(XCTWaiter().wait(for: [named], timeout: 5), .completed, chip.label)
        frame("controls-saved-style")
    }

    // MARK: - Every control of the editor

    private var save: XCUIElement { app.buttons["mix.editor.save"] }

    private func openEditorFromSheet() {
        let edit = app.buttons["Редагувати"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        edit.tap()
        XCTAssertTrue(element("mix.editor.stage").waitForExistence(timeout: 10))
    }

    /// XCTest can report a partially clipped button as hittable. Check its actual tap point too.
    private func preset(_ id: String) -> XCUIElement {
        let button = app.buttons["mix.editor.preset." + id].firstMatch
        let row = element("mix.editor.presets")
        guard row.waitForExistence(timeout: 5) else {
            XCTFail("Missing preset row")
            return button
        }
        for _ in 0..<12 {
            let visible = row.frame.intersection(app.frame).insetBy(dx: 5, dy: 2)
            guard !visible.isEmpty else { break }
            let frame = button.exists ? button.frame : .zero
            let center = CGPoint(x: frame.midX, y: frame.midY)
            if !frame.isEmpty, visible.contains(center), button.isHittable { return button }
            let forward = frame.isEmpty ? id != "auto" : center.x > visible.midX
            let origin = app.coordinate(withNormalizedOffset: .zero)
            func point(_ fraction: CGFloat) -> XCUICoordinate {
                origin.withOffset(CGVector(dx: visible.minX - app.frame.minX + fraction * visible.width,
                                           dy: visible.midY - app.frame.minY))
            }
            point(forward ? 0.78 : 0.22).press(forDuration: 0.08, thenDragTo: point(forward ? 0.22 : 0.78),
                                               withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTFail("Preset \(id) outside the visible row \(row.frame)")
        return button
    }

    private func wait(_ element: XCUIElement, _ format: String, _ argument: String, _ message: String,
                      for seconds: TimeInterval = 8) {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, argument), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expected], timeout: seconds), .completed, message + ": " + element.label)
    }

    private func choose(_ option: String, row: String, shows: String) {
        let value = element("mix.editor.value." + row)
        XCTAssertTrue(value.waitForExistence(timeout: 5), row)
        if !value.isHittable { app.swipeUp() }
        value.tap()
        let item = app.collectionViews.buttons[option].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), row + " opens no choice")
        item.tap()
        wait(value, "label CONTAINS %@", shows, row)
    }

    private func openRows(swiping: Bool = false) {
        let arrow = element("mix.editor.rows")
        if swiping { arrow.swipeUp() } else { arrow.tap() }
        XCTAssertTrue(element("mix.editor.fold").waitForExistence(timeout: 5), "the rows do not open")
    }

    private func foldRows(swiping: Bool = false) {
        let fold = element("mix.editor.fold")
        if swiping { fold.swipeDown() } else { fold.tap() }
        XCTAssertTrue(fold.waitForNonExistence(timeout: 5), "the rows do not fold")
    }

    private func drag(_ from: XCUICoordinate, x: CGFloat = 0, y: CGFloat = 0) {
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: x, dy: y)))
    }

    private func everyControl(textSize: String?, suffix: String) {
        launch(["-uiTestMixSheet", "-uiTestMixForget"], textSize: textSize)
        openEditorFromSheet()
        XCTAssertFalse(save.isEnabled)

        // The frame is dragged along the songs.
        drag(element("mix.editor.stage").coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.2)), x: -120)
        XCTAssertTrue(save.isEnabled, "dragging the frame changes nothing")
        preset("auto").tap()
        XCTAssertFalse(save.isEnabled, "«Авто» does not undo")

        element("mix.editor.bars").tap()
        app.collectionViews.buttons["2 такти"].firstMatch.tap()
        wait(element("mix.editor.bars"), "label CONTAINS %@", "2", "bars")
        XCTAssertTrue(save.isEnabled)
        preset("auto").tap()

        let play = element("mix.editor.play")
        play.tap()
        wait(play, "label == %@", "Стоп", "preview does not start", for: 60)
        play.tap()
        wait(play, "label == %@", "Прослухати", "preview does not stop")

        // A row is chosen, the rows are folded away, and a point of each song is dragged.
        openRows()
        app.buttons["mix.editor.row.volume"].tap()
        foldRows()
        for (lane, down) in [("a", CGFloat(40)), ("b", CGFloat(-40))] {
            let dot = app.descendants(matching: .any).matching(identifier: "mix.editor.dot." + lane).firstMatch
            XCTAssertTrue(dot.waitForExistence(timeout: 5), "no points on song " + lane)
            let before = dot.frame.midY
            drag(dot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), y: down)
            XCTAssertGreaterThan(abs(dot.frame.midY - before), 10, "a point of song \(lane) does not move")
        }
        XCTAssertTrue(save.isEnabled)
        frame("editor-points\(suffix)")

        openRows(swiping: true)
        choose("Різко", row: "volume", shows: "Різко")
        choose("Накладання", row: "volume", shows: "Накладання")
        choose("Без обміну", row: "bass", shows: "Без обміну")
        choose("Обмін басів", row: "bass", shows: "Обмін басів")
        choose("Спад", row: "mid", shows: "Спад на такті")
        choose("Як є", row: "mid", shows: "Як є")
        choose("Спад", row: "high", shows: "Спад на такті")
        choose("Луна", row: "effect", shows: "Луна")
        frame("editor-rows-changed\(suffix)")
        foldRows(swiping: true)

        // Every preset either takes, or says why it cannot.
        for id in ["soft", "rise", "bOnA", "aOnB", "beatMix", "echo", "filterDown", "cut", "auto"] {
            // «Авто» first: it clears the note, so that an earlier refusal cannot pass for this one.
            preset("auto").tap()
            let button = preset(id)
            button.tap()
            let taken = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == YES"), object: button)
            XCTAssertTrue(XCTWaiter().wait(for: [taken], timeout: 3) == .completed || element("mix.editor.note").exists,
                          "\(id) selected=\(button.isSelected) frame=\(button.frame) auto=\(app.buttons["mix.editor.preset.auto"].firstMatch.isSelected)")
        }

        // «Скасувати» keeps nothing.
        preset("echo").tap()
        XCTAssertTrue(save.isEnabled)
        app.buttons["Скасувати"].firstMatch.tap()
        openEditorFromSheet()
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(preset("auto").isSelected, "a cancelled change was kept")

        // «Зберегти» keeps it, and the rows say what the preset does.
        preset("echo").tap()
        save.tap()
        openEditorFromSheet()
        XCTAssertTrue(preset("echo").isSelected, "the saved preset is not there")
        openRows()
        wait(element("mix.editor.value.effect"), "label CONTAINS %@", "Луна", "the preset's effect is not named")
    }

    func testEveryEditorControl() { everyControl(textSize: nil, suffix: "") }
    func testEveryEditorControlLargeText() { everyControl(textSize: "UICTContentSizeCategoryXL", suffix: "-xl") }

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
