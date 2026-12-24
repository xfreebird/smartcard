#if os(iOS)
import XCTest

@MainActor
final class SharedCardPINUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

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

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.exists)
    }

    private func launch(cards: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = ["MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1",
            "MSIGN_DEMO_CARDS": cards, "MSIGN_DEMO_FILES": "fixture-single", "MSIGN_DEMO_SHARED_PINS": "1",
            "MSIGN_DEMO_SCENARIO": "ready", "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.shared-pins.\(UUID())"]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-bridgeEnabled", "NO", "-mainSection", "sign"]
        app.launch()
        XCTAssertTrue(app.buttons["signing.method"].waitForPresence(timeout: 15))
        return app
    }
}
#endif
