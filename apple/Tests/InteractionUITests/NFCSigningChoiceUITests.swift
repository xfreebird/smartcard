#if os(iOS)
import XCTest

@MainActor
final class NFCSigningChoiceUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testNFCRemainsSelectableWithConnectedReaderCards() {
        let app = launch(cards: "2")
        let choice = app.buttons["signing.method"]
        XCTAssertTrue(choice.waitForPresence(timeout: 15))
        let reader = choice
        XCTAssertTrue(choice.label.contains("NFC"))
        XCTAssertFalse(app.descendants(matching: .any)["signing.steps"].exists)
        app.selectSigningMethod("nfc")
        XCTAssertTrue(choice.label.contains("NFC"))
        XCTAssertTrue(app.buttons["signing.nfc.help"].exists)
        XCTAssertTrue(app.buttons["sign.submit"].isEnabled)
        app.selectSigningMethod("reader")
        XCTAssertTrue(reader.label.contains("reader"))
        XCTAssertTrue(app.descendants(matching: .any)["signing.reader.cards"].exists)
        app.buttons["signing.reader.cards"].tapWhenReady()
        XCTAssertTrue(app.staticTexts["Swipe to choose the card you want to use."].exists)
        app.buttons["Done"].tapWhenReady()
        XCTAssertTrue(app.buttons["sign.submit"].isEnabled)
        app.selectSigningMethod("nfc")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "nfc-choice-with-two-synthetic-reader-cards"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNFCChoiceDoesNotRequireReaderAndDemoNeverAsksForRealPIN() {
        let app = launch(cards: "none")
        let choice = app.buttons["signing.method"]
        XCTAssertTrue(choice.waitForPresence(timeout: 15))
        let sign = app.buttons["sign.submit"]
        XCTAssertTrue(choice.label.contains("NFC"))
        XCTAssertTrue(sign.isEnabled)
        app.selectSigningMethod("reader")
        XCTAssertTrue(app.staticTexts["Connect the reader"].firstMatch.exists)
        XCTAssertFalse(sign.isEnabled)
        app.selectSigningMethod("nfc")
        XCTAssertTrue(sign.isEnabled)
        sign.tap()
        let result = app.descendants(matching: .any).matching(identifier: "sign.result").firstMatch
        XCTAssertTrue(result.waitForPresence(timeout: 15))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
    }

