#if os(macOS)
import XCTest

@MainActor
final class MacBrowserUITests: XCTestCase {
    func testLauncherSaveCurrentPageManageAndOpenCard() throws {
        continueAfterFailure = false
        let url = try localBookmarkFixtureURL()
        let app = makeMacTestApplication()
        app.launchEnvironment = [
            "MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1", "MSIGN_DEMO_CARDS": "2",
            "MSIGN_DEMO_PREVIEW": "0",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.mac-browser.\(UUID().uuidString)"
        ]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-bridgeEnabled", "NO",
                               "--show-main-window"]
        app.launch()
        defer { app.terminate() }

        let browserTab = app.descendants(matching: .any)["sidebar.browser"].firstMatch
        XCTAssertTrue(browserTab.waitForPresence(timeout: 15))
        browserTab.click()
        XCTAssertTrue(app.buttons["browser.tile.mpass"].waitForPresence(timeout: 15))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let toolbar = app.windows.firstMatch.toolbars.firstMatch
        XCTAssertEqual(app.textFields.matching(identifier: "browser.address").count, 1)
        let address = toolbar.textFields["browser.address"].firstMatch
        XCTAssertTrue(address.exists)
        app.typeKey("l", modifierFlags: .command)
        address.typeText(url + "\n")
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Local bookmark fixture"].waitForPresence(timeout: 15))

        XCTAssertTrue(address.exists)
        XCTAssertEqual(address.value as? String, URL(string: url)?.host)
        app.typeKey("l", modifierFlags: .command)
        XCTAssertEqual(address.value as? String, url)
        let menu = toolbar.buttons["browser.bookmarks"].firstMatch
        menu.click()
        app.buttons["bookmark.savePage"].click()
        let title = app.textFields["bookmark.title"].firstMatch
        XCTAssertTrue(title.waitForPresence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Bookmark fixture")
        XCTAssertEqual(app.textFields["bookmark.url"].value as? String, url)
        app.buttons["bookmark.save"].click()

        menu.click()
        XCTAssertTrue(app.buttons["bookmark.editCurrent"].exists)
        app.buttons["bookmark.manage"].click()
        XCTAssertTrue(app.buttons["bookmark.edit.mpass"].waitForPresence(timeout: 5))
        app.buttons["bookmark.add"].click()
        XCTAssertEqual(app.textFields["bookmark.title"].firstMatch.value as? String, "")
        XCTAssertEqual(app.textFields["bookmark.url"].firstMatch.value as? String, "")
        app.buttons["Cancel"].firstMatch.click()
        app.buttons["bookmark.edit.mpass"].click()
        XCTAssertEqual(app.textFields["bookmark.title"].firstMatch.value as? String, "MPass")
        app.buttons["Cancel"].firstMatch.click()
        app.buttons["Done"].firstMatch.click()
        app.buttons["browser.home"].firstMatch.click()
        XCTAssertTrue(app.buttons["browser.tile.mpass"].waitForPresence(timeout: 5))
        let card = app.descendants(matching: .any)["sidebar.card"].firstMatch
        card.click()
        XCTAssertTrue(app.buttons["Read the card again"].firstMatch.waitForPresence(timeout: 5))
    }
}
#endif
