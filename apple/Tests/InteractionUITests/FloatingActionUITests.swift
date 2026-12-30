import XCTest

/// Native layout and disabled-state checks using fictional cards and an injected signer.
@MainActor
final class FloatingActionUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSignActionStaysVisibleWhileScrollingAndRotating() {
        defer { XCUIDevice.shared.orientation = .portrait }
        for theme in ["light", "dark"] {
            let app = launch("ready", theme: theme)
            let sign = app.buttons["sign.submit"].firstMatch
            assertFloating(sign, in: app)
            XCTAssertTrue(sign.isEnabled)
            let initial = sign.frame
            app.scrollViews.firstMatch.swipeUp()
            assertFloating(sign, in: app)
            XCTAssertEqual(sign.frame.minY, initial.minY, accuracy: 3, "Scrolling must not move the Sign action")
            attach(name: "floating-sign-\(theme)-portrait")

            XCUIDevice.shared.orientation = .landscapeLeft
            // Foldable and windowed scenes need not match the physical device's aspect ratio.
            // Validate the controls in the resulting scene rather than assuming it is wider than tall.
            XCTAssertEqual(XCUIDevice.shared.orientation, .landscapeLeft)
            assertFloating(sign, in: app)
            XCTAssertTrue(sign.isEnabled)
            attach(name: "floating-sign-\(theme)-landscape")
        }
    }

    func testUnavailableAndBusyCardsKeepSignDisabled() {
        for (scenario, theme) in [("no-reader", "light"), ("reading", "dark"), ("signing", "light")] {
            let app = launch(scenario, theme: theme)
            if scenario != "signing" { app.selectSigningMethod("reader") }
            let sign = app.buttons["sign.submit"].firstMatch
            assertFloating(sign, in: app, hittable: false)
            XCTAssertFalse(sign.isEnabled, scenario)
            XCTAssertFalse(app.secureTextFields.firstMatch.exists)
            attach(name: "disabled-sign-\(scenario)-\(theme)")
        }
    }

    func testFloatingActionFitsAccessibilityText() {
        let app = launch("ready", accessibilityText: true)
        let sign = app.buttons["sign.submit"].firstMatch
        assertFloating(sign, in: app)
        XCTAssertTrue(sign.isEnabled)
        XCTAssertLessThan(sign.frame.height, app.frame.height / 4, "The action must leave room for document content")
        XCTAssertEqual(sign.label, "Continue", "The guided mobile action advances to PIN confirmation")
        XCTAssertEqual(sign.value as? String, "Sign 2 documents", "Keep the complete document count accessible")
        attach(name: "floating-sign-accessibility-text")
    }

    func testEarlierSignersFollowTheNewSignaturesChoicesAndOpenTheirDetails() {
        let app = launch("ready-multiple", files: "fixture-single")
        let second = app.buttons["sign.existing.signer.2"].firstMatch
        XCTAssertTrue(second.waitForPresence(timeout: 10))
        XCTAssertTrue(second.label.contains("Rusu Ana"), second.label)
        let format = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "sign.selectedFormat.")).firstMatch
        XCTAssertLessThan(format.frame.maxY, app.buttons["sign.existing.signer.1"].firstMatch.frame.minY)
        attach(name: "existing-signers")
        second.tapWhenReady()
        let done = app.buttons["sign.existing.done"]
        XCTAssertTrue(done.waitForPresence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Signature 2"].exists)
        attach(name: "existing-signer-details")
        done.tapWhenReady()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }

    func testBrowserActionsRetainMinimumTouchTargets() throws {
        let url = try localBookmarkFixtureURL()
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_DEMO_TAB": "browser",
                                 "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.browser.\(UUID().uuidString)"]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-bridgeEnabled", "NO"]
        app.launch()
        let menu = app.buttons["browser.bookmarks"].firstMatch
        XCTAssertTrue(app.buttons["browser.tile.mpass"].waitForPresence(timeout: 15))
        let authentication = app.buttons["browser.authentication"].firstMatch
        XCTAssertEqual(authentication.label, "Card reader or USB token")
        XCTAssertFalse((authentication.value as? String ?? "").isEmpty)
        XCTAssertFalse(app.switches.firstMatch.exists, "The iOS signing connection is automatic")
        if UIDevice.current.userInterfaceIdiom == .pad {
            let destination = app.segmentedControls["browser.destination"].firstMatch
            XCTAssertTrue(destination.exists)
            destination.buttons["Alongside app"].tapWhenReady()
            XCTAssertTrue(app.staticTexts["Keep eSemnBun visible beside your browser."].exists)
            destination.buttons["In app"].tapWhenReady()
        }
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let field = app.textFields["browser.address"].firstMatch
        let tile = app.buttons["browser.tile.mpass"].firstMatch
        let wide = app.segmentedControls["browser.destination"].firstMatch.exists
        if wide { XCTAssertLessThan(field.frame.midY, tile.frame.minY) }
        else { XCTAssertGreaterThan(field.frame.midY, tile.frame.maxY) }
        attach(name: "browser-native-launcher")
        let invalid = app.staticTexts["Enter a valid web address (https://)."]
        // Go on an empty address ends the editing without a message.
        field.tapWhenReady()
        XCTAssertTrue(field.waitForKeyboardFocus(true))
        field.typeText("\n")
        XCTAssertTrue(field.waitForKeyboardFocus(false), "Go on an empty address must release the keyboard")
        XCTAssertFalse(invalid.exists, "An empty address is not an invalid one")
        field.tapWhenReady()
        field.typeText("ftp://example.org\n")
        XCTAssertTrue(invalid.waitForPresence(timeout: 5))
        // The keyboard stays for a correction; a phone's own control and a tap on the launcher put it away.
        XCTAssertTrue(field.waitForKeyboardFocus(true))
        attach(name: "browser-native-invalid-address")
        if UIDevice.current.userInterfaceIdiom == .phone {
            app.buttons["browser.hideKeyboard"].firstMatch.tapWhenReady()
            XCTAssertTrue(field.waitForKeyboardFocus(false), "The keyboard control must release the keyboard")
            field.tapWhenReady()
            XCTAssertTrue(field.waitForKeyboardFocus(true))
        }
        app.staticTexts["Favorites"].firstMatch.tap()
        XCTAssertTrue(field.waitForKeyboardFocus(false), "A tap on the launcher must release the keyboard")
        field.tapWhenReady()
        app.buttons["browser.clearAddress"].firstMatch.tapWhenReady()
        field.typeText(url + "?first=1\n")
        let page = app.webViews.firstMatch.staticTexts["Local bookmark fixture"]
        XCTAssertTrue(page.waitForPresence(timeout: 15))
        XCTAssertEqual(field.value as? String, "127.0.0.1")
        field.tapWhenReady()
        XCTAssertEqual(field.value as? String, url + "?first=1")
        app.buttons["browser.clearAddress"].firstMatch.tapWhenReady()
        field.typeText(url + "\n")
        let back = app.buttons["browser.back"].firstMatch
        XCTAssertTrue(back.waitUntilReady(), "Typing a new URL must add a history entry")
        for button in [back, app.buttons["Reload"].firstMatch, app.buttons["browser.actions"].firstMatch] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        attach(name: "browser-native-actions")
        menu.tapWhenReady()
        app.buttons["bookmark.savePage"].firstMatch.tapWhenReady()
        XCTAssertEqual(app.textFields["bookmark.title"].firstMatch.value as? String, "Bookmark fixture")
        XCTAssertEqual(app.textFields["bookmark.url"].firstMatch.value as? String, url)
        app.buttons["bookmark.save"].firstMatch.tapWhenReady()
        menu.tapWhenReady()
        app.buttons["bookmark.editCurrent"].firstMatch.tapWhenReady()
        app.buttons["Cancel"].firstMatch.tapWhenReady()
        app.buttons["browser.actions"].firstMatch.tapWhenReady()
        XCTAssertTrue(app.buttons["Share"].firstMatch.exists)
        if !wide { XCTAssertTrue(app.buttons["Forward"].firstMatch.exists) }
        app.buttons["browser.home"].firstMatch.tapWhenReady()
        XCTAssertTrue(field.waitForPresence(timeout: 5))
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                     "browser.tile.", "Bookmark fixture")).firstMatch
        XCTAssertTrue(saved.exists)
        // The saved name takes two lines. Beside a one-line name its tile still starts at the same height.
        if saved.frame.minX > tile.frame.minX {
            XCTAssertEqual(saved.frame.minY, tile.frame.minY, accuracy: 1, "A long name must not move its tile's icon")
        }
        attach(name: "browser-native-long-name")
        XCTAssertFalse(app.webViews.firstMatch.exists)
        // The launcher's own tap handling leaves a tile its action.
        saved.tapWhenReady()
        XCTAssertTrue(page.waitForPresence(timeout: 15), "A tile must still open its site")
    }

    private func assertFloating(_ button: XCUIElement, in app: XCUIApplication, hittable: Bool = true) {
        XCTAssertTrue(button.waitForPresence(timeout: 15))
        XCTAssertEqual(app.buttons.matching(identifier: "sign.submit").count, 1)
        let tabs = app.tabBars.firstMatch
        var previous: [CGRect] = []
        var matchingSamples = 0
        // Orientation changes return before accessibility finishes transforming the scene.
        // Wait for stable geometry without making the expected layout part of the wait.
        let settled = NSPredicate { _, _ in
            let frames = [app.frame, button.frame, tabs.exists ? tabs.frame : .null]
            guard !frames[0].isEmpty, !frames[1].isEmpty else {
                matchingSamples = 0
                return false
            }
            matchingSamples = frames == previous ? matchingSamples + 1 : 0
            previous = frames
            return matchingSamples >= 2
        }
        let ready = XCTNSPredicateExpectation(predicate: settled, object: nil)
        guard XCTWaiter.wait(for: [ready], timeout: 15) == .completed else {
            XCTFail("Workspace and action geometry did not settle")
            return
        }
        if hittable {
            let accessible = NSPredicate(format: "hittable == true")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: accessible, object: button)], timeout: 10), .completed)
        }
        let workspace = previous[0], action = previous[1], navigation = previous[2]
        XCTAssertGreaterThan(action.midY, workspace.midY, "The action belongs at the bottom of the workspace")
        XCTAssertGreaterThanOrEqual(action.minX, workspace.minX)
        XCTAssertLessThanOrEqual(action.maxX, workspace.maxX)
        XCTAssertLessThan(action.maxY, workspace.maxY)
        XCTAssertGreaterThanOrEqual(action.height, 44)
        if !navigation.isNull && navigation.minY > workspace.midY {
            XCTAssertLessThanOrEqual(action.maxY, navigation.minY, "Sign must not overlap bottom navigation")
        }
    }

    private func attach(name: String) {
        // Capture the display so rotated windows are not cropped using portrait bounds.
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launch(_ scenario: String, theme: String = "light", accessibilityText: Bool = false,
                        tab: String = "sign", files: String = "fixture") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1",
            "MSIGN_DEMO_PREVIEW": "0", "MSIGN_DEMO_CARDS": "2", "MSIGN_DEMO_FILES": files,
            "MSIGN_DEMO_TAB": tab, "MSIGN_DEMO_SCENARIO": scenario, "MSIGN_UI_TEST_SCENARIO": "sign-success",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.floating.\(UUID().uuidString)"]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-appTheme", theme, "-bridgeEnabled", "NO"]
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }
}

private extension XCUIElement {
    /// The field's own focus: the simulator shows no software keyboard while a hardware one is connected.
    @MainActor
    func waitForKeyboardFocus(_ focused: Bool, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "hasKeyboardFocus == %@", NSNumber(value: focused))
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if predicate.evaluate(with: self) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return false
    }
}
