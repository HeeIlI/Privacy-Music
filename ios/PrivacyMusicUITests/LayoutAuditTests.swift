import XCTest

/// F34: every main screen keeps the same side margin on both sides. Walks the screens at the normal and at a larger
/// text size, keeps a frame of each and lists what sticks into the margins (ids "fullbleed.*" are exempt).
final class LayoutAuditTests: XCTestCase {
    private var app: XCUIApplication!
    private var problems: [String] = []
    private var suffix = ""

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(textSize: String?) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-uiTestPlayer", "-uiTestSeed"]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.launch()
    }

    private func button(_ label: String) -> XCUIElement {
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label))
        return all.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? all.firstMatch
    }

    /// Walks the accessibility tree once: texts, buttons, images and switches that are fully on screen sideways
    /// (rows that scroll sideways run past the edge on purpose).
    private func audit(_ screen: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "F34-audit-\(screen)\(suffix)"
        shot.lifetime = .keepAlways
        add(shot)
        let window = app.windows.firstMatch.frame
        guard let root = try? app.snapshot() else {
            XCTFail("\(screen): немає знімка дерева")
            return
        }
        let kinds: Set<XCUIElement.ElementType> = [.staticText, .button, .image, .switch]
        var queue: [any XCUIElementSnapshot] = [root]
        while let element = queue.popLast() {
            if element.identifier.hasPrefix("fullbleed") { continue }
            // A low scroll view is a row that scrolls sideways: its cards peek past the margin on purpose.
            if element.elementType == .scrollView && element.frame.height < window.height / 2 { continue }
            queue.append(contentsOf: element.children)
            let frame = element.frame
            guard kinds.contains(element.elementType), frame.width > 1, frame.height > 1,
                  frame.minX >= window.minX, frame.maxX <= window.maxX,
                  frame.minY >= window.minY + 50, frame.maxY <= window.maxY - 20,
                  frame.width < window.width - 1 else { continue }
            let left = frame.minX - window.minX, right = window.maxX - frame.maxX
            // 12: a 44-pt button whose glyph, not its frame, sits on the margin (the player grid, J11).
            if left < 11.5 || right < 11.5 {
                problems.append("\(screen)\(suffix): \(element.elementType.rawValue) «\(element.label)» "
                                + "\(element.identifier) зліва \(Int(left.rounded())) справа \(Int(right.rounded()))")
            }
        }
    }

    private func back() {
        var back = app.navigationBars.buttons["BackButton"].firstMatch
        if !back.exists { back = app.navigationBars.buttons.element(boundBy: 0) }
        if back.waitForExistence(timeout: 3) { back.tap() }
    }

    private func open(_ row: String, as screen: String) {
        var target = button(row)
        for _ in 0..<3 where !(target.waitForExistence(timeout: 3) && target.isHittable) {
            app.swipeUp()
            target = button(row)
        }
        XCTAssertTrue(target.exists, "Немає «\(row)»")
        guard target.exists else { return }
        target.tap()
        audit(screen)
        back()
    }

    private func tab(_ index: Int) {
        let item = app.tab(index)
        XCTAssertTrue(item.waitForExistence(timeout: 15))
        item.tap()
    }

    private func walk() {
        tab(0); audit("home")
        tab(1); audit("library")
        // The section titles of the Library («Історія», «Плейлисти») sit below the tiles.
        app.swipeUp(); audit("library-sections"); app.swipeDown(); app.swipeDown()
        for (row, name) in [("Плейлисти", "playlists"), ("Вподобані", "liked"), ("Виконавці", "artists"),
                            ("Завантажено", "downloads")] {
            open(row, as: name)
        }
        tab(2); audit("search")
        tab(0)
        let account = app.navigationBars.descendants(matching: .any)["Акаунт"].firstMatch
        if account.waitForExistence(timeout: 8) {
            account.tap()
            audit("profile")
            open("Уся статистика", as: "statistics")
            back()
        }
        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        if gear.waitForExistence(timeout: 8) {
            gear.tap()
            audit("settings")
            for (row, name) in [("Звук і якість", "sound"), ("Відтворення", "playback"), ("Оформлення", "appearance"),
                                ("Офлайн і дані", "offline"), ("Приватність", "privacy"), ("Комп'ютер і копії", "sync")] {
                open(row, as: name)
            }
            let privacy = button("Приватність")
            if privacy.waitForExistence(timeout: 4) {
                privacy.tap()
                open("Що бачать інші сервіси", as: "services")
                back()
            }
            back()
        }
        let mini = app.staticTexts["Test tone"].firstMatch
        if mini.waitForExistence(timeout: 8) {
            mini.tap()
            audit("player")
            for (name, screen) in [("Черга", "queue"), ("Текст", "lyrics")] {
                let toggle = app.buttons[name].firstMatch
                if toggle.waitForExistence(timeout: 5) {
                    toggle.tap()
                    audit(screen)
                    toggle.tap()
                }
            }
        }
    }

    private func report() {
        let text = XCTAttachment(string: problems.joined(separator: "\n"))
        text.name = "F34-audit\(suffix)"
        text.lifetime = .keepAlways
        add(text)
        problems.forEach { print("F34| \($0)") }
        XCTAssertTrue(problems.isEmpty, "У полях екрана: \(problems.count), список у F34-audit\(suffix)")
    }

    func testMargins() {
        launch(textSize: nil)
        walk()
        report()
    }

    func testMarginsWithLargerText() {
        suffix = "-xl"
        launch(textSize: "UICTContentSizeCategoryXL")
        walk()
        report()
    }

    /// AB6: the card opens the text, its margins hold, and a link hands its address to the system.
    private func aboutArtist(textSize: String?) {
        app = XCUIApplication()
        app.launchArguments += ["-ui_lang", "uk", "-uiTestAbout"]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        let card = app.buttons["artist.about"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        audit("about")
        card.tap()
        let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Концерти")).firstMatch
        XCTAssertTrue(app.buttons["Закрити"].firstMatch.waitForExistence(timeout: 5))
        audit("about-window")
        for _ in 0..<4 where !(link.exists && link.isHittable) { app.swipeUp() }
        audit("about-window-end")
        XCTAssertTrue(link.isHittable)
        link.tap()
        XCTAssertEqual(app.state, .runningForeground)
        for _ in 0..<4 where !app.buttons["Закрити"].firstMatch.isHittable { app.swipeDown() }
        app.buttons["Закрити"].firstMatch.tap()
        let opened = app.staticTexts["uitest.opened"].firstMatch
        XCTAssertTrue(opened.waitForExistence(timeout: 5))
        XCTAssertEqual(opened.label, "https://www.youtube.com/@shugar-concert")
    }

    func testAboutArtist() {
        aboutArtist(textSize: nil)
        report()
    }

    func testAboutArtistWithLargerText() {
        suffix = "-xl"
        aboutArtist(textSize: "UICTContentSizeCategoryXL")
        report()
    }
}
