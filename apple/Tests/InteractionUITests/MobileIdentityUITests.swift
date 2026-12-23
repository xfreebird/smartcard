#if os(iOS) && targetEnvironment(simulator)
import XCTest

/// The application exposes these fictional records only in an isolated, offline Debug simulator.
@MainActor
final class MobileIdentityUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testManualEntryAndReaderChoiceDoNotStartARead() {
        let app = launch("intro")
        let nfc = app.segmentedControls.buttons["NFC"].firstMatch
        let reader = app.segmentedControls.buttons["Card reader"].firstMatch
        let manual = app.buttons["identity.entry.manual"]
        XCTAssertTrue(manual.waitForPresence(timeout: 10))
        XCTAssertTrue(app.segmentedControls["identity.method"].exists)
        XCTAssertTrue(nfc.isSelected)
        XCTAssertTrue(app.buttons["identity.entry.camera"].exists)
        capture(app, "identity-intro")

        let read = app.buttons["identity.entry.read"]
        fillManualEntry(in: app)
        wait { read.exists && read.isEnabled }
        XCTAssertTrue(read.label.contains("Read via NFC"))
        XCTAssertFalse(result(in: app).exists)
        capture(app, "identity-manual-nfc")

        // Exercise the route change without initiating either transport.
        for _ in 0..<3 where !reader.isHittable { app.scrollViews.firstMatch.swipeDown() }
        reader.tapWhenReady()
        let missing = app.descendants(matching: .any).matching(identifier: "identity.reader.missing").firstMatch
        wait { reader.isSelected && missing.exists && manual.exists && !read.exists }
        capture(app, "identity-reader-disconnected")
        fillManualEntry(in: app)
        XCTAssertTrue(read.label.contains("Read from reader"))
        XCTAssertFalse(read.isEnabled)
        XCTAssertFalse(result(in: app).exists)

        for _ in 0..<3 where !nfc.isHittable { app.scrollViews.firstMatch.swipeDown() }
        nfc.tapWhenReady()
        wait { nfc.isSelected && manual.exists && !missing.exists && !read.exists }
        closeAndReopen(app)
        XCTAssertTrue(manual.waitForPresence(timeout: 5))
        XCTAssertFalse(read.exists)
    }

    func testSavedCardsAreSeparateAndClosingRemovesTheDisplayedResult() {
        let app = launch("saved")
        let first = app.buttons["identity.saved.0"]
        let second = app.buttons["identity.saved.1"]
        let details = result(in: app)
        XCTAssertTrue(first.waitForPresence(timeout: 10))
        XCTAssertTrue(second.waitForPresence(timeout: 5))
        XCTAssertNotEqual(first.label, second.label)
        XCTAssertFalse(details.exists)
        capture(app, "identity-saved-two-cards")

        first.tapWhenReady()
        XCTAssertTrue(details.waitForPresence(timeout: 5))
        capture(app, "identity-saved-details")
        closeAndReopen(app)
        XCTAssertTrue(first.waitForPresence(timeout: 5))
        XCTAssertTrue(second.waitForPresence(timeout: 5))
        XCTAssertFalse(details.exists)
        capture(app, "identity-saved-reopened")
    }

    private func launch(_ sample: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        // MSIGN_DEMO_CARDS would put the app in signing demo mode and hide this Settings row.
        app.launchEnvironment = [
            "MSIGN_QA_NO_HARDWARE": "1",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.identity.\(UUID().uuidString)",
            "MSIGN_DEMO_TAB": "card",
            "MSIGN_QA_IDENTITY": sample
        ]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)",
                               "-appTheme", "light", "-bridgeEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["settings.sheet.done"].waitForPresence(timeout: 20))
        return app
    }

    private func fillManualEntry(in app: XCUIApplication) {
        let manual = app.buttons["identity.entry.manual"]
        for _ in 0..<3 where !manual.isHittable { app.scrollViews.firstMatch.swipeUp() }
        manual.tapWhenReady()
        let read = app.buttons["identity.entry.read"]
        XCTAssertTrue(read.waitForPresence(timeout: 5))
        XCTAssertFalse(read.isEnabled)
        enter("T00000001", in: "identity_number", app: app)
        enter("15031990", in: "identity_birth", app: app)
        XCTAssertFalse(read.isEnabled)
        enter("15032035", in: "identity_expiry", app: app)
        // Dismiss only the keyboard's Done, never the sheet's confirmation action.
        let done = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@",
                                                    "Done", "settings.sheet.done")).firstMatch
        if done.exists, done.isHittable { done.tapWhenReady() }
    }

    private func enter(_ text: String, in key: String, app: XCUIApplication) {
        let input = app.textFields["identity.entry.\(key)"]
        XCTAssertTrue(input.waitForPresence(timeout: 5))
        // Let the form advance its own focus. A full swipe here can send the next
        // field past the top edge when the software keyboard shrinks the viewport.
        if key != "identity_number",
           let next = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                       "identity.entry.next", "Next"))
               .allElementsBoundByIndex.first(where: { $0.isHittable }) {
            next.tapWhenReady()
        } else {
            revealInput(input, in: app)
            input.tapWhenReady()
        }
        input.typeText(text)
    }

    private func revealInput(_ input: XCUIElement, in app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        if !keyboard.exists, input.isHittable { return }
        let form = app.scrollViews.containing(.textField, identifier: input.identifier).firstMatch
        for _ in 0..<4 {
            let bounds = form.frame
            // Leave space for the keyboard accessory bar and the field's half-height.
            let top = bounds.minY + 24
            let bottom = min(bounds.maxY, keyboard.exists ? keyboard.frame.minY - 52 : bounds.maxY) - 24
            let center = input.frame.midY
            if top <= center, center <= bottom, input.isHittable { return }
            guard bottom > top else { break }
            let distance = min(bottom - top, max(48, abs(center - (top + bottom) / 2)))
            let upwards = center > (top + bottom) / 2
            let origin = form.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0))
            let start = origin.withOffset(CGVector(dx: 0, dy: (upwards ? bottom : top) - bounds.minY))
            let end = start.withOffset(CGVector(dx: 0, dy: upwards ? -distance : distance))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
    }

    private func result(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "identity.result").firstMatch
    }

    private func closeAndReopen(_ app: XCUIApplication) {
        let done = app.buttons["settings.sheet.done"]
        let open = app.buttons["settings.identity"]
        done.tapWhenReady()
        wait { !done.exists && open.exists && open.isHittable }
        XCTAssertFalse(result(in: app).exists)
        open.tapWhenReady()
        XCTAssertTrue(done.waitForPresence(timeout: 5))
    }

    private func wait(file: StaticString = #filePath, line: UInt = #line, until condition: @escaping () -> Bool) {
        let predicate = NSPredicate { _, _ in condition() }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, file: file, line: line)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
#endif
