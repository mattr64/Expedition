import XCTest

/// Runs on an iPad simulator. Pages come from the internet, so it needs a connection.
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
        // iPadOS remembers the last window size. A double tap at the top fills the screen.
        if app.windows.firstMatch.frame.width < 700 {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 16)).doubleTap()
        }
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
        XCTAssertTrue(app.buttons["New Tab"].waitForExistence(timeout: 5))
        shot("tabs")
        app.buttons["New Tab"].tap()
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
}
