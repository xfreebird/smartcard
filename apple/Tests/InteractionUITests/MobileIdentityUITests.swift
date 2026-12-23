#if os(iOS) && targetEnvironment(simulator)
import XCTest

/// The application exposes these fictional records only in an isolated, offline Debug simulator.
@MainActor
final class MobileIdentityUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testCertificateValuesHaveIndependentCopyButtons() {
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment = [
            "MSIGN_QA_NO_HARDWARE": "1", "MSIGN_SCREENSHOT_CAPTURE": "1",
            "MSIGN_DEMO_CARDS": "2", "MSIGN_DEMO_TAB": "sign", "MSIGN_DEMO_SCENARIO": "ready",
            "MSIGN_DEMO_SHARED_PINS": "1", "MSIGN_UI_TEST_SCENARIO": "sign-success",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.certificate.\(UUID())"
        ]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)", "-appTheme", "light", "-bridgeEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["signing.method"].waitForPresence(timeout: 20))
        app.selectSigningMethod("reader")
        app.buttons["sign.cardDetails"].tapWhenReady()
        let holder = app.buttons["certificate.copy.ui_holder"]
        XCTAssertTrue(holder.waitForPresence(timeout: 10))
        for field in ["ui_issuer", "ui_valid_until", "ui_serial_number", "ui_sha_1", "ui_reader"] {
            let button = app.buttons["certificate.copy.\(field)"]
            for _ in 0..<3 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.exists)
        }
        capture(app, "identity-certificate")
        let fingerprint = app.buttons["certificate.copy.ui_sha_1"]
        fingerprint.tapWhenReady()
        let copied = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@",
                                                     "certificate.copy.ui_sha_1", "Copied ")).firstMatch
        XCTAssertTrue(copied.waitForPresence(timeout: 3))
        capture(app, "identity-certificate-copied")
    }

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

    func testSignOpensIdentityEntryFromEmptyNFCCard() {
        checkAddPhoto(sample: "home-empty", method: "NFC")
    }

    func testSignOpensIdentityEntryFromReaderCardWithoutPhoto() {
        checkAddPhoto(sample: "home-reader", method: "reader")
    }

    func testCancelledUnlockLeavesAnActionOnTheCard() {
        let app = launch("home-locked")
        let open = app.buttons["identity.home.open"]
        wait { open.exists && open.isEnabled && open.label == "Unlock details" }
        XCTAssertFalse(result(in: app).exists)
        capture(app, "identity-home-locked")
        open.tapWhenReady()
        XCTAssertTrue(result(in: app).waitForPresence(timeout: 10))
        XCTAssertFalse(app.buttons["identity.entry.manual"].exists)
    }

    func testHomeWithTwoSavedCopiesOffersAChoiceBeforeUnlock() {
        let app = launch("home-multiple")
        let open = app.buttons["identity.home.open"]
        wait { open.exists && open.label == "Choose a card" }
        capture(app, "identity-home-choose")
        open.tapWhenReady()
        XCTAssertTrue(app.buttons["identity.saved.0"].waitForPresence(timeout: 10))
        XCTAssertTrue(app.buttons["identity.saved.1"].exists)
        XCTAssertFalse(result(in: app).exists)
    }

    func testSignOpensSavedIdentityAndCopiesFields() {
        let app = launch("home")
        let view = app.buttons["identity.home.view"]
        XCTAssertTrue(app.buttons["sign.pickFiles"].isHittable)
        XCTAssertFalse(result(in: app).exists)
        capture(app, "identity-sign-home")
        openSavedIdentity(in: app)

        checkCopy("identity_name", title: "Full name", in: app)
        checkCopy("identity_address", title: "Address", in: app)

        app.buttons["settings.sheet.done"].tapWhenReady()
        wait { view.exists && view.isHittable && !self.result(in: app).exists }
        XCTAssertTrue(app.buttons["sign.pickFiles"].isHittable)
    }

    func testIdentityPhotoExportCanBeCancelled() throws {
        let app = launch("home")
        openSavedIdentity(in: app)
        let export = app.buttons["identity.export"]
        XCTAssertTrue(export.waitForPresence(timeout: 5))
        XCTAssertEqual(export.label, "Export photo…")
        export.tapWhenReady()
        try cancelPhotoExport(in: app)

        wait { export.exists && export.isEnabled && export.isHittable }
        XCTAssertEqual(export.label, "Export photo…")
        XCTAssertTrue(result(in: app).exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture(app, "identity-export-cancelled")
    }

    private func launch(_ sample: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        let homeButton: String?
        switch sample {
        case "home": homeButton = "identity.home.view"
        case "home-empty", "home-reader", "home-locked", "home-multiple": homeButton = "identity.home.open"
        default: homeButton = nil
        }
        // MSIGN_DEMO_CARDS would put the app in signing demo mode and hide this Settings row.
        app.launchEnvironment = [
            "MSIGN_QA_NO_HARDWARE": "1",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.identity.\(UUID().uuidString)",
            "MSIGN_DEMO_TAB": homeButton == nil ? "card" : "sign",
            "MSIGN_QA_IDENTITY": sample
        ]
        app.launchArguments = ["-appLanguage", "en", "-AppleLanguages", "(en)",
                               "-appTheme", "light", "-bridgeEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons[homeButton ?? "settings.sheet.done"].waitForPresence(timeout: 20))
        return app
    }

    private func checkAddPhoto(sample: String, method: String) {
        let app = launch(sample)
        let addPhoto = app.buttons["identity.home.open"]
        guard addPhoto.waitUntilReady() else { return }
        XCTAssertEqual(addPhoto.label, "Add photo and details")
        XCTAssertGreaterThanOrEqual(addPhoto.frame.height, 44)
        XCTAssertGreaterThanOrEqual(addPhoto.frame.width, 44)
        XCTAssertTrue(app.buttons["signing.method"].label.contains(method))
        XCTAssertTrue(app.buttons["sign.pickFiles"].isHittable)
        XCTAssertFalse(app.buttons["identity.home.view"].exists)
        capture(app, "identity-\(sample)-before-add")

        addPhoto.tap()
        XCTAssertTrue(app.buttons["identity.entry.manual"].waitForPresence(timeout: 10))
        XCTAssertTrue(app.buttons["settings.sheet.done"].exists)
        XCTAssertTrue(app.segmentedControls.buttons[method == "NFC" ? "NFC" : "Card reader"].firstMatch.isSelected)
        XCTAssertFalse(result(in: app).exists)
    }

    private func openSavedIdentity(in app: XCUIApplication) {
        app.buttons["identity.home.view"].tapWhenReady()
        XCTAssertTrue(result(in: app).waitForPresence(timeout: 10))
        XCTAssertFalse(app.buttons["identity.saved.0"].exists)
        XCTAssertFalse(app.buttons["identity.entry.manual"].exists)
    }

    private func checkCopy(_ field: String, title: String, in app: XCUIApplication) {
        let id = "identity.copy.\(field)"
        let button = app.buttons[id]
        let details = app.scrollViews.containing(.button, identifier: id).firstMatch
        for _ in 0..<3 where !button.isHittable { details.swipeUp() }
        guard button.waitUntilReady() else { return }
        XCTAssertEqual(button.label, "Copy \(title)")
        capture(app, "\(id)-before")
        button.tap()
        // Look immediately, before XCTest's first polling delay consumes the short checkmark.
        let copied = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                      id, "Copied \(title)")).firstMatch
        XCTAssertTrue(copied.waitForPresence(timeout: 3))
        capture(app, "\(id)-copied")
        wait { button.label == "Copy \(title)" }
    }

    private func cancelPhotoExport(in app: XCUIApplication) throws {
        // On some iOS versions the export toolbar sits outside the remote Browse subtree.
        let save = app.buttons["Save"].firstMatch
        let presented = NSPredicate { _, _ in app.filePicker.exists || save.exists }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: presented, object: nil)],
                                      timeout: 30), .completed, "Files must present the photo export panel")
        capture(app, "identity-export-panel")
        if app.filePicker.exists {
            try app.cancelFilePicker()
        } else {
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Close"])).firstMatch
            cancel.tapWhenReady()
            wait { !save.exists }
        }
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
