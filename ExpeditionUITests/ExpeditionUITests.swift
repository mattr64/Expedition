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
                               "-splitViewWhenUnfolded", split ? "YES" : "NO", "-jimothyLaunchAnimation", "NO", "-splitFraction", "0.5"] + extra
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
        XCTAssertTrue(app.buttons["New Tab, Left"].firstMatch.waitForExistence(timeout: 5))
        shot("tabs")
        // The row of tabs behind has one too.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New Tab, Left'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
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
        XCTAssertEqual(tabs.value as? String, "1 left, 1 right")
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
        XCTAssertEqual(app.buttons["Tabs"].value as? String, "1 left, 1 right")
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
        XCTAssertEqual(app.buttons["Tabs"].value as? String, "1 left, 1 right")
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

    /// Tabs belong to a side, can be dragged across, and stay put when split view is closed and reopened.
    func testSides() {
        launch(split: true, pages: ["https://example.com", "https://www.iana.org/domains/reserved", "https://en.wikipedia.org/wiki/Raccoon"])
        let count = app.buttons["Tabs"]
        XCTAssertEqual(count.value as? String, "2 left, 1 right")
        shot("sides-start")
        let example = tabNamed("Example"), raccoon = tabNamed("Raccoon")
        XCTAssertTrue(raccoon.waitForExistence(timeout: 20))
        example.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 1, thenDragTo: raccoon.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.7)
        Thread.sleep(forTimeInterval: 2)
        shot("sides-moved")
        XCTAssertEqual(count.value as? String, "1 left, 2 right")
        XCTAssertGreaterThan(example.frame.minX, raccoon.frame.minX)
        // Collapse, then split again.
        app.buttons["Split View"].tap()
        Thread.sleep(forTimeInterval: 1)
        shot("sides-one-page")
        XCTAssertEqual(count.value as? String, "1 left, 2 right")
        app.buttons["Split View"].tap()
        Thread.sleep(forTimeInterval: 1)
        shot("sides-again")
        XCTAssertEqual(count.value as? String, "1 left, 2 right")
        let middle = app.windows.firstMatch.frame.midX
        XCTAssertLessThan(app.buttons.matching(NSPredicate(format: "label ENDSWITH ', tab' AND value == 'Left'")).firstMatch.frame.maxX, middle)
        XCTAssertGreaterThan(raccoon.frame.minX, middle)
        XCTAssertGreaterThan(example.frame.minX, middle)
        count.tap()
        Thread.sleep(forTimeInterval: 1.5)
        shot("sides-grid")
        app.buttons["Done"].tap()
        // And after quitting and reopening.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.terminate()
        app.launchArguments = ["-jimothyLaunchAnimation", "NO", "-splitViewWhenUnfolded", "YES"]
        app.launch()
        XCTAssertTrue(count.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(count.value as? String, "1 left, 2 right")
    }

    /// A floating keyboard mustn't push the pages up. A docked one should.
    func testFloatingKeyboard() {
        launch(split: true)
        let page = app.webViews.firstMatch
        let full = page.frame.height
        app.typeKey("l", modifierFlags: .command)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        if keyboard.frame.width < 500 { keyboard.pinch(withScale: 3, velocity: 2); Thread.sleep(forTimeInterval: 2) }   // left floating last time
        shot("kb-docked")
        XCTAssertLessThan(page.frame.height, full - 100)
        keyboard.pinch(withScale: 0.3, velocity: -2)
        Thread.sleep(forTimeInterval: 2)
        shot("kb-floating")
        XCTAssertLessThan(keyboard.frame.width, 500, "The keyboard should be floating by now")
        XCTAssertEqual(page.frame.height, full, accuracy: 2)
        XCTAssertFalse(app.textFields.firstMatch.frame.intersects(keyboard.frame))
        // Move it up by its handle.
        let handle = keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 12))
        handle.press(forDuration: 0.2, thenDragTo: handle.withOffset(CGVector(dx: 60, dy: -250)))
        Thread.sleep(forTimeInterval: 1.5)
        shot("kb-floating-up")
        XCTAssertEqual(page.frame.height, full, accuracy: 2)
        // As low as iPadOS allows. In a small window that can be on top of the address bar, which should move clear.
        let window = app.windows.firstMatch
        func dragKeyboard(to point: CGVector) {
            keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 22))
                .press(forDuration: 0.5, thenDragTo: window.coordinate(withNormalizedOffset: .zero).withOffset(point), withVelocity: 600, thenHoldForDuration: 1)
            Thread.sleep(forTimeInterval: 2)
        }
        dragKeyboard(to: CGVector(dx: 200, dy: window.frame.height - 25))
        shot("kb-low")
        print("KB", keyboard.frame, "BAR", app.textFields.firstMatch.frame, "WINDOW", window.frame)
        XCTAssertLessThan(keyboard.frame.width, 500)
        XCTAssertFalse(app.textFields.firstMatch.frame.intersects(keyboard.frame))
        XCTAssertEqual(page.frame.height, full, accuracy: 2)
        // Dropped at the bottom of the screen, it docks again.
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").frame
        dragKeyboard(to: CGVector(dx: screen.midX - window.frame.minX, dy: screen.height - 14 - window.frame.minY))
        shot("kb-docked-again")
        // The drop doesn't always take in the iPad mini simulator, so only check the page if it did.
        if keyboard.frame.width > 500 { XCTAssertLessThan(page.frame.height, full - 100) }
    }

    /// Every way of moving a tab with the rows showing. Runs on an iPad or an unfolded Duo.
    func testDragTabs() {
        launch(split: true, pages: ["https://example.com", "https://www.iana.org/domains/reserved", "https://example.org"],
               extra: ["-tabStrip", "YES"])
        continueAfterFailure = true
        let count = app.buttons["Tabs"], window = app.windows.firstMatch
        func tab(_ side: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label ENDSWITH ', tab' AND value == %@", side)).firstMatch
        }
        func drag(_ side: String, to end: XCUICoordinate, hold: Double = 0.05) {
            tab(side).coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
                .press(forDuration: hold, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 1)
        }
        func onTab(_ side: String, _ x: CGFloat) -> XCUICoordinate { tab(side).coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)) }
        func onPage(_ x: CGFloat) -> XCUICoordinate { window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)) }
        func check(_ expected: String, _ what: String) {
            print("DRAG", what, "->", count.value as? String ?? "?")
            XCTAssertEqual(count.value as? String, expected, what)
        }
        check("2 left, 1 right", "start")
        drag("Left", to: onTab("Right", 0.9)); check("1 left, 2 right", "row to row, no hold")
        drag("Right", to: onTab("Left", 0.9)); check("2 left, 1 right", "and back")
        drag("Left", to: onPage(0.75)); check("1 left, 2 right", "onto the page")
        drag("Right", to: onPage(0.25), hold: 0.4); check("2 left, 1 right", "onto the page, held")
        drag("Left", to: onTab("Right", 1).withOffset(CGVector(dx: 60, dy: 0)), hold: 1); check("1 left, 2 right", "empty part of the row, long hold")
        // Dropped on its own page, nothing changes.
        drag("Right", to: onPage(0.8)); check("1 left, 2 right", "own page")
        // Reorder.
        let first = tab("Right").label
        drag("Right", to: onTab("Right", 1).withOffset(CGVector(dx: 190, dy: 0)))
        XCTAssertNotEqual(tab("Right").label, first, "The first tab should have moved along")
        // A tap still chooses, and a long hold opens the menu.
        let other = tab("Right"); other.tap()
        XCTAssertTrue(other.isSelected)
        tab("Left").press(forDuration: 1)
        let move = app.buttons["Move to Right Side"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5)); shot("tab-menu")
        move.tap(); Thread.sleep(forTimeInterval: 1); check("1 left, 3 right", "menu")
    }

    /// With one page showing, a tab dropped on the right of it opens split view.
    func testDragTabToSplit() {
        launch(split: false, pages: ["https://example.com", "https://www.iana.org/domains/reserved"], extra: ["-tabStrip", "YES"])
        let tab = tabNamed("Example")
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)), withVelocity: .default, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 2)
        shot("tab-split")
        XCTAssertEqual(app.buttons["Split View"].value as? String, "On")
        XCTAssertEqual(app.buttons["Tabs"].value as? String, "1 left, 1 right")
        XCTAssertGreaterThan(tab.frame.minX, app.windows.firstMatch.frame.midX)
    }
}