    func testGuideReturnsToSigningAndRemainsAvailableInSettings() {
        let app = launch(cards: "none", files: false, savedCards: false)
        XCTAssertTrue(app.buttons["sign.pickFiles"].waitForPresence(timeout: 15))
        XCTAssertFalse(app.buttons["sign.cardDetails"].exists)
        app.buttons["signing.nfc.help"].tapWhenReady()
        XCTAssertTrue(app.staticTexts["Choose your document"].waitForPresence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Confirm your PIN"].exists)
        let tap = app.staticTexts["Tap and hold your card"]
        for _ in 0..<3 where !tap.isHittable { app.swipeUp() }
        XCTAssertTrue(tap.isHittable)
        let tips = app.staticTexts["signing.help.cardProblems"]
        for _ in 0..<3 where !tips.isHittable { app.swipeUp() }
        XCTAssertTrue(tips.isHittable)
        XCTAssertFalse(app.buttons["help.cardDetails"].exists)
        app.buttons["nfc.help.close"].tapWhenReady()
        XCTAssertTrue(app.buttons["signing.nfc.help"].waitForPresence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["signing.steps"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["card.pin.status"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "nfc-return-to-signing"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.selectMainTab("Settings")
        let help = app.buttons["settings.help"]
        for _ in 0..<3 where !help.isHittable { app.swipeUp() }
        help.tapWhenReady()
        XCTAssertTrue(app.descendants(matching: .any)["settings.help.page"].waitForPresence(timeout: 5))
        app.buttons["settings.sheet.done"].tapWhenReady()
        app.selectMainTab("Sign")
        XCTAssertTrue(app.buttons["signing.method"].label.contains("NFC"))
    }

    func testFirstScreenHasOneClearNextAction() throws {
        let app = launch(cards: "none", files: false)
        let choose = app.buttons["sign.pickFiles"]
        XCTAssertTrue(choose.waitForPresence(timeout: 15))
        XCTAssertTrue(choose.isHittable)
        XCTAssertFalse(app.buttons["sign.submit"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["signing.steps"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "guided-start-one-action"; attachment.lifetime = .keepAlways; add(attachment)
        choose.tapWhenReady()
        try app.cancelFilePicker()
        XCTAssertTrue(choose.waitForPresence(timeout: 10))
    }

    func testReaderSetupRemainsVisibleAfterChoosingReaderInSettings() {
        for (scenario, instruction) in [("no-reader", "Connect the reader"), ("empty-reader", "Insert the card")] {
            let app = launch(cards: "none", files: false, scenario: scenario)
            app.selectSigningMethod("reader")
            XCTAssertTrue(app.staticTexts[instruction].firstMatch.waitForPresence(timeout: 5))
            XCTAssertTrue(app.staticTexts[instruction].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["sign.pickFiles"].isHittable)
            XCTAssertFalse(app.buttons["sign.cardDetails"].exists)
            app.selectSigningMethod("nfc")
            app.selectMainTab("Settings")
            app.selectSettingsSigningMethod("reader")
            app.selectMainTab("Sign")
            XCTAssertTrue(app.buttons["signing.method"].label.contains("reader"))
            XCTAssertTrue(app.staticTexts[instruction].firstMatch.waitForPresence(timeout: 5))
            XCTAssertTrue(app.staticTexts[instruction].firstMatch.isHittable)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "inline-reader-\(scenario)"; attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testPhoneReaderHeroOpensCardDetails() {
        let app = launch(cards: "2", files: false)
        let choiceY = app.buttons["signing.method"].frame.minY
        let chooseY = app.buttons["sign.pickFiles"].frame.minY
        app.selectSigningMethod("reader")
        XCTAssertEqual(app.buttons["signing.method"].frame.minY, choiceY, accuracy: 1)
        XCTAssertEqual(app.buttons["sign.pickFiles"].frame.minY, chooseY, accuracy: 1)
        XCTAssertFalse(app.buttons["sign.cardDetails"].exists)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "phone-reader-card-with-details"; image.lifetime = .keepAlways; add(image)
        app.openCardDetailsFromGuide()
        XCTAssertTrue(app.navigationBars["Card details"].waitForPresence(timeout: 5))
        let detailImage = XCTAttachment(screenshot: app.screenshot())
        detailImage.name = "phone-card-details"; detailImage.lifetime = .keepAlways; add(detailImage)
    }

    func testDemoReaderDetailsFromSignAndSavedCards() {
        let app = launch(cards: "2", files: false)
        app.selectSigningMethod("reader")
        XCTAssertFalse(app.buttons["sign.cardDetails"].exists)
        app.buttons["identity.home.view"].tapWhenReady()
        let done = app.buttons["demo.identity.done"]
        XCTAssertTrue(done.waitForPresence(timeout: 8))
        let details = XCTAttachment(screenshot: app.screenshot())
        details.name = "demo-details"
        details.lifetime = .keepAlways
        add(details)
        done.tapWhenReady()
        app.selectMainTab("Settings")
        app.buttons["card.savedPINs"].tapWhenReady()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "savedCard.identity."))
        XCTAssertTrue(cards.firstMatch.waitForPresence(timeout: 8))
        XCTAssertEqual(cards.count, 2)
        let saved = XCTAttachment(screenshot: app.screenshot())
        saved.name = "demo-saved"
        saved.lifetime = .keepAlways
        add(saved)
        cards.firstMatch.tapWhenReady()
        app.buttons["demo.identity.view"].tapWhenReady()
        XCTAssertTrue(done.waitForPresence(timeout: 8))
    }

    func testAddAnotherDocumentIsInOptionsMenu() throws {
        for fixture in ["fixture-single", "fixture"] {
            try checkAddDocumentMenu(fixture: fixture)
        }
    }

    private func checkAddDocumentMenu(fixture: String) throws {
        let app = launch(cards: "2", fileFixture: fixture)
        XCTAssertTrue(app.buttons["sign.submit"].waitForPresence(timeout: 15))
        XCTAssertFalse(app.buttons["sign.addFiles"].exists)
        let review = XCTAttachment(screenshot: app.screenshot())
        review.name = "document-review-add-in-menu-\(fixture)"; review.lifetime = .keepAlways; add(review)
        let batch = app.buttons["sign.batchOptions"]
        if fixture == "fixture-single" {
            XCTAssertFalse(batch.exists)
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sign.options.")).firstMatch.tap()
        } else {
            // Batch actions must remain available in regular-width iPad and unfolded windows.
            XCTAssertTrue(batch.waitForPresence(timeout: 5))
            batch.tapWhenReady()
        }
        XCTAssertTrue(app.buttons["sign.addFiles"].waitForPresence(timeout: 5))
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "add-document-options-\(fixture)"; menu.lifetime = .keepAlways; add(menu)
        app.buttons["sign.addFiles"].tapWhenReady()
        try app.cancelFilePicker()
        XCTAssertTrue(app.buttons["sign.submit"].waitForPresence(timeout: 5))
        XCTAssertFalse(app.buttons["sign.addFiles"].exists)
    }

    private func launch(cards: String, files: Bool = true, scenario: String = "ready", fileFixture: String = "fixture",
                        savedCards: Bool = true) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1", "MSIGN_DEMO_CARDS": cards,
            "MSIGN_DEMO_FILES": fileFixture, "MSIGN_DEMO_SHARED_PINS": savedCards ? "1" : "0",
            "MSIGN_DEMO_TAB": "sign", "MSIGN_DEMO_SCENARIO": scenario,
            "MSIGN_UI_TEST_SCENARIO": "sign-success",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.nfc.\(UUID())"]
        if !files { app.launchEnvironment.removeValue(forKey: "MSIGN_DEMO_FILES") }
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-bridgeEnabled", "NO", "-mainSection", "sign"]
        app.launch()
        return app
    }
}
#endif
