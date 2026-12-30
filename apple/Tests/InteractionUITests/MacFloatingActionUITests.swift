import XCTest

#if os(macOS)
/// Exercises the production macOS workspace with fictional inputs and an injected signer.
@MainActor
final class MacFloatingActionUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testActionRemainsAtBottomWhileScrollingAndResizing() {
        for (language, theme) in [("en", "light"), ("ro", "light"), ("ru", "dark")] {
            let app = launch(language: language, theme: theme)
            defer { app.terminate() }
            let window = app.windows.firstMatch
            let sign = app.buttons["sign.submit"].firstMatch
            assertFloating(sign, in: window)
            // The initial window can be 900 points wide. Leave room at the right of
            // the hosted display before the first gesture grows it to 940.
            let shift = 16 - window.frame.minX
            if abs(shift) > 2 {
                let title = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                    .withOffset(CGVector(dx: 0, dy: 12))
                title.click(forDuration: 0.2, thenDragTo: title.withOffset(CGVector(dx: shift, dy: 0)))
            }
            // Leave enough width above the content minimum to observe a real shrink
            // across native drag rounding and localized window chrome.
            resize(window, width: 940, height: 650)
            wait("Window reaches compact size", in: app) { abs(window.frame.width - 940) < 10 }
            assertFloating(sign, in: window)
            XCTAssertTrue(sign.isEnabled)
            let position = sign.frame
            let workspace = app.scrollViews["signing.workspace"].firstMatch
            XCTAssertTrue(workspace.exists)
            let lastFile = app.descendants(matching: .any)["sign.options.note.txt"].firstMatch
            XCTAssertTrue(lastFile.exists)
            let filePosition = lastFile.frame.minY
            workspace.scroll(byDeltaX: 0, deltaY: -600)
            wait("Document content scrolls", in: app) { lastFile.frame.minY < filePosition - 20 }
            assertFloating(sign, in: window)
            XCTAssertEqual(sign.frame.minY, position.minY, accuracy: 3)
            XCTAssertEqual(sign.frame.minX, position.minX, accuracy: 3)
            attach(window, name: "floating-sign-\(language)-\(theme)")

            let before = window.frame
            // Shrink toward the supported minimum. Growing can hit a hosted display's edge.
            resize(window, width: 860, height: 620)
            wait("Window shrinks to the compact minimum", in: app) {
                let width = window.frame.width
                return width < before.width - 50 && abs(width - 860) < 20
            }
            assertFloating(sign, in: window)
            XCTAssertEqual(window.frame.maxX - sign.frame.maxX, before.maxX - position.maxX, accuracy: 3)
            XCTAssertEqual(window.frame.maxY - sign.frame.maxY, before.maxY - position.maxY, accuracy: 3)
            attach(window, name: "floating-sign-resized-\(language)")
        }
    }

    func testUnavailableAndBusyCardsKeepActionDisabled() {
        for scenario in ["no-reader", "reading", "signing"] {
            let app = launch(scenario: scenario)
            defer { app.terminate() }
            let sign = app.buttons["sign.submit"].firstMatch
            assertFloating(sign, in: app.windows.firstMatch, enabled: false)
            XCTAssertFalse(sign.isEnabled, scenario)
            XCTAssertFalse(app.secureTextFields.firstMatch.exists)
            attach(app.windows.firstMatch, name: "floating-sign-disabled-\(scenario)")
        }
    }

    func testClickAndKeyboardShortcutCompleteMockBatch() {
        for useShortcut in [false, true] {
            let app = launch()
            defer { app.terminate() }
            let sign = app.buttons["sign.submit"].firstMatch
            assertFloating(sign, in: app.windows.firstMatch)
            if useShortcut { app.typeKey(.return, modifierFlags: .command) }
            else { sign.click() }
            wait("Mock batch completes", in: app) {
                app.descendants(matching: .any).matching(identifier: "sign.result").count == 2 && !sign.exists
            }
            XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        }
    }

    func testEmptyQueueHasNoFloatingAction() {
        let app = launch(files: ":")
        defer { app.terminate() }
        XCTAssertTrue(app.scrollViews["signing.workspace"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["sign.submit"].exists)
    }

    func testSignResultOpensSignatureInspector() {
        let app = launch(scenario: "success", files: "fixture-single")
        defer { app.terminate() }
        let shortcut = app.buttons["document.signatures"].firstMatch
        XCTAssertTrue(shortcut.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["sign.revealResult"].firstMatch.exists)
        shortcut.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.buttons["verify.disclosure.signature"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(sheet.buttons["document.signatures"].firstMatch.exists)
    }

    func testSignedDocumentsCanBeDismissed() {
        let app = launch(scenario: "success", files: "fixture-single")
        defer { app.terminate() }
        let clear = app.buttons["sign.clearResults"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["sign.openDocuments"].firstMatch.exists)
        // The signed documents stand alone: no card and no room for new files until they are cleared.
        let options = app.descendants(matching: .any)["reader.options"].firstMatch
        XCTAssertFalse(options.exists)
        let choose = app.buttons["Choose files…"].firstMatch
        XCTAssertFalse(choose.exists)
        clear.click()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertTrue(choose.exists)
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sign.revealResult"].firstMatch.exists)
    }

    func testDocumentsOffersSignaturesOnlyOnSignedFiles() {
        let app = launch(scenario: "documents-protection", files: ":", section: "activity")
        defer { app.terminate() }
        let shortcuts = app.buttons.matching(identifier: "document.signatures")
        wait("Three signing results and two protection outputs", in: app) {
            app.buttons.matching(identifier: "documents.openDetails").count == 5 && shortcuts.count == 3
        }
        XCTAssertTrue(app.descendants(matching: .any)["Signed documents"].firstMatch.exists)
        shortcuts.firstMatch.click()
        XCTAssertTrue(app.sheets.firstMatch.buttons["verify.disclosure.signature"].firstMatch.waitForExistence(timeout: 10))
    }

    private func assertFloating(_ button: XCUIElement, in window: XCUIElement, enabled: Bool = true) {
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        XCTAssertEqual(window.buttons.matching(identifier: "sign.submit").count, 1)
        XCTAssertEqual(window.toolbars.buttons.matching(identifier: "sign.submit").count, 0)
        if enabled { XCTAssertTrue(button.isHittable) }
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        XCTAssertGreaterThanOrEqual(button.frame.width, 120)
        XCTAssertGreaterThan(button.frame.midX, window.frame.midX)
        XCTAssertGreaterThan(button.frame.midY, window.frame.midY)
        XCTAssertGreaterThanOrEqual(button.frame.minX, window.frame.minX)
        XCTAssertLessThan(button.frame.maxX, window.frame.maxX)
        XCTAssertLessThan(button.frame.maxY, window.frame.maxY)
        XCTAssertLessThan(window.frame.maxY - button.frame.maxY, 40)
    }

    private func wait(_ message: String, in app: XCUIApplication, condition: @escaping () -> Bool) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let result = XCTWaiter.wait(for: [expectation], timeout: 15)
        if result != .completed, app.windows.firstMatch.exists {
            let window = app.windows.firstMatch
            print("\(message): observed window frame \(window.frame)")
            attach(window, name: "floating-action-failure")
        }
        XCTAssertEqual(result, .completed, message)
    }

    private func resize(_ window: XCUIElement, width: CGFloat, height: CGFloat) {
        // Rounded window corners are outside the resize hit region on newer macOS.
        // Exercise the native straight edges instead of the transparent corner.
        let right = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -1, dy: 0))
        // Drag slowly and hold before release: on a busy Mac a quick release ends the resize half-way.
        right.click(forDuration: 0.2, thenDragTo: right.withOffset(
            CGVector(dx: width - window.frame.width, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.5)
        let bottom = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: 0, dy: -1))
        bottom.click(forDuration: 0.2, thenDragTo: bottom.withOffset(
            CGVector(dx: 0, dy: height - window.frame.height)), withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    private func attach(_ window: XCUIElement, name: String) {
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launch(scenario: String = "ready", files: String = "fixture", language: String = "en",
                        theme: String = "light", section: String = "sign") -> XCUIApplication {
        let app = makeMacTestApplication()
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1",
            "MSIGN_DEMO_PREVIEW": "0", "MSIGN_DEMO_CARDS": "2", "MSIGN_DEMO_FILES": files,
            "MSIGN_DEMO_SCENARIO": scenario, "MSIGN_UI_TEST_SCENARIO": "sign-success",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.mac-floating.\(UUID().uuidString)"]
        app.launchArguments = ["-appLanguage", language, "-AppleLanguages", "(\(language))", "-appTheme", theme,
            "-bridgeEnabled", "NO", "-mainSection", section, "--show-main-window",
            // The app remembers its window between launches. Start from the default size, not from the size the
            // person at this Mac left: a window as wide as the display has no edge left to drag.
            "-NSWindow Frame main", "100 150 900 632 0 0 1470 923 "]
        app.launch()
        return app
    }
}
#endif
