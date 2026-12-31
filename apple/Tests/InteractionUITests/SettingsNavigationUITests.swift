#if os(iOS)
import XCTest

@MainActor
final class SettingsNavigationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(tab: String = "sign", scenario: String = "ready", language: String = "en",
                        files: Bool = false) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1",
            "MSIGN_DEMO_CARDS": "2", "MSIGN_DEMO_SHARED_PINS": "1",
            "MSIGN_DEMO_TAB": tab, "MSIGN_DEMO_SCENARIO": scenario,
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.settings.\(UUID())"]
        if files { app.launchEnvironment["MSIGN_DEMO_FILES"] = "fixture-single" }
        app.launchArguments = ["-appLanguage", language, "-AppleLanguages", "(\(language))",
                               "-appTheme", "light", "-bridgeEnabled", "NO"]
        app.launch()
        return app
    }

    func testSettingsCombinesCardsPINsAndPreferencesInBothOrientations() {
        let app = launch()
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.buttons["sign.pickFiles"].waitForPresence(timeout: 20))
        XCTAssertTrue(app.buttons["sign.pickFiles"].isHittable)
        XCTAssertTrue(app.buttons["signing.nfc.help"].isHittable)
        let readerChange = app.buttons["reader.changePIN"]
        XCTAssertFalse(readerChange.exists)
        capture(app, "sign-portrait-illustration")
        let methodY = app.buttons["signing.method"].frame.minY
        let documentActionY = app.buttons["sign.pickFiles"].frame.minY
        app.selectSigningMethod("reader")
        XCTAssertEqual(app.buttons["signing.method"].frame.minY, methodY, accuracy: 1)
        XCTAssertEqual(app.buttons["sign.pickFiles"].frame.minY, documentActionY, accuracy: 1)
        XCTAssertTrue(app.descendants(matching: .any)["signing.reader.cards"].exists)
        let pager = app.scrollViews["home.card.pager"]
        XCTAssertTrue(pager.waitForPresence(timeout: 5))
        // Duo's system tab rail occupies part of the app frame. Measure the usable
        // content column shared by the card and fixed document action instead.
        XCTAssertGreaterThanOrEqual(pager.frame.width,
                                    min(400, app.buttons["sign.pickFiles"].frame.width) - 12)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Popescu Ion")).firstMatch.exists)
        capture(app, "sign-portrait-actual-reader-card")
        XCTAssertFalse(app.buttons["sign.cardDetails"].exists)
        // The change is an entry of the card's menu, which closes when it is chosen.
        let options = app.buttons["reader.options"]
        options.tapWhenReady()
        XCTAssertTrue(readerChange.waitForPresence(timeout: 5))
        XCTAssertFalse(app.buttons["pin.newWithPUK.unavailable"].isEnabled)
        openAndCancelPINChange(from: readerChange, returningTo: options, in: app)
        selectTab("Settings", in: app)
        let method = app.buttons["settings.signingMethod"]
        assertSelection("Card reader", in: method)
        capture(app, "settings-top")
        // Isolated screenshot fixtures cannot switch on real hardware.
        XCTAssertFalse(app.descendants(matching: .any)["settings.demoMode"].exists)
        XCTAssertTrue(method.isHittable)
        reveal(app.buttons["card.savedPINs"], in: app)
        capture(app, "settings-portrait")
        XCTAssertFalse(app.buttons["signing.method"].exists)
        let help = app.buttons["settings.help"]
        reveal(help, in: app)
        help.tapWhenReady()
        XCTAssertTrue(app.descendants(matching: .any)["settings.help.page"].waitForPresence(timeout: 5))
        closeSheet(app, returningTo: help)
        if !app.buttons["card.savedPINs"].isHittable { app.swipeDown() }
        app.buttons["card.savedPINs"].tapWhenReady()
        let cardID = "14" + String(repeating: "0", count: 37) + "1"
        app.buttons["savedCard.identity." + cardID].tapWhenReady()
        XCTAssertTrue(app.buttons["savedPIN.delete." + cardID].waitForPresence(timeout: 5))
        let savedChange = app.buttons["savedCard.changePIN." + cardID]
        reveal(savedChange, in: app)
        capture(app, "settings-saved-card-change-pin")
        openAndCancelPINChange(from: savedChange, in: app)
        app.navigationBars.buttons.firstMatch.tapWhenReady()
        app.navigationBars.buttons.firstMatch.tapWhenReady()
        XCTAssertTrue(method.waitForPresence(timeout: 5))
        capture(app, "settings-after-pin-dismissal")
        for _ in 0..<3 where !method.isHittable { app.swipeDown() }
        capture(app, "settings-returned")
        app.selectSettingsSigningMethod("nfc")
        selectTab("Sign", in: app)
        assertSelection("NFC", in: app.buttons["signing.method"])
        selectTab("Settings", in: app)
        app.selectSettingsSigningMethod("reader")
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 3)
        reveal(method, in: app)
        capture(app, "settings-landscape")
        selectTab("Sign", in: app)
        let choose = app.buttons["sign.pickFiles"]
        guard choose.waitUntilReady() else { return }
        XCTAssertTrue(app.descendants(matching: .any)["signing.reader.cards"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["signing.steps"].exists)
        capture(app, "sign-landscape-compact-card")
        // A stale PIN keyboard inset can leave a tappable button covering the heading.
        // The tab bar remains at the real bottom even when the app frame is still rotating.
        if UIDevice.current.userInterfaceIdiom == .pad, let tabs = app.tabBars.allElementsBoundByIndex.first,
           tabs.frame.width > tabs.frame.height, tabs.frame.minY > app.frame.midY {
            XCTAssertLessThanOrEqual(readerChange.frame.maxY, choose.frame.minY)
            XCTAssertTrue((0...64).contains(tabs.frame.minY - choose.frame.maxY))
        }
        selectTab("Verify", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["verify.dropZone"].waitForPresence(timeout: 5))
        XCTAssertTrue(app.buttons["verify.pickFiles"].isHittable)
        capture(app, "verify-landscape-drop-target")
        selectTab("Documents", in: app)
        XCTAssertTrue(app.buttons["documents.protectFiles"].isHittable)
        app.buttons["documents.protectFiles"].tapWhenReady()
        XCTAssertTrue(app.buttons["protect.chooseFile"].waitForPresence(timeout: 5))
        capture(app, "documents-direct-protection")
    }

    func testUSBTokensHaveTheirOwnPageWithinCardsAndDevices() {
        let app = launch(tab: "settings", language: "ro")
        XCTAssertTrue(app.buttons["settings.signingMethod"].waitForPresence(timeout: 15))
        let tokens = app.buttons["settings.tokens"]
        reveal(tokens, in: app)
        tokens.tapWhenReady()
        XCTAssertTrue(app.descendants(matching: .any)["settings.tokens.page"].waitForPresence(timeout: 5))
        let native = app.switches["settings.nativeTokens"]
        XCTAssertTrue(native.exists)
        XCTAssertTrue(app.descendants(matching: .any)["settings.tokens.saved.empty"].exists)
        XCTAssertFalse(app.switches["settings.experimentalTokens"].exists)
        XCTAssertFalse(app.switches["settings.diagnosticLog"].exists)
        capture(app, "settings-usb-tokens-ro")
        // The page is pushed like Saved cards, not presented over Settings.
        app.navigationBars.buttons.firstMatch.tapWhenReady()
        XCTAssertTrue(tokens.waitUntilReady())
        let about = app.buttons["settings.about"]
        for _ in 0..<5 where !about.isHittable { app.swipeUp() }
        XCTAssertTrue(about.isHittable)
        let log = app.switches["settings.diagnosticLog"]
        XCTAssertFalse(native.exists)
        XCTAssertTrue(log.exists)
        XCTAssertLessThan(log.frame.midY, about.frame.midY)
        capture(app, "settings-diagnostics-ro")
    }

    func testDefaultCardIsSharedBySavedCardsAndSigning() {
        let app = launch(files: true)
        let picker = app.buttons["signing.nfc.card"]
        XCTAssertTrue(picker.waitForPresence(timeout: 15))
        assertSelection("Popescu Ion", in: picker)
        selectTab("Settings", in: app)
        let saved = app.buttons["card.savedPINs"]
        reveal(saved, in: app)
        saved.tapWhenReady()
        let first = "14" + String(repeating: "0", count: 37) + "1"
        let second = "75" + String(repeating: "0", count: 37) + "2"
        app.buttons["savedCard.identity." + second].tapWhenReady()
        let makeDefault = app.buttons["savedCard.makeDefault." + second]
        makeDefault.tapWhenReady()
        XCTAssertTrue(app.descendants(matching: .any)["savedCard.default." + second].waitForPresence(timeout: 5))
        XCTAssertFalse(makeDefault.exists)
        capture(app, "saved-card-default")
        app.navigationBars.buttons.firstMatch.tapWhenReady()
        app.buttons["savedCard.identity." + first].tapWhenReady()
        XCTAssertTrue(app.buttons["savedCard.makeDefault." + first].waitForPresence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tapWhenReady()
        app.navigationBars.buttons.firstMatch.tapWhenReady()
        selectTab("Sign", in: app)
        assertSelection("Rusu Ana", in: picker)
        XCTAssertFalse(app.scrollViews["home.card.pager"].exists)
        capture(app, "review-saved-card-nfc")
        app.selectSigningMethod("reader")
        assertSelection("Rusu Ana", in: app.buttons["signing.reader.cards"])
        XCTAssertFalse(app.scrollViews["home.card.pager"].exists)
        capture(app, "review-saved-card-reader")
    }

    func testBrowserUsesSettingsMethodAndUpdatesSigning() {
        let app = launch(tab: "settings", scenario: "browser-authentication", language: "ro", files: true)
        XCTAssertTrue(app.buttons["settings.signingMethod"].waitForPresence(timeout: 15))
        app.selectSettingsSigningMethod("reader")
        selectTab("Browser", in: app)
        let authentication = app.buttons["browser.authentication"]
        assertSelection("Cititor de carduri", in: authentication)
        authentication.tapWhenReady()
        app.buttons["NFC"].firstMatch.tapWhenReady()
        let second = "75" + String(repeating: "0", count: 37) + "2"
        app.buttons["browser.nfc.identity." + second].tapWhenReady()
        app.buttons["Gata"].firstMatch.tapWhenReady()
        assertSelection("NFC", in: authentication)
        capture(app, "browser-authentication-selection")
        selectTab("Semnează", in: app)
        assertSelection("NFC", in: app.buttons["signing.method"])
        assertSelection("Rusu Ana", in: app.buttons["signing.nfc.card"])
    }

    func testStampSettingsSurviveRelaunch() {
        let app = launch(tab: "settings")
        var picture: XCUIElement { app.buttons["stamp.picture"] }
        var reason: XCUIElement { app.buttons["reason.kind"] }
        var line: XCUIElement { app.switches["stamp.appLine"] }
        var browser: XCUIElement { app.switches["stamp.browser"] }
        XCTAssertTrue(app.buttons["settings.signingMethod"].waitForPresence(timeout: 15))
        reveal(app.descendants(matching: .any)["stamp.sample"], in: app)
        reveal(picture, in: app)
        assertSelection("Coat of arms of Moldova", in: picture)
        picture.tapWhenReady()
        XCTAssertTrue(app.buttons["stamp.picture.choose"].waitForPresence(timeout: 5))
        XCTAssertTrue(app.buttons["stamp.picture.photo"].exists)
        app.buttons["No picture"].tapWhenReady()
        assertSelection("No picture", in: picture)
        reveal(reason, in: app)
        reason.tapWhenReady()
        app.buttons["Approved"].tapWhenReady()
        assertSelection("Approved", in: reason)
        reveal(line, in: app)
        waitForValue("1", on: line)
        tapSwitch(line)
        waitForValue("0", on: line)
        reveal(browser, in: app)
        waitForValue("0", on: browser)
        tapSwitch(browser)
        waitForValue("1", on: browser)
        capture(app, "settings-stamp-preferences")

        // Reuse the same isolated defaults suite to check the saved choices.
        app.launch()
        XCTAssertTrue(app.buttons["settings.signingMethod"].waitForPresence(timeout: 15))
        reveal(picture, in: app)
        assertSelection("No picture", in: picture)
        reveal(reason, in: app)
        assertSelection("Approved", in: reason)
        reveal(line, in: app)
        waitForValue("0", on: line)
        reveal(browser, in: app)
        waitForValue("1", on: browser)
    }

    private func selectTab(_ title: String, in app: XCUIApplication) {
        app.selectMainTab(title)
    }

    private func openAndCancelPINChange(from button: XCUIElement, returningTo origin: XCUIElement? = nil,
                                        in app: XCUIApplication) {
        button.tapWhenReady()
        let current = app.secureTextFields["pinChange.current"]
        XCTAssertTrue(current.waitForPresence(timeout: 5))
        app.buttons["pinChange.cancel"].tapWhenReady()
        XCTAssertTrue(current.waitForNonExistence(timeout: 5))
        _ = (origin ?? button).waitUntilReady()
    }

    private func assertSelection(_ text: String, in control: XCUIElement) {
        let selected = NSPredicate { _, _ in
            control.exists && (control.label.contains(text) || (control.value as? String)?.contains(text) == true)
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: nil)], timeout: 5),
                       .completed, "Expected \(text) in \(control)")
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 {
            // A SwiftUI row can be hittable while the switch on its right
            // is under the floating tab bar. Expose the entire control.
            if element.isHittable && element.frame.maxY < app.frame.maxY - 100 { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.70))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

    private func closeSheet(_ app: XCUIApplication, returningTo destination: XCUIElement) {
        let done = app.buttons.matching(identifier: "settings.sheet.done").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(done)
        done?.tapWhenReady()
        // Do not start scrolling while the sheet is still leaving the screen.
        let returned = NSPredicate { _, _ in destination.exists && destination.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: returned, object: destination)], timeout: 5),
                       .completed, "The presenting screen must be available after dismissal")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        // The app snapshot can keep portrait bounds after rotating the simulator.
        let image = XCTAttachment(screenshot: app.frame.width > app.frame.height
                                  ? XCUIScreen.main.screenshot() : app.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
        print("MSIGN_UI_CAPTURE " + name)
        Thread.sleep(forTimeInterval: 1)
    }
}
#endif
