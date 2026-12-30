#if os(iOS)
import XCTest

@MainActor
final class SharedCardPINUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSelectedReaderOffersPINChangeInsideItsOptionsMenu() {
        // The menu belongs to the card on the start screen, before a document is chosen.
        let app = launch(cards: "2", files: false)
        app.selectSigningMethod("reader")
        XCTAssertFalse(app.buttons["reader.changePIN"].exists)
        app.buttons["reader.options"].tapWhenReady()
        XCTAssertTrue(app.buttons["reader.changePIN"].waitForPresence(timeout: 5))
        XCTAssertFalse(app.buttons["pin.newWithPUK.unavailable"].isEnabled)
        app.buttons["reader.changePIN"].tapWhenReady()
        XCTAssertTrue(app.buttons["pinChange.submit"].waitForPresence(timeout: 10))
    }

    func testForgettingCardAlsoRemovesReaderPINAndNFCCardSelection() {
        // The fixture registers two cards. Leave only the first attached so the
        // reader PIN check still targets it after the remaining card becomes default.
        let app = launch(cards: "1")
        app.selectSigningMethod("reader")
        app.selectSigningMethod("nfc")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "signing.nfc.card").firstMatch.label.contains("Popescu Ion"))
        let details = app.buttons["sign.cardDetails"]
        details.tapWhenReady()
        // SwiftUI applies Label's identifier to both the key image and the status text.
        let status = app.staticTexts["card.pin.status"].firstMatch
        reveal(status, in: app)
        XCTAssertTrue(status.label.contains("PIN is saved"))
        app.buttons["card.pin.delete"].tapWhenReady()
        app.alerts.firstMatch.buttons["Forget card"].tapWhenReady()
        let picker = app.buttons["signing.nfc.card"]
        XCTAssertTrue(picker.waitForPresence(timeout: 10))
        XCTAssertTrue(picker.label.contains("Rusu Ana"))
        picker.tapWhenReady()
        let first = "14" + String(repeating: "0", count: 37) + "1"
        let second = "75" + String(repeating: "0", count: 37) + "2"
        XCTAssertFalse(app.buttons["signing.nfc.identity.\(first)"].exists)
        XCTAssertTrue(app.buttons["signing.nfc.identity.\(second)"].exists)
        app.buttons["signing.nfc.anotherCard"].tapWhenReady()
        XCTAssertTrue(picker.label.contains("The card you tap"))

        // The USB card remains physically usable. Explicitly choose it again without saving a PIN.
        app.selectSigningMethod("reader")
        details.tapWhenReady()
        reveal(status, in: app)
        XCTAssertTrue(status.label.contains("PIN is not saved"))
        XCTAssertFalse(app.buttons["card.pin.delete"].exists)
        app.buttons["card.useWithNFC"].tapWhenReady()
        XCTAssertTrue(picker.waitForPresence(timeout: 10))
        XCTAssertTrue(picker.label.contains("Popescu Ion"))
        details.tapWhenReady()
        app.buttons["card.pin.delete"].tapWhenReady()
        app.alerts.firstMatch.buttons["Forget card"].tapWhenReady()
        XCTAssertTrue(picker.waitForPresence(timeout: 10))
        XCTAssertTrue(picker.label.contains("Rusu Ana"))
    }

    func testAnotherNFCCardDoesNotBorrowConnectedCardsPIN() {
        let app = launch(cards: "2")
        let choice = app.buttons["signing.method"]
        XCTAssertTrue(choice.waitForPresence(timeout: 15))
        app.selectSigningMethod("reader")
        app.selectSigningMethod("nfc")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "signing.nfc.card").firstMatch.label.contains("Popescu Ion"))
        app.buttons["signing.nfc.card"].tapWhenReady()
        app.buttons["signing.nfc.anotherCard"].tapWhenReady()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "signing.nfc.card").firstMatch.label.contains("The card you tap"))
        XCTAssertFalse(app.staticTexts["card.pin.status"].exists)
        XCTAssertFalse(app.staticTexts["PIN is saved"].exists)
        app.selectSigningMethod("reader")
        app.selectSigningMethod("nfc")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "signing.nfc.card").firstMatch.label.contains("The card you tap"))
    }

    func testSavedPINsCanBeManagedWithoutReaderAndRemainSeparateForDifferentCards() {
        let app = launch(cards: "none")
        app.selectMainTab("Settings")
        let saved = app.buttons["card.savedPINs"]
        reveal(saved, in: app)
        saved.tapWhenReady()
        let first = "14" + String(repeating: "0", count: 37) + "1"
        let second = "75" + String(repeating: "0", count: 37) + "2"
        let firstCard = app.buttons["savedCard.identity.\(first)"]
        let secondCard = app.buttons["savedCard.identity.\(second)"]
        XCTAssertTrue(firstCard.waitForPresence(timeout: 5))
        XCTAssertTrue(secondCard.exists)
        capture(app, "saved-cards")
        firstCard.tapWhenReady()
        XCTAssertTrue(app.buttons["savedPIN.delete.\(first)"].waitForPresence(timeout: 5))
        capture(app, "saved-card-detail")
        XCTAssertFalse(app.buttons["savedCard.changePIN.\(first)"].exists)
        app.buttons["savedPIN.delete.\(first)"].tapWhenReady()
        app.alerts.firstMatch.buttons["Delete saved PIN"].tapWhenReady()
        XCTAssertTrue(app.buttons["savedPIN.delete.\(first)"].waitForNonExistence(timeout: 5))
        let forget = app.buttons["savedCard.forget.\(first)"]
        XCTAssertTrue(forget.exists, "Deleting just a PIN must keep the registered card.")
        forget.tapWhenReady()
        XCTAssertTrue(app.alerts.firstMatch.waitForPresence(timeout: 5))
        capture(app, "forget-card")
        app.alerts.firstMatch.buttons["Cancel"].tapWhenReady()
        XCTAssertTrue(forget.exists)
        forget.tapWhenReady()
        app.alerts.firstMatch.buttons["Forget card"].tapWhenReady()
        XCTAssertTrue(forget.waitForNonExistence(timeout: 5))
        XCTAssertTrue(secondCard.waitForPresence(timeout: 5))
        XCTAssertFalse(firstCard.exists)
        secondCard.tapWhenReady()
        XCTAssertTrue(app.buttons["savedPIN.delete.\(second)"].waitForPresence(timeout: 5))
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testChangePINIsOfferedOnlyForAReaderCardAndSaysHowItEnded() {
        let app = launch(cards: "2")
        app.selectSigningMethod("reader")
        let details = app.buttons["sign.cardDetails"]
        details.tapWhenReady()
        let change = app.buttons["card.pin.change"]
        reveal(change, in: app)
        change.tapWhenReady()
        let submit = app.buttons["pinChange.submit"]
        XCTAssertTrue(submit.waitForPresence(timeout: 10))
        XCTAssertFalse(submit.isEnabled)
        // Synthetic fixture only; the hardware gate forbids real card access and demo cards send nothing.
        for (field, digits) in [("pinChange.current", "12345678"), ("pinChange.new", "87651234"), ("pinChange.repeat", "87651234")] {
            let input = app.secureTextFields[field]
            XCTAssertTrue(input.waitForPresence(timeout: 5))
            // The first field has the keyboard already; Next leads through the others above the number pad.
            input.typeText(digits)
            app.buttons[field == "pinChange.repeat" ? "pinChange.hideKeyboard" : "pinChange.next"].tapWhenReady()
        }
        XCTAssertTrue(submit.isEnabled)
        submit.tapWhenReady()
        let done = app.descendants(matching: .any).matching(identifier: "pinChange.done").firstMatch
        XCTAssertTrue(done.waitForPresence(timeout: 15))
        XCTAssertTrue(done.label.contains("The PIN was changed"))
        XCTAssertFalse(app.secureTextFields["pinChange.current"].exists, "The fields go away with the PINs")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "pin-change-done"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["pinChange.close"].tapWhenReady()
        XCTAssertTrue(change.waitForPresence(timeout: 5))

        // Over NFC a change could lose the card half-way: the same card's page does not offer it there.
        let useNFC = app.buttons["card.useWithNFC"]
        reveal(useNFC, in: app)
        useNFC.tapWhenReady()
        XCTAssertTrue(app.buttons["signing.nfc.card"].waitForPresence(timeout: 10))
        details.tapWhenReady()
        let status = app.staticTexts["card.pin.status"].firstMatch
        reveal(status, in: app)
        XCTAssertFalse(app.buttons["card.pin.change"].exists)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.exists)
    }

    private func launch(cards: String, files: Bool = true) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1",
            "MSIGN_DEMO_CARDS": cards, "MSIGN_DEMO_FILES": "fixture-single", "MSIGN_DEMO_SHARED_PINS": "1",
            "MSIGN_DEMO_SCENARIO": "ready", "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.shared-pins.\(UUID())"]
        if !files { app.launchEnvironment["MSIGN_DEMO_FILES"] = nil }
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-bridgeEnabled", "NO", "-mainSection", "sign"]
        app.launch()
        XCTAssertTrue(app.buttons["signing.method"].waitForPresence(timeout: 15))
        return app
    }

    // MARK: USB tokens. Demo tokens only: the hardware gate forbids a real reader and nothing is sent.

    func testTokenMenuChangesThePINThenSavesTheNewOneOnlyWhenAsked() {
        // One card, then the ePass2003 (no saved PIN) and the SafeNet token (a saved demo PIN).
        let app = launch(tokenPage: 3)
        app.buttons["reader.options"].tapWhenReady()
        XCTAssertTrue(app.buttons["reader.tokenChangePIN"].waitForPresence(timeout: 5))
        XCTAssertTrue(app.buttons["reader.tokenChangePIN"].isEnabled)
        XCTAssertFalse(app.buttons["pin.newWithPUK.unavailable"].isEnabled)
        XCTAssertTrue(app.buttons["reader.tokenDeletePIN"].exists)
        XCTAssertTrue(app.buttons["reader.tokenPINHelp"].exists)
        shoot("token-menu")
        app.buttons["reader.tokenChangePIN"].tapWhenReady()
        let submit = app.buttons["pinChange.submit"]
        XCTAssertTrue(submit.waitForPresence(timeout: 10))
        XCTAssertFalse(submit.isEnabled)
        let attempts = app.descendants(matching: .any).matching(identifier: "pinChange.attempts").firstMatch
        XCTAssertTrue(attempts.waitForPresence(timeout: 5))
        for (field, digits) in [("pinChange.current", "12345678"), ("pinChange.new", "87651234"), ("pinChange.repeat", "87651234")] {
            let input = app.secureTextFields[field]
            XCTAssertTrue(input.waitForPresence(timeout: 5))
            // The first field has the keyboard already; Next leads through the others above the number pad.
            input.typeText(digits)
            app.buttons[field == "pinChange.repeat" ? "pinChange.hideKeyboard" : "pinChange.next"].tapWhenReady()
        }
        app.buttons["pin.show"].tapWhenReady()
        XCTAssertFalse(app.staticTexts["87651234"].exists, "Shown digits stay out of accessibility")
        XCTAssertFalse((app.secureTextFields["pinChange.new"].value as? String ?? "").contains("87651234"))
        shoot("token-change-shown")
        XCTAssertTrue(submit.isEnabled)
        submit.tapWhenReady()
        let done = app.descendants(matching: .any).matching(identifier: "pinChange.done").firstMatch
        XCTAssertTrue(done.waitForPresence(timeout: 15))
        XCTAssertFalse(app.secureTextFields["pinChange.current"].exists)
        shoot("token-change-done")
        app.buttons["pinChange.saveNew"].tapWhenReady()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "pinChange.newPINSaved").firstMatch.waitForPresence(timeout: 5))
        app.buttons["pinChange.close"].tapWhenReady()
        app.buttons["reader.options"].tapWhenReady()
        XCTAssertTrue(app.buttons["reader.tokenDeletePIN"].waitForPresence(timeout: 5), "The new PIN is saved now")
    }

    func testSwipingBetweenACardAndTokensMovesNothingBelowThem() {
        let app = launch(tokenPage: 1)
        let method = app.buttons["signing.method"], page = app.buttons["home.card.page.1"]
        let methodY = method.frame.minY, pageY = page.frame.minY
        for next in [2, 3, 1] {
            app.buttons["home.card.page.\(next)"].tapWhenReady()
            XCTAssertTrue(app.buttons["reader.options"].waitForPresence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertEqual(method.frame.minY, methodY, accuracy: 1, "page \(next)")
            XCTAssertEqual(page.frame.minY, pageY, accuracy: 1, "page \(next)")
        }
    }

    func testSavedTokenPINIsReplacedFromHomeAndSettings() {
        let app = launch(tokenPage: 3, language: "ro")
        shoot("token-home-ro")
        app.buttons["reader.options"].tapWhenReady()
        let change = app.buttons["reader.tokenChangePIN"], replace = app.buttons["reader.changeSavedPIN"]
        XCTAssertTrue(replace.waitForPresence(timeout: 5))
        XCTAssertTrue(change.label.contains("tokenului USB"), change.label)
        XCTAssertTrue(replace.label.contains("PIN-ul salvat"), replace.label)
        shoot("token-menu-ro")
        replace.tapWhenReady()
        enterSavedPIN(in: app, name: "saved-pin-change-home-ro")
        app.selectMainTab("Setări")
        // Saved cards lists ID cards only, also with a saved token PIN.
        app.buttons["card.savedPINs"].tapWhenReady()
        XCTAssertTrue(app.navigationBars["Carduri salvate"].waitForPresence(timeout: 5))
        let tokenRows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "savedTokenPIN."))
        for _ in 0..<2 { XCTAssertEqual(tokenRows.count, 0); app.swipeUp() }
        app.navigationBars.buttons.firstMatch.tapWhenReady()
        let tokens = app.buttons["settings.tokens"]
        for _ in 0..<4 where !tokens.isHittable { app.swipeUp() }
        shoot("settings-ro")
        tokens.tapWhenReady()
        func row(_ name: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "savedTokenPIN.\(name).")).firstMatch
        }
        let saved = row("replace")
        for _ in 0..<4 where !(saved.exists && saved.isHittable) { app.swipeUp() }
        shoot("saved-tokens-ro")
        XCTAssertTrue(row("change").exists)
        XCTAssertTrue(row("delete").exists)
        saved.tapWhenReady()
        enterSavedPIN(in: app, name: "saved-pin-change-settings-ro")
        let details = row("details")
        app.swipeUp() // Clear of the floating tab bar.
        for _ in 0..<4 where !details.isHittable { app.swipeUp() }
        details.tapWhenReady()
        let fingerprint = row("fingerprint")
        XCTAssertTrue(fingerprint.waitForPresence(timeout: 5))
        XCTAssertEqual(fingerprint.label.filter(\.isHexDigit).count, 64 + "SHA-256".filter(\.isHexDigit).count)
        for _ in 0..<2 { app.swipeUp() }
        shoot("saved-token-fingerprint-ro")
    }

    /// The sheet keeps the PIN in the token as it is and closes after saving.
    private func enterSavedPIN(in app: XCUIApplication, name: String) {
        let submit = app.buttons["card.pin.submit"]
        // The first field has the keyboard; Next leads to the second one, above the number pad.
        let input = app.secureTextFields["card.pin.input"], confirm = app.secureTextFields["card.pin.confirm"]
        XCTAssertTrue(input.waitForPresence(timeout: 5))
        input.typeText("87651234")
        shoot(name)
        XCTAssertFalse(submit.exists, "It would cover the second field")
        app.buttons["Înainte"].tapWhenReady()
        XCTAssertTrue(submit.waitForPresence(timeout: 5))
        XCTAssertFalse(submit.isEnabled)
        confirm.typeText("87651234")
        XCTAssertTrue(submit.isEnabled)
        submit.tapWhenReady()
        XCTAssertTrue(submit.waitForNonExistence(timeout: 10))
    }

    func testTokenMenuOffersToSaveWhenNothingIsSaved() {
        let app = launch(tokenPage: 2, dark: true)
        app.buttons["reader.options"].tapWhenReady()
        XCTAssertTrue(app.buttons["reader.tokenSavePIN"].waitForPresence(timeout: 5))
        XCTAssertFalse(app.buttons["reader.tokenDeletePIN"].exists)
        XCTAssertFalse(app.buttons["pin.newWithPUK.unavailable"].isEnabled)
        shoot("token-menu-epass-dark")
    }

    private func shoot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launch(tokenPage page: Int, dark: Bool = false, language: String = "en") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1", "MSIGN_DEMO_CARDS": "1",
            "MSIGN_DEMO_TOKENS": "1", "MSIGN_CAPTURE_METHOD": "reader",
            "MSIGN_DEMO_SCENARIO": "ready", "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.token-pins.\(UUID())"]
        app.launchArguments = ["-appLanguage", language, "-AppleLanguages", "(\(language))", "-bridgeEnabled", "NO", "-mainSection", "sign",
                               "-appTheme", dark ? "dark" : "light"]
        app.launch()
        XCTAssertTrue(app.buttons["signing.method"].waitForPresence(timeout: 15))
        app.buttons["home.card.page.\(page)"].tapWhenReady()
        return app
    }
}
#endif
