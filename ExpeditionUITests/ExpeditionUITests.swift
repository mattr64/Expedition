import XCTest

/// Runs on an iPad simulator with Expedition filling the screen (iPadOS remembers its last window size). Pages come from the internet, so it needs a connection.
final class ExpeditionUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(split: Bool = false, landscape: Bool = true, pages: [String] = ["https://example.com", "https://en.wikipedia.org/wiki/Raccoon"], extra: [String] = []) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        app = XCUIApplication()
        let urls = pages.map { "\"\($0)\"" }.joined(separator: ",")
        app.launchArguments = ["-savedSession", "{urls=(\(urls));titles=();active=0;}",
                               "-splitViewWhenUnfolded", split ? "YES" : "NO", "-jimothyLaunchAnimation", "NO"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 5)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testLayouts() {
        launch()
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, 700, "Should fill the iPad, not run as a phone app")
        shot("one-landscape")
        app.buttons["Split View"].tap()
        XCTAssertTrue(app.staticTexts["Raccoon"].firstMatch.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)
        shot("split-landscape")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.buttons["Menu"].isHittable)
        shot("split-portrait")
        app.buttons["Split View"].tap()
        Thread.sleep(forTimeInterval: 1)
        shot("one-portrait")
    }

    /// Pages opened while already split, with desktop sites on and off.
    func testSplitSites() {
        for desktop in [true, false] {
            launch(split: true, pages: ["https://www.bbc.co.uk/news", "https://en.wikipedia.org/wiki/Raccoon"], extra: ["-desktopSplit", desktop ? "<true/>" : "<false/>"])
            shot("sites-landscape-desktop-\(desktop)")
            XCUIDevice.shared.orientation = .portrait
            Thread.sleep(forTimeInterval: 2)
            shot("sites-portrait-desktop-\(desktop)")
        }
    }

    func testScreens() {
        launch(split: true)
        app.buttons["Menu"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        shot("menu")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["Split View"].firstMatch.waitForExistence(timeout: 5))
        shot("settings")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        shot("settings-2")
        app.buttons["Done"].tap()
        app.buttons["Tabs"].tap()
        XCTAssertTrue(app.buttons["New Tab"].firstMatch.waitForExistence(timeout: 5))
        shot("tabs")
        // The row of tabs behind has one too.
        app.buttons.matching(identifier: "New Tab").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("start-page")
    }

    func testKeyboard() {
        launch()
        let tabs = app.buttons["Tabs"]
        XCTAssertEqual(tabs.value as? String, "2 open")
        // Straight after launch, before anything has been touched.
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        app.typeText("example.org\n")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(tabs.value as? String, "3 open")
        // Known fault: the first Command-W after launch is ignored in the simulator. Later ones work.
        app.typeKey("w", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1)
        if tabs.value as? String == "3 open" { app.typeKey("w", modifierFlags: .command) }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(tabs.value as? String, "2 open")
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'example.com'")).firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.tab, modifierFlags: .control)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'wikipedia.org'")).firstMatch.waitForExistence(timeout: 5))
        app.typeKey("s", modifierFlags: [.command, .shift])
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.buttons["Split View"].value as? String, "On")
        app.typeKey("f", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 2)
        shot("find")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)   // closes Settings, not a tab or the app
        XCTAssertTrue(app.staticTexts["Settings"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(tabs.value as? String, "2 open")
    }

    private func tabNamed(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label ENDSWITH ', tab'", text)).firstMatch
    }

    func testTabStripAndDivider() {
        launch(split: true)
        XCTAssertTrue(tabNamed("Raccoon").waitForExistence(timeout: 20), "A wide iPad window should show the row of tabs")
        shot("strip")
        let divider = app.descendants(matching: .any)["Divider"].firstMatch
        XCTAssertTrue(divider.exists)
        XCTAssertEqual(divider.value as? String, "50 percent left")
        let middle = divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: -app.windows.firstMatch.frame.width / 6, dy: 0)))
        Thread.sleep(forTimeInterval: 1)
        shot("divider-third")
        XCTAssertEqual(divider.value as? String, "33 percent left")
        divider.doubleTap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(divider.value as? String, "50 percent left")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Close ' AND label CONTAINS 'Raccoon'")).firstMatch.tap()
        XCTAssertTrue(tabNamed("Raccoon").waitForNonExistence(timeout: 5))
    }

    func testDragLink() {
        launch(split: false, pages: ["https://www.iana.org/domains/reserved"])
        let link = app.webViews.links["Domains"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 20))
        let right = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.4))
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 1)
        Thread.sleep(forTimeInterval: 6)
        shot("dropped")
        XCTAssertEqual(app.buttons["Split View"].value as? String, "On")
        XCTAssertEqual(app.buttons["Tabs"].value as? String, "2 open")
        XCTAssertFalse(app.descendants(matching: .any)["Open link on the other side"].exists)
    }

    /// Holding a link for its menu, without dragging it, mustn't leave the drop area behind.
    func testLongPressLink() {
        launch(split: true, pages: ["https://www.iana.org/domains/reserved", "https://example.com"])
        let link = app.webViews.links["Domains"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 20))
        link.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Open on Other Side"].waitForExistence(timeout: 5))
        shot("link-menu")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.85)).tap()
        Thread.sleep(forTimeInterval: 2)
        shot("link-menu-closed")
        XCTAssertFalse(app.descendants(matching: .any)["Open link on the other side"].exists)
        XCTAssertEqual(app.buttons["Tabs"].value as? String, "2 open")
    }

    func testMarkup() {
        launch(pages: ["https://example.com"])
        app.typeKey("m", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 10))
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        Thread.sleep(forTimeInterval: 1)
        shot("markup")
        app.buttons["Share"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Copy"].firstMatch.waitForExistence(timeout: 25))
        shot("markup-share")
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.6)).tap()   // puts the share sheet away
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Throw Away"].waitForExistence(timeout: 5))
        app.buttons["Throw Away"].tap()
        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 5))
    }

    func testJimothy() {
        launch(pages: ["https://example.com"])
        app.typeKey("t", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1.5)
        shot("jimothy-typing")
        app.buttons["Cancel"].tap()
        let jimothy = app.buttons["Jimothy"]
        XCTAssertTrue(jimothy.waitForExistence(timeout: 5))
        XCTAssertEqual(jimothy.value as? String, "Awake")
        jimothy.tap()
        Thread.sleep(forTimeInterval: 0.2)
        shot("jimothy-poked")
        for _ in 1...4 { jimothy.tap() }
        shot("jimothy-gone")
        Thread.sleep(forTimeInterval: 1.8)
        shot("jimothy-dizzy")
    }

    /// He lasts 20 seconds by day and 90 at night.
    func testJimothySleeps() {
        launch(pages: ["https://example.com"])
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        let jimothy = app.buttons["Jimothy"]
        let asleep = expectation(for: NSPredicate(format: "value == 'Asleep'"), evaluatedWith: jimothy)
        wait(for: [asleep], timeout: 110)
        Thread.sleep(forTimeInterval: 1)
        shot("jimothy-asleep")
        jimothy.tap()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(jimothy.value as? String, "Awake")
    }
}
