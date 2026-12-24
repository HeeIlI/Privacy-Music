import XCTest

/// Probe only: a tab tapped, then a swipe at once or after a pause, many times over.
final class SwipeStressUITests: XCTestCase {
    func testSwipeAfterTap() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.snow", "NO", "-phone.classicTabs", "NO", "-uiTestTones", "-probe.swipe"]
        app.launch()
        let home = app.buttons["Змінити Головну"].firstMatch
        let library = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Плейлисти")).firstMatch
        let log = app.staticTexts["probe.log"].firstMatch
        XCTAssertTrue(app.staticTexts["Test tone"].firstMatch.waitForExistence(timeout: 20))
        let width = app.windows.firstMatch.frame.width
        func shown(_ element: XCUIElement, _ limit: TimeInterval) -> Bool {
            let deadline = Date().addingTimeInterval(limit)
            repeat {
                if element.exists {
                    let frame = element.frame
                    if !frame.isEmpty, frame.minX >= 0, frame.maxX <= width + 1 { return true }
                }
                Thread.sleep(forTimeInterval: 0.3)
            } while Date() < deadline
            return false
        }
        var passed = 0, total = 0
        for round in 0..<20 {
            app.tabBars.buttons.element(boundBy: 1).tap()
            guard shown(library, 12) else { print("PMSWIPE \(round) library not shown"); continue }
            app.tabBars.buttons.element(boundBy: 0).tap()
            guard shown(home, 12) else { print("PMSWIPE \(round) home not shown"); continue }
            let paused = round % 2 == 1
            if paused { Thread.sleep(forTimeInterval: 4) }
            app.swipeLeft()
            let ok = shown(library, 8)
            total += 1
            if ok { passed += 1 }
            print("PMSWIPE \(round) paused=\(paused) ok=\(ok)")
            if !ok || round < 2 { print("PMSWIPE \(round) LOG \(log.exists ? log.label : "-")") }
        }
        print("PMSWIPE RESULT \(passed)/\(total)")
        XCTAssertEqual(passed, total, "свайп після дотику: \(passed) з \(total)")
    }
}
