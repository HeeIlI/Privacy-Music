import XCTest

/// Frames of the transition editor and the mix sheet, at the normal and at a larger text size.
final class MixUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(_ screen: String, textSize: String?, on: Bool = true, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.mix.on", on ? "YES" : "NO",
                                // Repeat one, left over in a simulator, would be the reason on every panel frame.
                                "-repeatMode", "0", screen] + extra
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
    }

    private func frame(_ name: String) {
        Thread.sleep(forTimeInterval: 2)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openEditor(_ extra: [String] = [], textSize: String? = nil) {
        launch("-uiTestMixEditor", textSize: textSize, extra: extra)
        XCTAssertTrue(app.staticTexts["Перехід"].waitForExistence(timeout: 20))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func editor(textSize: String?, suffix: String) {
        openEditor(textSize: textSize)
        frame("mix-editor\(suffix)")
        XCTAssertFalse(app.buttons["mix.editor.save"].isEnabled)
        for identifier in ["mix.editor.stage", "mix.editor.bars", "mix.editor.presets"] {
            XCTAssertTrue(element(identifier).exists, identifier)
        }
        presetsAreWhole()
        element("mix.editor.rows").tap()
        app.buttons["mix.editor.row.bass"].tap()
        frame("mix-editor-bass\(suffix)")
        element("mix.editor.value.effect").tap()
        app.collectionViews.buttons["Луна"].firstMatch.tap()
        frame("mix-editor-echo\(suffix)")
        XCTAssertTrue(app.buttons["mix.editor.save"].isEnabled)
    }

    /// Every preset on the screen is all there: inside the window and above the arrow that opens the rows.
    private func presetsAreWhole() {
        let window = app.windows.firstMatch.frame
        let arrow = element("mix.editor.rows").frame
        XCTAssertLessThanOrEqual(arrow.maxY, window.maxY, "arrow")
        for name in ["Авто", "Плавно", "Наростання"] {
            let preset = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(preset.exists, name)
            let frame = preset.frame
            // The row scrolls sideways: a button past the right edge is not on the screen yet.
            guard frame.maxX <= window.maxX else { continue }
            XCTAssertGreaterThanOrEqual(frame.height, 45.5, name)
            XCTAssertLessThanOrEqual(frame.maxY, arrow.minY, name)
            XCTAssertTrue(preset.isHittable, name)
        }
    }

    func testEditor() { editor(textSize: nil, suffix: "") }

    func testEditorLargeText() { editor(textSize: "UICTContentSizeCategoryXL", suffix: "-xl") }

    /// The six rows: all there, one under another, inside the screen.
    private func rows(textSize: String?, suffix: String) {
        openEditor(["-uiTestMixRows"], textSize: textSize)
        frame("mix-editor-rows\(suffix)")
        let window = app.windows.firstMatch.frame
        var above: CGRect?
        for row in ["volume", "bass", "mid", "high", "effect", "voice"] {
            let button = app.buttons["mix.editor.row." + row]
            XCTAssertTrue(button.exists, row)
            XCTAssertGreaterThanOrEqual(button.frame.minX, window.minX - 1, row)
            XCTAssertLessThanOrEqual(button.frame.maxX, window.maxX + 1, row)
            XCTAssertLessThanOrEqual(button.frame.maxY, window.maxY + 1, row)
            if let above { XCTAssertGreaterThanOrEqual(button.frame.minY, above.maxY - 1, row) }
            above = button.frame
        }
        XCTAssertTrue(app.staticTexts["mix.editor.saved"].isHittable)
        XCTAssertFalse(app.buttons["mix.editor.save"].isEnabled)
    }

    func testEditorRows() { rows(textSize: nil, suffix: "") }

    func testEditorRowsLargeText() { rows(textSize: "UICTContentSizeCategoryXL", suffix: "-xl") }

    func testEditorPlaying() {
        openEditor(["-uiTestMixPlaying"])
        frame("mix-editor-playing")
    }

    /// The panel on the screen: nothing sticks out sideways, and no empty room is left under the last row.
    private func panel(_ name: String, on: Bool = true, extra: [String] = [], textSize: String? = nil) {
        launch("-uiTestMixSheet", textSize: textSize, on: on, extra: extra)
        XCTAssertTrue(app.staticTexts["Мікс переходів"].waitForExistence(timeout: 20))
        frame(name)
        let window = app.windows.firstMatch.frame
        for element in app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex
        where element.exists && !element.frame.isEmpty {
            XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX - 1, element.label)
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX + 1, element.label)
            XCTAssertLessThanOrEqual(element.frame.maxY, window.maxY + 1, element.label)
        }
        let bottom = app.descendants(matching: .any)["mix.bottom"].firstMatch
        XCTAssertTrue(bottom.exists)
        // The home indicator's strip and a little air, nothing more.
        XCTAssertLessThanOrEqual(window.maxY - bottom.frame.maxY, 50, name)
    }

    func testSheet() { panel("MP-panel-ready") }
    func testSheetLargeText() { panel("MP-panel-ready-XL", textSize: "UICTContentSizeCategoryXL") }
    func testSheetOff() { panel("MP-panel-off", on: false) }
    func testSheetOffLargeText() { panel("MP-panel-off-XL", on: false, textSize: "UICTContentSizeCategoryXL") }

    func testSheetWithoutWiFi() {
        panel("MP-panel-wifi", extra: ["-uiTestMixWhy", "mobileBlocked"])
        XCTAssertTrue(app.buttons["Дозволити наступну мобільним"].waitForExistence(timeout: 5))
    }

    func testSheetWithoutWiFiLargeText() {
        panel("MP-panel-wifi-XL", extra: ["-uiTestMixWhy", "mobileBlocked"], textSize: "UICTContentSizeCategoryXL")
    }

    /// A playlist shows tempo and key while the mix is on, and nothing of it while it is off.
    private func playlistFacts(on: Bool, textSize: String? = nil) {
        launch("-uiTestSeed", textSize: textSize, on: on, extra: ["-uiTestPlayer", "-uiTestMixFacts"])
        XCTAssertTrue(app.tab(1).waitForExistence(timeout: 20))
        app.tab(1).tap()
        let playlists = app.buttons["Плейлисти"].firstMatch
        XCTAssertTrue(playlists.waitForExistence(timeout: 10))
        playlists.tap()
        // The same name stands on the page beside this one too, off the screen: the one in sight is tapped.
        let named = app.staticTexts.matching(identifier: "Вечірній плейлист для довгої дороги")
        XCTAssertTrue(named.firstMatch.waitForExistence(timeout: 10))
        guard let list = named.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            return XCTFail("the playlist is not on the screen")
        }
        list.tap()
        XCTAssertTrue(app.staticTexts["Test Drive 1"].firstMatch.waitForExistence(timeout: 10)
            || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Test Drive 1")).firstMatch.exists)
        frame("mix-facts\(on ? "" : "-off")\(textSize == nil ? "" : "-xl")")
        let tempo = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "122 BPM")).firstMatch
        XCTAssertEqual(tempo.waitForExistence(timeout: on ? 10 : 2), on)
        // The analysis changes nothing in a row's shape: the first two songs have it, the third does not.
        let rows = [1, 3].map { number in
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Test Drive \(number)")).firstMatch
        }
        guard rows.allSatisfy(\.exists) else { return XCTFail("two rows to compare are not on the screen") }
        XCTAssertEqual(rows[0].frame.height, rows[1].frame.height, accuracy: 0.5)
        XCTAssertEqual(rows[0].frame.minX, rows[1].frame.minX, accuracy: 0.5)
    }

    func testPlaylistFacts() { playlistFacts(on: true) }
    func testPlaylistFactsLargeText() { playlistFacts(on: true, textSize: "UICTContentSizeCategoryXL") }
    func testPlaylistWithoutMixHasNoFacts() { playlistFacts(on: false) }

    /// Settings' first level has the mix, with an icon in each of the three sets.
    func testSettingsRow() {
        for set in ["theme", "vivid", "glass"] {
            app = XCUIApplication()
            app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                    "-uiTestPlayer", "-uiTestSeed", "-phone.settingsIcons", set]
            app.launch()
            XCTAssertTrue(app.tab(0).waitForExistence(timeout: 20))
            app.tab(0).tap()
            let gear = app.navigationBars.buttons["Налаштування"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 20))
            gear.tap()
            XCTAssertTrue(app.buttons["settings.mix"].waitForExistence(timeout: 10))
            frame("MP-settings-\(set)")
            app.terminate()
        }
    }
}
