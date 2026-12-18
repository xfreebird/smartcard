#if os(iOS)
import XCTest

@MainActor
final class SharedCardPINUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testDeletingReaderPINAlsoUpdatesSameNFCCard() {
        let app = launch(cards: "2")
        app.selectMainTab("Settings")
        app.buttons["settings.card"].tapWhenReady()
        let choice = app.buttons["signing.method"]
        XCTAssertTrue(choice.waitForPresence(timeout: 10))
        app.selectSigningMethod("reader")
        app.selectSigningMethod("nfc")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "signing.nfc.card").firstMatch.label.contains("Popescu Ion"))
        app.buttons["card.details"].tapWhenReady()
        let status = app.descendants(matching: .any).matching(identifier: "card.pin.status").firstMatch
        reveal(status, in: app)
        XCTAssertTrue(status.label.contains("PIN is saved"))
        app.buttons["card.pin.delete"].tapWhenReady()
        let picker = app.buttons["signing.nfc.card"]
        XCTAssertTrue(picker.waitForPresence(timeout: 10))
        XCTAssertTrue(picker.label.contains("The card you tap"))
        picker.tapWhenReady()
        let first = "14" + String(repeating: "0", count: 38)
        let second = "75" + String(repeating: "0", count: 38)
        XCTAssertFalse(app.buttons["signing.nfc.identity.\(first)"].exists)
        XCTAssertTrue(app.buttons["signing.nfc.identity.\(second)"].exists)
        app.buttons["signing.nfc.anotherCard"].tapWhenReady()

        // The USB card remains physically usable. Explicitly choose it again without saving a PIN.
        app.selectSigningMethod("reader")
        app.buttons["card.details"].tapWhenReady()
        reveal(status, in: app)
        XCTAssertTrue(status.label.contains("PIN is not saved"))
        XCTAssertFalse(app.buttons["card.pin.delete"].exists)
        app.buttons["card.useWithNFC"].tapWhenReady()
        XCTAssertTrue(picker.waitForPresence(timeout: 10))
        XCTAssertTrue(picker.label.contains("Popescu Ion"))
        app.buttons["card.details"].tapWhenReady()
        app.buttons["card.pin.delete"].tapWhenReady()
        XCTAssertTrue(picker.waitForPresence(timeout: 10))
        XCTAssertTrue(picker.label.contains("The card you tap"))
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
        XCTAssertFalse(app.descendants(matching: .any)["signing.nfc.pinStatus"].exists)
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
        let first = "14" + String(repeating: "0", count: 38)
        let second = "75" + String(repeating: "0", count: 38)
        XCTAssertTrue(app.buttons["savedPIN.delete.\(first)"].waitForPresence(timeout: 5))
        XCTAssertTrue(app.buttons["savedPIN.delete.\(second)"].exists)
        app.buttons["savedPIN.delete.\(first)"].tapWhenReady()
        XCTAssertFalse(app.buttons["savedPIN.delete.\(first)"].exists)
        XCTAssertTrue(app.buttons["savedPIN.delete.\(second)"].exists)
    }

    func testChangePINIsOfferedOnlyForAReaderCardAndSaysHowItEnded() {
        let app = launch(cards: "2")
        app.selectMainTab("Settings")
        app.buttons["settings.card"].tapWhenReady()
        XCTAssertTrue(app.buttons["signing.method"].waitForPresence(timeout: 10))
        app.selectSigningMethod("reader")
        app.buttons["card.details"].tapWhenReady()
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
            input.tap()
            input.typeText(digits)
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
        app.buttons["card.details"].tapWhenReady()
        let status = app.descendants(matching: .any).matching(identifier: "card.pin.status").firstMatch
        reveal(status, in: app)
        XCTAssertFalse(app.buttons["card.pin.change"].exists)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.exists)
    }

    private func launch(cards: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1",
            "MSIGN_DEMO_CARDS": cards, "MSIGN_DEMO_FILES": "fixture", "MSIGN_DEMO_SHARED_PINS": "1",
            "MSIGN_DEMO_SCENARIO": "ready", "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.shared-pins.\(UUID())"]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-bridgeEnabled", "NO", "-mainSection", "sign"]
        app.launch()
        XCTAssertTrue(app.buttons["signing.method"].waitForPresence(timeout: 15))
        return app
    }
}
#endif
