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
        app.openCardDetailsFromGuide()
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

    func testComputerSigningOpensAddCardBeforePairing() {
        let app = launch("intro")
        let done = app.buttons["settings.sheet.done"]
        done.tapWhenReady()
        let computer = app.buttons["settings.computer"]
        wait { !done.exists && computer.exists }
        for _ in 0..<3 where !computer.isHittable { app.swipeUp() }
        computer.tapWhenReady()
        let add = app.buttons["computer.readCard"]
        XCTAssertTrue(add.waitForPresence(timeout: 8))
        add.tapWhenReady()
        let manual = app.buttons["identity.entry.manual"]
        XCTAssertTrue(manual.waitForPresence(timeout: 8))
        XCTAssertTrue(app.buttons["identity.entry.camera"].exists)
        XCTAssertTrue(app.buttons["identity.entry.photo"].exists)
        XCTAssertFalse(app.buttons["identity.save"].exists)
        let nfc = app.segmentedControls.buttons["NFC"].firstMatch
        if !nfc.isSelected { nfc.tapWhenReady() }
        fillManualEntry(in: app)
        let read = app.buttons["identity.entry.read"]
        for _ in 0..<3 where !read.isHittable { app.scrollViews.firstMatch.swipeUp() }
        read.tapWhenReady()
        XCTAssertTrue(app.buttons["identity.save"].waitForPresence(timeout: 8))
        XCTAssertFalse(app.buttons["identity.savePIN"].exists)
        // The computer sheet's Done button remains in the accessibility hierarchy.
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                         "settings.sheet.done", "Close")).firstMatch.tapWhenReady()
        wait { add.isHittable && !manual.exists }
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
        let pickerTop = app.segmentedControls["identity.method"].frame.minY
        fillManualEntry(in: app)
        wait { read.exists && read.isEnabled }
        XCTAssertTrue(read.label.contains("Read via NFC"))
        XCTAssertFalse(result(in: app).exists)
        // Exercise the route change without initiating either transport.
        switchMethod(to: reader, restingTop: pickerTop, in: app)
        let missing = app.descendants(matching: .any).matching(identifier: "identity.reader.missing").firstMatch
        wait { reader.isSelected && missing.exists && manual.exists && !read.exists }
        capture(app, "identity-reader-disconnected")
        fillManualEntry(in: app)
        XCTAssertTrue(read.label.contains("Read from reader"))
        XCTAssertFalse(read.isEnabled)
        XCTAssertFalse(result(in: app).exists)

        switchMethod(to: nfc, restingTop: pickerTop, in: app)
        wait { nfc.isSelected && manual.exists && !missing.exists && !read.exists }
        closeAndReopen(app)
        XCTAssertTrue(manual.waitForPresence(timeout: 5))
        XCTAssertFalse(read.exists)
    }

    func testDraftAndStickySaveSurviveSwitchingApps() {
        let app = launch("intro", language: "ro")
        fillManualEntry(in: app)
        let read = app.buttons["identity.entry.read"]
        wait { read.exists && read.isEnabled }
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(read.waitForPresence(timeout: 8))
        XCTAssertTrue(read.isEnabled)
        XCTAssertEqual(app.textFields["identity.entry.identity_number"].value as? String, "T00000001")
        XCTAssertFalse(result(in: app).exists)
        for _ in 0..<3 where !read.isHittable { app.scrollViews.firstMatch.swipeUp() }
        read.tapWhenReady()
        let save = app.buttons["identity.save"]
        let close = app.buttons["settings.sheet.done"]
        let export = app.buttons["identity.export"]
        let pin = app.buttons["identity.savePIN"]
        let copyButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "identity.copy."))
        XCTAssertTrue(save.waitForPresence(timeout: 8))
        XCTAssertFalse(export.exists)
        XCTAssertFalse(pin.exists)
        XCTAssertEqual(copyButtons.count, 0)
        XCTAssertEqual(save.label, "Salvează cardul")
        XCTAssertEqual(close.label, "Închide")
        XCTAssertFalse(app.navigationBars.buttons["Gata"].exists)
        XCTAssertTrue(close.isHittable && save.isHittable)
        let saveFrame = save.frame
        let closeFrame = close.frame
        XCTAssertLessThan(saveFrame.maxY, closeFrame.minY)
        XCTAssertEqual(saveFrame.minX, closeFrame.minX, accuracy: 2)
        XCTAssertEqual(saveFrame.maxX, closeFrame.maxX, accuracy: 2)
        XCTAssertGreaterThan(closeFrame.midY, app.frame.height * 0.7)
        capture(app, "identity-save-ro")
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertEqual(copyButtons.count, 0)
        XCTAssertEqual(save.frame.midY, saveFrame.midY, accuracy: 2)
        XCTAssertEqual(close.frame.midY, closeFrame.midY, accuracy: 2)
        XCTAssertTrue(close.isHittable && save.isHittable)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(save.waitForPresence(timeout: 8))
        XCTAssertFalse(read.exists)
        XCTAssertFalse(export.exists)
        XCTAssertFalse(pin.exists)
        XCTAssertEqual(copyButtons.count, 0)
        save.tapWhenReady()
        let status = app.descendants(matching: .any).matching(identifier: "identity.savedStatus").firstMatch
        wait { !save.exists && status.exists && export.isHittable && close.isHittable }
        XCTAssertTrue(app.buttons["identity.copy.identity_name"].waitForPresence(timeout: 5))
        XCTAssertTrue(app.buttons["identity.copy.identity_number"].exists)
        XCTAssertFalse(pin.exists, "The fictional photo has no registered signing certificate.")
        capture(app, "identity-saved-ro")
        close.tapWhenReady()
        wait { !close.exists && !status.exists }
    }

    func testChipReadShowsOnlyOneProgressIndicator() {
        let app = launch("reader-recheck", language: "ro")
        XCTAssertTrue(app.buttons["identity.entry.manual"].waitForPresence(timeout: 10))
        fillManualEntry(in: app)
        let read = app.buttons["identity.entry.read"]
        for _ in 0..<3 where !read.isHittable { app.scrollViews.firstMatch.swipeUp() }
        read.tapWhenReady()
        let progress = app.descendants(matching: .any).matching(identifier: "identity.progress").firstMatch
        XCTAssertTrue(progress.waitForPresence(timeout: 5))
        capture(app, "identity-reader-progress-ro")
        // On iOS a SwiftUI ProgressView can expose its own activity indicator
        // and one nested UIKit spinner. Reject any indicator outside that view.
        let nested = progress.descendants(matching: .activityIndicator).count
        XCTAssertLessThanOrEqual(nested, 1)
        XCTAssertEqual(app.activityIndicators.count + app.progressIndicators.count, 1 + nested)
        XCTAssertFalse(app.staticTexts["identity.reader.checking"].exists)
        XCTAssertFalse(app.staticTexts["Se verifică documentul din cititor…"].exists)
        let instruction = "Se citește cipul. Lasă cardul în cititor."
        XCTAssertTrue(progress.label == instruction || app.staticTexts[instruction].exists)
    }

    func testCameraReviewKeepsCheckedFieldsWhileSwitchingReaders() {
        let app = launch("camera")
        let camera = app.buttons["identity.entry.camera"]
        let manual = app.buttons["identity.entry.manual"]
        let photo = app.buttons["identity.entry.photo"]
        XCTAssertTrue(camera.waitForPresence(timeout: 10))
        XCTAssertTrue(manual.isHittable && photo.isHittable)
        XCTAssertEqual(photo.frame.width, manual.frame.width, accuracy: 1)
        XCTAssertEqual(photo.frame.height, manual.frame.height, accuracy: 1)
        XCTAssertGreaterThanOrEqual(manual.frame.height, 44)
        capture(app, "identity-read-options")
        camera.tapWhenReady()
        let read = app.buttons["identity.entry.read"]
        func checkFields() {
            for (key, value) in [("identity_number", "T00000000"), ("identity_birth", "31.12.1999"),
                                 ("identity_expiry", "01.01.2035")] {
                XCTAssertEqual(app.textFields["identity.entry.\(key)"].value as? String, value)
            }
            XCTAssertFalse(result(in: app).exists)
        }
        wait { read.exists && read.isEnabled && read.isHittable }
        checkFields()
        capture(app, "identity-read-nfc")
        let reader = app.segmentedControls.buttons["Card reader"].firstMatch
        reader.tapWhenReady()
        wait { reader.isSelected && read.exists && !read.isEnabled }
        checkFields()
        capture(app, "identity-read-usb")
        let nfc = app.segmentedControls.buttons["NFC"].firstMatch
        nfc.tapWhenReady()
        wait { nfc.isSelected && read.isEnabled }
        checkFields()
        capture(app, "identity-read-return")
        closeAndReopen(app)
        XCTAssertTrue(camera.waitForPresence(timeout: 5))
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
        checkScan(sample: "home-empty", method: "NFC")
    }

    func testSignOpensIdentityEntryFromReaderCardWithoutPhoto() {
        checkScan(sample: "home-reader", method: "reader")
    }

    func testReaderInsertionKeepsHomeLayoutWithoutASavedDocument() {
        var original: [String: CGFloat] = [:]
        for sample in ["home-offline", "home-empty-slot", "home-reader"] {
            let app = launch(sample)
            let inserted = sample == "home-reader"
            if !inserted {
                let guide = sample == "home-offline" ? "Connect the reader" : "Insert the card"
                XCTAssertTrue(app.staticTexts[guide].waitForPresence(timeout: 10))
            }
            guard app.buttons["signing.method"].waitUntilReady() else { return }
            XCTAssertFalse(app.buttons["sign.cardDetails"].exists)
            XCTAssertEqual(app.buttons["identity.home.open"].exists, inserted)
            XCTAssertFalse(app.buttons["identity.home.view"].exists)
            capture(app, "identity-layout-\(sample)")
            for id in ["signing.method", "signing.nfc.help", "sign.pickFiles"] {
                let top = app.buttons[id].frame.minY
                if let expected = original[id] {
                    XCTAssertEqual(top, expected, accuracy: 1, "\(id) moved in \(sample)")
                } else {
                    original[id] = top
                }
            }
        }
    }

    func testUnlockingASavedCardShowsItsDetailsOnTheCardInReaderMode() {
        let app = launch("home-saved-card")
        let open = app.buttons["identity.home.open"], view = app.buttons["identity.home.view"]
        XCTAssertEqual(open.label, "Unlock details")
        XCTAssertTrue(app.staticTexts["home.card.insert"].exists)
        let methodY = app.buttons["signing.method"].frame.minY
        capture(app, "identity-saved-card-locked")
        open.tapWhenReady()
        XCTAssertTrue(result(in: app).waitForPresence(timeout: 10))
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["settings.sheet.done", "identity.done"])).firstMatch.tapWhenReady()
        XCTAssertTrue(view.waitForPresence(timeout: 10), "The card itself must show what was unlocked")
        XCTAssertFalse(open.exists)
        XCTAssertEqual(app.buttons["signing.method"].frame.minY, methodY, accuracy: 1)
        capture(app, "identity-saved-card-unlocked")
        // The unlocked copy never outlives the foreground.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(open.waitForPresence(timeout: 10))
        XCTAssertFalse(view.exists)
    }

    func testSwitchFromSavedNFCToDisconnectedReaderHidesDetails() {
        checkReaderWithoutCard(sample: "home-no-reader", title: "Connect the reader")
    }

    func testSwitchFromSavedNFCToEmptyReaderHidesDetails() {
        checkReaderWithoutCard(sample: "home-empty-reader", title: "Insert the card")
    }

    private func checkReaderWithoutCard(sample: String, title: String) {
        let app = launch(sample)
        let view = app.buttons["identity.home.view"]
        XCTAssertTrue(view.isHittable)
        app.selectSigningMethod("reader")
        XCTAssertTrue(app.staticTexts[title].waitForPresence(timeout: 10))
        XCTAssertFalse(view.exists)
        XCTAssertFalse(app.buttons["identity.home.open"].exists)
        XCTAssertFalse(app.buttons["sign.cardDetails"].exists)
        XCTAssertFalse(app.buttons["Choose a card"].exists)
        XCTAssertTrue(app.buttons["sign.pickFiles"].isHittable)
        capture(app, "identity-\(sample)")
    }

    func testReaderWithUnrelatedSavedCopyOpensSetup() {
        checkScan(sample: "home-reader-other", method: "reader")
    }

    func testReaderWithMatchingSavedCopyOpensDetails() {
        let app = launch("home-reader-saved")
        XCTAssertFalse(app.buttons["identity.home.open"].exists)
        capture(app, "identity-home-reader-saved")
        openSavedIdentity(in: app)
        XCTAssertFalse(app.buttons["identity.back"].exists)
        XCTAssertFalse(app.buttons["identity.entry.camera"].exists)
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

        for date in ["15 03 1990", "15 03 2035"] {
            let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", date)).firstMatch
            XCTAssertTrue(row.waitForPresence(timeout: 5), "Missing spaced date in document details")
        }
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
        let files = app.buttons["Save to Files"]
        XCTAssertTrue(files.waitForPresence(timeout: 5))
        XCTAssertTrue(app.buttons["Save to Photos"].isHittable)
        capture(app, "identity-export-destinations")
        files.tapWhenReady()
        try cancelPhotoExport(in: app)

        wait { export.exists && export.isEnabled && export.isHittable }
        XCTAssertEqual(export.label, "Export photo…")
        XCTAssertTrue(result(in: app).exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture(app, "identity-export-cancelled")
    }

    private func launch(_ sample: String, language: String = "en") -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        let homeButton: String?
        switch sample {
        case "home-saved-card": homeButton = "identity.home.open"
        case "home", "home-no-reader", "home-empty-reader", "home-reader-saved":
            homeButton = "identity.home.view"
        case "home-offline", "home-empty-slot": homeButton = "signing.method"
        case "home-reader-other": homeButton = "identity.home.open"
        case "home-empty", "home-reader", "home-locked", "home-multiple": homeButton = "identity.home.open"
        default: homeButton = nil
        }
        // MSIGN_DEMO_CARDS would put the app in signing demo mode and hide this Settings row.
        app.launchEnvironment = [
            "MSIGN_QA_NO_HARDWARE": "1",
            "MSIGN_DEMO_PREFERENCES_SUITE": "md.esemnbun.qa.identity.\(UUID().uuidString)",
            "MSIGN_DEMO_TAB": homeButton == nil ? "settings" : "sign",
            "MSIGN_QA_IDENTITY": sample
        ]
        app.launchArguments = ["-appLanguage", language, "-AppleLanguages", "(\(language))",
                               "-appTheme", "light", "-bridgeEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons[homeButton ?? "settings.sheet.done"].waitForPresence(timeout: 20))
        return app
    }

    private func checkScan(sample: String, method: String) {
        let app = launch(sample)
        let scan = app.buttons["identity.home.open"]
        guard scan.waitUntilReady() else { return }
        XCTAssertEqual(scan.label, "Read card")
        XCTAssertGreaterThanOrEqual(scan.frame.height, 44)
        XCTAssertGreaterThanOrEqual(scan.frame.width, 44)
        XCTAssertTrue(app.buttons["signing.method"].label.contains(method))
        XCTAssertTrue(app.buttons["sign.pickFiles"].isHittable)
        XCTAssertFalse(app.buttons["identity.home.view"].exists)
        capture(app, "identity-\(sample)-scan")

        if method == "NFC" {
            // Tapping the caption below the circle opens the same sheet as the glyph.
            scan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.90)).tap()
            XCTAssertTrue(app.buttons["identity.entry.manual"].waitForPresence(timeout: 10))
            let close = app.buttons["settings.sheet.done"]
            close.tapWhenReady()
            wait { !close.exists && scan.isEnabled && scan.isHittable }
            XCTAssertEqual(scan.label, "Read card")
            capture(app, "identity-\(sample)-after-caption-tap")
            scan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32)).tap()
        } else {
            scan.tap()
        }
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
        XCTAssertTrue(save.waitForPresence(timeout: 30), "Files must present the photo export panel")
        capture(app, "identity-export-panel")
        // The iPad sidebar's Cancel is in remote Files, while the presenting
        // card's Close stays in the app tree behind it.
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Close"])).firstMatch
        if app.filePicker.buttons["Cancel"].firstMatch.exists {
            try NativeFilePicker(app: app).cancel()
        } else if cancel.exists && cancel.isHittable {
            cancel.tapWhenReady()
        } else {
            // Inside a folder Files can show only Back and Save. Dismiss using the sheet grabber.
            let picker = app.filePicker
            XCTAssertTrue(picker.exists)
            let start = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01))
            let end = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        }
        wait { !app.filePicker.exists && !save.exists }
    }

    private func switchMethod(to method: XCUIElement, restingTop: CGFloat, in app: XCUIApplication) {
        // On the Duo the keyboard can leave the picker behind the navigation bar
        // while the toolbar buttons are absent from the accessibility snapshot.
        // Restore the picker's own position measured before entering the fields.
        let picker = app.segmentedControls["identity.method"]
        let form = app.scrollViews.containing(.segmentedControl, identifier: "identity.method").firstMatch
        let delta = restingTop - picker.frame.minY
        if delta > 2 {
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.36))
            let end = start.withOffset(CGVector(dx: 0, dy: delta + 12))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        capture(app, method.label == "NFC" ? "identity-manual-reader" : "identity-manual-nfc")
        method.tapWhenReady()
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
        // iPad can present the numeric keypad in a popover over the form.
        // The keypad can cover any field. Tap the neutral sheet title first.
        let keypad = app.popovers.keys["1"].firstMatch
        if keypad.exists {
            // A keyboard transition can hide individual toolbar actions from XCTest.
            guard let bar = app.navigationBars.allElementsBoundByIndex.last else {
                return XCTFail("Expected the card sheet navigation bar above the keypad")
            }
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            wait { !keypad.exists }
        }
        // Dismiss only the keyboard's Done, never the sheet's confirmation action.
        let done = app.buttons.matching(NSPredicate(format: "label IN %@ AND identifier != %@",
                                                    ["Done", "Gata"], "settings.sheet.done")).firstMatch
        if done.exists, done.isHittable { done.tapWhenReady() }
    }

    private func enter(_ text: String, in key: String, app: XCUIApplication) {
        let input = app.textFields["identity.entry.\(key)"]
        XCTAssertTrue(input.waitForPresence(timeout: 5))
        // Let the form advance its own focus. A full swipe here can send the next
        // field past the top edge when the software keyboard shrinks the viewport.
        if key != "identity_number",
           let next = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@",
                                                       "identity.entry.next", ["Next", "Înainte"]))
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
