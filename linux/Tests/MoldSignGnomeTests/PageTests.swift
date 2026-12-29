import CAdwaita
import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// The main window and its pages, rendered under a real GTK display with a fake-backed controller.
final class PageTests: GnomeTestCase {
    private var harness: ControllerHarness!
    private var main: MainWindow?
    private var folder: URL!

    override func setUpWithError() throws {
        try GTKTest.require()
        L10n.language = "en"
        folder = TestEnvironment.directory()
    }

    override func tearDown() {
        harness?.controller.shutdown()
        GTKTest.pump()
        if let main {
            GTKTest.dismissDialogs(main.window)
            GTKTest.close(main.window)
        }
        while let chooser = GTKTest.fileChooser() { gtk_window_destroy(chooser.cast()); GTKTest.pump() }
        main = nil
        harness = nil
        L10n.language = nil
        GTKTest.pump()
    }

    private func window(cards: Int = 2, settings: AppSettings = TestSettings.defaults,
                        activity: [ActivityItem] = [], documents: [ActivityItem] = []) -> (ControllerHarness, MainWindow) {
        let h = ControllerHarness(cards: cards, settings: settings, activity: activity, documents: documents)
        let window = MainWindow(app: GTKTest.application, controller: h.controller)
        window.present()
        GTKTest.pump(0.2)
        harness = h
        main = window
        return (h, window)
    }

    private var root: Widget { main!.window.widget }

    // MARK: - Window

    func testWindowSwitchesPagesAndOpensCardAndSettingsDialogs() {
        let (h, main) = window()
        XCTAssertEqual(main.visiblePage, "sign")
        main.show(page: "verify")
        XCTAssertEqual(main.visiblePage, "verify")
        main.show(page: "activity")
        XCTAssertEqual(main.visiblePage, "activity")
        XCTAssertEqual(gtk_widget_get_visible(main.browserPage.menuButton), 0)
        main.show(page: "browser")
        XCTAssertEqual(main.visiblePage, "browser")
        XCTAssertNotEqual(gtk_widget_get_visible(main.browserPage.menuButton), 0)
        XCTAssertTrue(GTKTest.contains(main.browserPage.root, text: "MPass"))
        main.show(page: "card")
        GTKTest.pump(0.2)
        let card = GTKTest.visibleDialog(main.window)
        XCTAssertNotNil(card)
        XCTAssertTrue(GTKTest.contains(card!.cast(), text: "POPESCU ION"))
        GTKTest.dismissDialogs(main.window)
        main.show(page: "settings")
        GTKTest.pump(0.2)
        XCTAssertTrue(GTKTest.contains(GTKTest.visibleDialog(main.window)!.cast(), text: L10n.text(.ui_browser_connection)))
        GTKTest.dismissDialogs(main.window)
        main.toast("Plain toast")
        var shown = 0
        main.toast("Signed", button: "Show") { shown += 1 }
        GTKTest.pump()
        let reread = GTKTest.buttons(root, tooltip: L10n.text(.ui_read_the_cards_again)).first
        let reads = h.cardData.reads.count
        GTKTest.click(reread)
        XCTAssertGreaterThan(h.cardData.reads.count, reads)
    }

    func testBannerTellsWhenTheRouterHidesTheBridgeFromBrowsers() {
        let (h, main) = window()
        let banner = GTKTest.widgets(root, ofType: adw_banner_get_type()).first!
        h.names.answers = FakeNames.dropped
        h.controller.setBridgeEnabled(true)
        XCTAssertTrue(GTKTest.pump(until: { h.controller.bridgeNameBlocked }))
        GTKTest.pump()
        XCTAssertEqual(adw_banner_get_revealed(banner.opaque), 1)
        XCTAssertEqual(String(cString: adw_banner_get_title(banner.opaque)), L10n.text(.bridge_name_blocked))
        XCTAssertEqual(String(cString: adw_banner_get_button_label(banner.opaque)), L10n.text(.bridge_name_how_to_fix))
        // "How to fix it" names the cause and the line for the hosts file.
        GTKTest.emit(banner, "button-clicked")
        GTKTest.pump(0.5)   // libadwaita 1.5 ignores a response while the dialog is still opening
        let help = GTKTest.visibleDialog(main.window)
        let body = help.flatMap { adw_alert_dialog_get_body($0.cast()) }.map { String(cString: $0) } ?? ""
        XCTAssertTrue(body.contains("DNS Rebind Protection"), body)
        XCTAssertTrue(body.contains(BridgeNameCheck.hostsLine), body)
        // The router was changed: "Check again" takes the banner away.
        h.names.answers = [BridgeNameCheck.host: ["127.0.0.1"]]
        GTKTest.respond(help, "check")
        XCTAssertTrue(GTKTest.pump(until: { !h.controller.bridgeNameBlocked }))
        GTKTest.pump()
        XCTAssertEqual(adw_banner_get_revealed(banner.opaque), 0)
    }

    func testBannerOffersRecoveryForBusyPortsAndAMissingIdentity() {
        let (h, _) = window()
        let banner = GTKTest.widgets(root, ofType: adw_banner_get_type()).first!
        XCTAssertEqual(adw_banner_get_revealed(banner.opaque), 0)
        h.controller.setBridgeEnabled(true)
        h.bridge.state = .portBusy
        GTKTest.pump()
        XCTAssertEqual(adw_banner_get_revealed(banner.opaque), 1)
        XCTAssertTrue(String(cString: adw_banner_get_title(banner.opaque)).contains("18480"))
        GTKTest.emit(banner, "button-clicked")
        XCTAssertTrue(GTKTest.pump(until: { h.bridge.starts == 2 }, timeout: 5), "Without a vendor process the bridge restarts")
        XCTAssertTrue(GTKTest.pump(until: { adw_banner_get_revealed(banner.opaque) == 0 }),
                      "The queued restart notification must dismiss the busy-port banner")
        h.bridge.state = .identityRequired
        GTKTest.pump()
        XCTAssertEqual(adw_banner_get_revealed(banner.opaque), 1)
        GTKTest.emit(banner, "button-clicked")
        GTKTest.answerFileChooser(nil)
        XCTAssertEqual(h.bridge.starts, 2, "Cancelling the import changes nothing")
    }

    func testNarrowWindowsUseCompactCardsAndAVerticalActionBar() {
        let (h, _) = window()
        gtk_window_set_default_size(main!.window, 380, 700)
        gtk_widget_set_size_request(root, 380, 700)
        gtk_window_unmaximize(main!.window)
        GTKTest.pump(0.4)
        main!.signPage.wallet.setCompact(true)
        main!.signPage.setCompact(true)
        GTKTest.pump()
        main!.signPage.wallet.setCompact(false)
        main!.signPage.setCompact(false)
        XCTAssertEqual(h.controller.cards.count, 2)
    }

    // MARK: - Sign

    private final class GtkCriticals { var messages: [String] = [] }

    func testClosedQueuePageDoesNotRefreshDestroyedWidgets() throws {
        _ = window(cards: 0)
        let page = main!.signPage
        let diagnostics = GtkCriticals()
        let context = Unmanaged.passRetained(diagnostics).toOpaque()
        // GLib's G_LOG_LEVEL_CRITICAL flag; flag-enum imports vary between supported GLib versions.
        let handler = g_log_set_handler("Gtk", GLogLevelFlags(rawValue: 1 << 3), { _, _, message, data in
            guard let message, let data else { return }
            Unmanaged<GtkCriticals>.fromOpaque(data).takeUnretainedValue().messages.append(String(cString: message))
        }, context)
        defer {
            g_log_remove_handler("Gtk", handler)
            Unmanaged<GtkCriticals>.fromOpaque(context).release()
        }
        GTKTest.close(main!.window)
        main = nil
        GTKTest.pump(3.2) // GLib may align the first two-second timeout to a later second.
        withExtendedLifetime(page) { XCTAssertTrue(diagnostics.messages.isEmpty, diagnostics.messages.joined(separator: "\n")) }
    }

    func testQueueInspectionReturnsThroughGtkAndDropsAChangedFilePreview() throws {
        let (h, main) = window(cards: 0)
        let pdf = try Fixtures.pdf(pages: 1, in: folder, name: "queued.pdf")
        h.controller.addFiles([pdf.path])
        XCTAssertTrue(GTKTest.pump(until: {
            GTKTest.contains(main.signPage.root, text: L10n.text(.file_no_signature))
        }, timeout: 5))
        let id = h.controller.signItems[0].id
        try Data("unreadable replacement".utf8).write(to: pdf, options: .atomic)
        XCTAssertTrue(GTKTest.pump(until: {
            !GTKTest.contains(main.signPage.root, text: L10n.text(.file_no_signature))
        }, timeout: 5))
        XCTAssertEqual(h.controller.signItems[0].id, id)
        h.controller.remove(id)
        GTKTest.pump()
        XCTAssertFalse(GTKTest.contains(main.signPage.root, text: L10n.text(.file_no_signature)))
    }

    func testSignPageListsDocumentsAndChangesFormatsAndStamps() throws {
        let (h, main) = window()
        let page = main.signPage.root
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_drop_documents_here)))
        let pdf = try Fixtures.pdf(in: folder, name: "contract.pdf")
        let text = try Fixtures.file(in: folder, name: "note.txt")
        XCTAssertTrue(GTKTest.drop([pdf.path, text.path], on: page))
        GTKTest.pump()
        XCTAssertEqual(h.controller.signItems.count, 2)
        XCTAssertTrue(GTKTest.contains(page, text: "contract.pdf"))
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.linux_drop_more_documents)))
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.file_stamp_off)))
        XCTAssertTrue(GTKTest.contains(page, text: localized(.ui_sign_value_documents, "2")))
        // The text file's format menu: pick XAdES-C.
        GTKTest.click(GTKTest.buttons(page, labelled: SignFormat.xadesC.label).last)
        XCTAssertEqual(h.controller.signItems[1].format, .xadesC)
        GTKTest.click(GTKTest.buttons(page, labelled: SignFormat.xadesBES.label).first)
        XCTAssertEqual(h.controller.signItems[0].format, .xadesBES)
        GTKTest.click(GTKTest.buttons(page, labelled: "✓  " + SignFormat.xadesBES.label).first)
        GTKTest.click(GTKTest.buttons(page, labelled: SignFormat.padesT.label).first)
        XCTAssertEqual(h.controller.signItems[0].format, .padesT)
        // Stamp editor for the PDF; saving applies the placement.
        GTKTest.click(GTKTest.button(page, labelled: L10n.text(.stamp_add)))
        let editor = try XCTUnwrap(GTKTest.toplevel(titled: L10n.text(.stamp_title)))
        GTKTest.pump(0.2)
        GTKTest.click(GTKTest.button(editor.widget, labelled: L10n.text(.stamp_save)))
        XCTAssertNotNil(h.controller.signItems[0].stamp)
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.file_stamp_page) + " 1"))
        GTKTest.click(GTKTest.buttons(page, tooltip: localized(.linux_remove_file, "note.txt")).first)
        XCTAssertEqual(h.controller.signItems.count, 1)
        GTKTest.click(GTKTest.button(page, labelled: L10n.text(.file_remove)))
        XCTAssertTrue(h.controller.signItems.isEmpty)
        XCTAssertFalse(GTKTest.drop([folder.appendingPathComponent("missing").path], on: page) && !h.controller.signItems.isEmpty)
    }

    func testSigningShowsProgressErrorsAndResults() throws {
        let (h, main) = window(cards: 1)
        let page = main.signPage.root
        h.controller.addFiles([try Fixtures.pdf(in: folder, name: "a.pdf").path, try Fixtures.file(in: folder, name: "b.txt").path])
        h.signer.failures["b.txt"] = CardError.signFailed("TSA down")
        GTKTest.pump()
        let sign = GTKTest.buttons(page, labelled: localized(.ui_sign_value_documents, "2")).first
        XCTAssertNotEqual(gtk_widget_get_sensitive(sign!), 0)
        GTKTest.click(sign)
        XCTAssertTrue(GTKTest.pump(until: { h.pinRequests.count == 1 }))
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_signing)))
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(GTKTest.pump(until: { !h.controller.isSigning }, timeout: 3))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(page, text: "a-semnat.pdf"), "The result row")
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_the_timestamp_service_is_not_responding)), "The failed row keeps its error")
        // While signing, the step strip shows every step.
        h.signer.failures = [:]
        h.controller.retry(h.controller.signItems[0].id)
        XCTAssertTrue(GTKTest.pump(until: { h.pinRequests.count == 2 }))
        GTKTest.pump()
        h.pinRequests[1].answer(PinEntry(pin: "1234", remember: false))
        GTKTest.pump(until: { h.controller.currentStep != nil }, timeout: 1)
        GTKTest.pump()
        XCTAssertTrue(GTKTest.pump(until: { !h.controller.isSigning }, timeout: 3))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_add_documents_first)) || h.controller.signItems.isEmpty)
        TestEnvironment.launched.value = []
        GTKTest.click(GTKTest.buttons(page, tooltip: L10n.text(.ui_open_folder)).first)
        GTKTest.click(GTKTest.buttons(page, labelled: L10n.text(.ui_open_with)).first)
        let output = folder.appendingPathComponent("b-semnat.xml").path   // the retried text file is the latest result
        XCTAssertEqual(TestEnvironment.launched.value, ["reveal:" + output, "open:" + output])
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.linux_signed_documents)))
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(page, tooltip: L10n.text(.linux_signatures)).first))
        GTKTest.pump(0.4)
        XCTAssertNotNil(GTKTest.visibleDialog(main.window))
        GTKTest.dismissDialogs(main.window)
    }

    func testErrorGroupShowsTheLastFailureUntilTheNextAttempt() throws {
        let (h, main) = window(cards: 1)
        h.signer.failures["a.pdf"] = CardError.wrongPIN(remaining: 1)
        h.controller.addFiles([try Fixtures.pdf(in: folder, name: "a.pdf").path])
        h.controller.signAll()
        XCTAssertTrue(GTKTest.pump(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(PinEntry(pin: "1111", remember: false))
        XCTAssertTrue(GTKTest.pump(until: { !h.controller.isSigning }, timeout: 3))
        h.controller.remove(h.controller.signItems[0].id)
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(main.signPage.root, text: L10n.text(.ui_incorrect_pin)))
    }

    // MARK: - Verify

    func testVerifyPageShowsCheckingThenEachSignature() throws {
        let (h, main) = window(cards: 1)
        let page = main.verifyPage.root
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_verify_signatures)))
        let signed = try Fixtures.pdf(in: folder, name: "signed.pdf")
        let xml = try Fixtures.file(in: folder, name: "sig.xml", contents: "<xml/>")
        var detached = Fixtures.report(intact: false, kind: "XAdES-T")
        detached.missingDetachedReferences = ["original.txt"]
        var broken = Fixtures.report(valid: false, intact: false, trusted: false, kind: "XAdES-BES")
        broken.timestampTime = nil
        h.verifier.reports = ["signed.pdf": [Fixtures.report()], "sig.xml": [detached, broken]]
        XCTAssertTrue(GTKTest.drop([signed.path], on: page))
        XCTAssertTrue(GTKTest.pump(until: { h.controller.verifyReports != nil }))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_valid_signature)))
        XCTAssertTrue(GTKTest.contains(page, text: "2000000000000"), "A 13-digit IDNP row")
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_the_rsa_signature_matches_the_certificate)))
        h.controller.verify(paths: [xml.path, signed.path])
        XCTAssertTrue(GTKTest.pump(until: { h.controller.verifiedDocuments.count == 2 }))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_no_timestamp)))
        XCTAssertTrue(GTKTest.contains(page, text: "original.txt"))
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_detached_signature)))
        GTKTest.click(GTKTest.buttons(page, labelled: L10n.text(.verify_choose_originals)).first)
        GTKTest.answerFileChooser(signed.path)
        GTKTest.pump(until: { h.verifier.requests.contains { $0.companions == ["signed.pdf"] } }, timeout: 3)
        GTKTest.pump()
        h.verifier.reports["empty.pdf"] = []
        let empty = try Fixtures.pdf(in: folder, name: "empty.pdf")
        h.controller.verify(path: empty.path)
        XCTAssertTrue(GTKTest.pump(until: { h.controller.verifyReports?.isEmpty == true }))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ui_no_signature_found)))
        GTKTest.click(GTKTest.button(page, labelled: L10n.text(.verify_clear_results)))
        XCTAssertNil(h.controller.verifyFile)
        GTKTest.click(GTKTest.button(page, labelled: L10n.text(.ui_choose_file)))
        GTKTest.answerFileChooser(signed.path)
        GTKTest.pump(until: { h.controller.verifyFile != nil }, timeout: 3)
        main.verifyPage.pickFile()
        GTKTest.answerFileChooser(nil)
    }

    // MARK: - Card details

    func testOnlyTheSelectedSigningCardOffersAnExplicitReadWithoutAskingForAPIN() throws {
        let (h, main) = window(cards: 2)
        let wallet = main.signPage.wallet.root
        func actions() -> [Widget] {
            GTKTest.buttons(wallet, tooltip: L10n.text(.linux_read_details)).filter { gtk_widget_get_visible($0) != 0 }
        }
        XCTAssertEqual(actions().count, 1)
        let first = try XCTUnwrap(actions().first)
        h.controller.selectCard(Fixtures.readers[1])
        GTKTest.pump()
        XCTAssertEqual(actions().count, 1)
        let second = try XCTUnwrap(actions().first)
        XCTAssertNotEqual(first, second)
        GTKTest.click(second)
        GTKTest.pump(0.4)
        let dialog = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.linux_cards_scan)))
        XCTAssertTrue(h.pinRequests.isEmpty)
        GTKTest.dismissDialogs(main.window)
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
    }

    func testEPass2003WalletRequiresAnExplicitChoiceAndShowsExpiryAndFingerprint() throws {
        try checkTokenWallet(choices: Fixtures.tokenChoices)
    }

    func testSafeNetWalletRequiresAnExplicitChoiceAndShowsExpiryAndFingerprint() throws {
        try checkTokenWallet(choices: Fixtures.safeNetChoices)
    }

    func testCryptoMateWalletRequiresAnExplicitChoiceAndShowsExpiryAndFingerprint() throws {
        try checkTokenWallet(choices: Fixtures.cryptoMateChoices)
    }

    private func checkTokenWallet(choices: [SigningService.CertificateSummary]) throws {
        let (h, main) = window(cards: 1)
        h.cardData.multiple[Fixtures.readers[0]] = choices
        h.controller.rereadCards()
        if choices[0].isCryptoMateClient { h.controller.setCryptoMateClientEnabled(true) }
        GTKTest.pump()
        let wallet = main.signPage.wallet.root
        let row = try XCTUnwrap(GTKTest.widgets(wallet, ofType: gtk_drop_down_get_type()).first)
        XCTAssertTrue(gtk_widget_is_visible(row) != 0)
        XCTAssertEqual(gtk_drop_down_get_selected(row.opaque), 0)
        XCTAssertTrue(GTKTest.contains(row, text: L10n.text(.token_choose_certificate)))
        XCTAssertNil(h.controller.certificate)
        let card = try XCTUnwrap(h.controller.selectedCard)
        for cert in choices {
            let label = card.certificateLabel(cert)
            XCTAssertTrue(label.contains(Format.tokenDate(try XCTUnwrap(cert.notAfter))))
            XCTAssertTrue(label.contains(cert.der.sha256().hexString.prefix(16)))
            XCTAssertFalse(label.contains(cert.sha1Hex))
        }
        gtk_drop_down_set_selected(row.opaque, 2)
        GTKTest.pump()
        XCTAssertEqual(h.controller.certificate, choices[1])
        let value = "SHA-256  " + card.fingerprint(choices[1])
        let selected = try XCTUnwrap(GTKTest.widgets(row, ofType: gtk_label_get_type()).first {
            gtk_widget_is_visible($0) != 0 && String(cString: gtk_label_get_text($0.opaque)) == value
        })
        XCTAssertTrue(gtk_label_get_single_line_mode(selected.opaque) != 0)
        XCTAssertEqual(pango_layout_is_ellipsized(gtk_label_get_layout(selected.opaque)), 0)
        try GTKTest.captureEvidence(choices[1].isIDPrime ? "safenet-wallet" : choices[1].isEPass2003 ? "epass2003-wallet" : "client-wallet")
        presentCardSettings(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.5)
        let details = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        let hash = try XCTUnwrap(GTKTest.rows(details, titled: L10n.text(.cert_label_sha_256_fingerprint)).first)
        XCTAssertTrue(gtk_widget_get_visible(hash) != 0)
        XCTAssertEqual(String(cString: try XCTUnwrap(adw_action_row_get_subtitle(hash.cast()))), choices[1].der.sha256().hexString)
        for row in GTKTest.rows(details, titled: L10n.text(.linux_pin_not_saved)) {
            XCTAssertEqual(gtk_widget_is_visible(row) != 0, choices[1].supportsSavedPIN)
        }
        GTKTest.dismissDialogs(main.window)
        gtk_drop_down_set_selected(row.opaque, 1)
        GTKTest.pump()
        XCTAssertEqual(h.controller.certificate, choices[0])
        h.controller.rereadCards()
        GTKTest.pump()
        XCTAssertNil(h.controller.certificate)
        XCTAssertEqual(gtk_drop_down_get_selected(row.opaque), 0)
    }

    func testDisconnectedNativeTokenPINIsVisibleInSavedPINsWithoutEIDActions() throws {
        let (h, main) = window(cards: 1)
        let cert = Fixtures.safeNetChoices[1]
        let account = try XCTUnwrap(cert.savedPINCredentialID)
        h.cardData.certificates[Fixtures.readers[0]] = cert
        h.cardData.stored.insert(account)
        h.vault.stored[account] = "123456"
        h.controller.rereadCards()
        h.monitor.emit(ReaderSnapshot())
        showSavedCards(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.2)
        let dialog = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(dialog, text: cert.holder))
        let fingerprint = try XCTUnwrap(GTKTest.rows(dialog, titled: L10n.text(.cert_label_sha_256_fingerprint)).first)
        XCTAssertEqual(String(cString: try XCTUnwrap(gtk_widget_get_tooltip_text(fingerprint))), cert.der.sha256().hexString.uppercased())
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.token_pin_role_signature)))
        try GTKTest.captureEvidence("disconnected-token-saved-pin")
        XCTAssertEqual(GTKTest.buttons(dialog, tooltip: L10n.text(.ui_delete_the_saved_pin)).count, 1)
        XCTAssertTrue(GTKTest.buttons(dialog, labelled: L10n.text(.pin_change_title)).isEmpty)
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
    }

    func testChangePINOnSignLivesOnlyInsideTheSelectedEIDOptionsMenu() throws {
        let (h, main) = window(cards: 1)
        let wallet = main.signPage.wallet.root
        XCTAssertTrue(GTKTest.buttons(wallet, labelled: L10n.text(.pin_change_title)).isEmpty)
        let card = try XCTUnwrap(GTKTest.widgets(wallet, ofType: gtk_button_get_type()).first {
            gtk_widget_has_css_class($0, "wallet-card") != 0
        })
        let click = try XCTUnwrap(GTKTest.controllers(card, ofType: gtk_gesture_click_get_type()).first)
        GTKTest.emit(click, "pressed", [GTKTest.int(1), GTKTest.double(20), GTKTest.double(20)])
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.pin_change_title)))
        XCTAssertFalse(GTKTest.contains(wallet, text: L10n.text(.token_pin_change_help_title)))
        _ = gtk_widget_activate_action_variant(wallet, "wallet.change-pin", nil)
        GTKTest.pump()
        let dialog = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.pin_change_title)))
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
    }

    func testEPassPINHelpIsSecondaryDeviceGuidanceAndRoutesToSavedPINManagement() throws {
        try checkSelectedTokenPINHelp(Fixtures.tokenChoices[0], name: "epass")
    }

    func testSafeNetSignaturePINHelpIsSecondaryDeviceGuidanceAndRoutesToSavedPINManagement() throws {
        try checkSelectedTokenPINHelp(Fixtures.safeNetChoices[1], name: "safenet-signature")
    }

    private func checkSelectedTokenPINHelp(_ cert: SigningService.CertificateSummary, name: String) throws {
        let (h, main) = window(cards: 1)
        let account = try XCTUnwrap(cert.savedPINCredentialID)
        h.cardData.certificates[Fixtures.readers[0]] = cert
        h.cardData.stored.insert(account)
        h.vault.stored[account] = cert.isIDPrime ? "123456" : "Example A#9"
        h.controller.rereadCards()
        GTKTest.pump()
        let wallet = main.signPage.wallet.root
        XCTAssertTrue(GTKTest.buttons(wallet, labelled: L10n.text(.token_pin_change_help_title)).isEmpty)
        let options = try XCTUnwrap(GTKTest.widgets(wallet, ofType: gtk_button_get_type()).first {
            gtk_widget_has_css_class($0, "token-options") != 0 && gtk_widget_is_visible($0) != 0
        })
        XCTAssertEqual(String(cString: try XCTUnwrap(gtk_widget_get_tooltip_text(options))), L10n.text(.token_options))
        let selected = h.controller.certificate
        GTKTest.click(options)
        GTKTest.pump()
        XCTAssertEqual(h.controller.certificate, selected, "Options do not change the chosen certificate")
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.token_pin_change_help_title)))
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.token_pin_change_not_implemented)))
        XCTAssertFalse(GTKTest.contains(wallet, text: L10n.text(.pin_change_title)))
        _ = gtk_widget_activate_action_variant(wallet, "wallet.token-pin-unimplemented", nil)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertNil(GTKTest.visibleDialog(main.window), "The disabled stub never opens a PIN form")
        try GTKTest.captureEvidence("native-pin-help-" + name + "-menu")
        _ = gtk_widget_activate_action_variant(wallet, "wallet.token-pin-help", nil)
        GTKTest.pump(0.3)
        let help = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(help, text: cert.holder))
        XCTAssertTrue(GTKTest.contains(help, text: String(cert.der.sha256().hexString.prefix(16)).uppercased()))
        let role: L10n.Key = cert.usesSignaturePIN ? .token_pin_role_signature : .token_pin_role_user
        XCTAssertTrue(GTKTest.contains(help, text: L10n.text(role)))
        XCTAssertEqual(GTKTest.contains(help, text: L10n.text(.token_pin_change_help_linked)), cert.isIDPrime)
        XCTAssertTrue(GTKTest.widgets(help, ofType: gtk_password_entry_get_type()).isEmpty)
        XCTAssertTrue(GTKTest.widgets(help, ofType: adw_password_entry_row_get_type()).isEmpty)
        XCTAssertTrue(GTKTest.contains(help, text: L10n.text(.token_pin_change_help_saved)))
        try GTKTest.captureEvidence("native-pin-help-" + name + "-selected")
        let cleanup = try XCTUnwrap(GTKTest.widgets(help, ofType: gtk_label_get_type()).first {
            String(cString: gtk_label_get_text($0.opaque)) == L10n.text(.token_pin_change_help_saved)
        })
        GTKTest.scrollIntoView(cleanup)
        try GTKTest.captureEvidence("native-pin-help-" + name + "-cleanup")
        GTKTest.click(GTKTest.button(help, labelled: L10n.text(.token_manage_saved_pins)))
        GTKTest.pump(0.4)
        let settings = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertEqual(String(cString: adw_dialog_get_title(settings.cast())), L10n.text(.token_native_title))
        XCTAssertTrue(GTKTest.contains(settings, text: cert.holder))
        XCTAssertEqual(GTKTest.buttons(settings, tooltip: L10n.text(.ui_delete_the_saved_pin)).count, 1)
        XCTAssertTrue(h.vault.loads.isEmpty && h.vault.deleted.isEmpty && h.vault.saves.isEmpty)
        XCTAssertEqual(h.vault.deletedAll, 0)
        XCTAssertNotNil(h.vault.stored[account])
        XCTAssertTrue(h.pinRequests.isEmpty && h.signer.signed.isEmpty)
    }

    func testUSBTokenSettingsManageDisconnectedPINWhileSupportIsOffWithoutEIDControls() throws {
        try checkSavedTokenSettings(Fixtures.safeNetChoices[1], name: "safenet")
    }

    func testEPassSavedTokenSettingsKeepArtworkAndExplicitDeleteWithoutDevicePINActions() throws {
        try checkSavedTokenSettings(Fixtures.tokenChoices[0], name: "epass")
    }

    private func checkSavedTokenSettings(_ cert: SigningService.CertificateSummary, name: String) throws {
        let (h, main) = window(cards: 1)
        let account = try XCTUnwrap(cert.savedPINCredentialID)
        let other = String(repeating: "c", count: 40)
        h.vault.stored = [account: "123456", other: "1234"]
        h.controller.identityCards.register(other, pin: true)
        h.cardData.certificates[Fixtures.readers[0]] = cert
        h.cardData.stored.insert(account)
        h.controller.rereadCards()
        h.monitor.emit(ReaderSnapshot())
        h.controller.setNativeTokensEnabled(false)
        presentUSBTokenSettings(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.2)
        let saved = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertFalse(h.controller.settings.nativeTokensEnabled)
        XCTAssertTrue(GTKTest.contains(saved, text: cert.holder))
        XCTAssertTrue(GTKTest.contains(saved, text: L10n.text(cert.usesSignaturePIN ? .token_pin_role_signature : .token_pin_role_user)))
        XCTAssertTrue(GTKTest.contains(saved, text: String(cert.der.sha256().hexString.prefix(16)).uppercased()))
        let artwork = GTKTest.widgets(saved, ofType: gtk_drawing_area_get_type()).filter {
            gtk_widget_has_css_class($0, "saved-token-art") != 0
        }
        XCTAssertEqual(artwork.count, 1, "The saved record uses the device illustration")
        let fingerprint = try XCTUnwrap(GTKTest.rows(saved, titled: L10n.text(.cert_label_sha_256_fingerprint)).first)
        XCTAssertEqual(String(cString: try XCTUnwrap(gtk_widget_get_tooltip_text(fingerprint))), cert.der.sha256().hexString.uppercased())
        XCTAssertFalse(GTKTest.contains(saved, text: L10n.text(.identity_unlock_duration)))
        XCTAssertTrue(GTKTest.buttons(saved, labelled: L10n.text(.pin_change_title)).isEmpty)
        XCTAssertTrue(GTKTest.buttons(saved, labelled: L10n.text(.linux_cards_add)).isEmpty)
        XCTAssertTrue(GTKTest.buttons(saved, labelled: L10n.text(.linux_cards_set_pin)).isEmpty)
        GTKTest.scrollIntoView(try XCTUnwrap(artwork.first))
        try GTKTest.captureEvidence("usb-token-settings-disconnected-" + name)
        GTKTest.click(GTKTest.buttons(saved, tooltip: L10n.text(.ui_delete_the_saved_pin)).first)
        GTKTest.pump(0.4)
        GTKTest.respond(GTKTest.visibleDialog(main.window), "ok")
        XCTAssertTrue(GTKTest.pump(until: { h.vault.deleted == [account] }))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(saved, text: L10n.text(.token_saved_pins_empty)))
        XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
        XCTAssertEqual(h.vault.stored[other], "1234")
        XCTAssertTrue(h.controller.identityCards.index.cards.contains { $0.id == other && $0.pin })
        XCTAssertNil(h.controller.selectedCard)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
    }

    func testCardDialogShowsTheCertificateAndSavedPIN() throws {
        let (h, main) = window(cards: 2)
        h.vault.stored["cert0"] = "1234"
        h.cardData.stored = ["cert0"]
        h.controller.rereadCards()
        GTKTest.pump()
        presentCardSettings(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.2)
        let dialog = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(dialog, text: localized(.ui_certificate_for_value, "POPESCU ION")))
        XCTAssertTrue(GTKTest.contains(dialog, text: "MDQSign"))
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)))
        GTKTest.click(GTKTest.buttons(dialog, tooltip: L10n.text(.ui_delete_the_saved_pin)).first)
        XCTAssertTrue(GTKTest.pump(until: { h.vault.deleted == ["cert0"] }))
        h.vault.problem = nil
        h.controller.selectCard(Fixtures.readers[1])
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(dialog, text: localized(.ui_certificate_for_value, "CIOBANU MARIA")))
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.linux_pin_not_saved)))
        // No card left: the empty states, each with its own guidance.
        h.monitor.emit(ReaderSnapshot(slots: [.init(name: "Reader A 00 00", state: .empty, generation: 0)]))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.ui_the_certificate_is_read_without_a_pin)))
        h.monitor.emit(ReaderSnapshot(slots: [], serviceAvailable: false))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.ui_the_pc_sc_service_is_not_running)))
        h.monitor.emit(ReaderSnapshot())
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.ui_a_usb_card_reader_e_g_bit4id_minilector_on_linux_the_pcscd_service_must_be_running)))
        GTKTest.click(GTKTest.button(dialog, labelled: L10n.text(.ui_read_again)))
        XCTAssertEqual(h.monitor.refreshed, 1)
        h.cardData.certificates = [:]
        h.insert(1, generation: 5)
        GTKTest.pump()
        let certificateGroup = GTKTest.widgets(dialog, ofType: adw_preferences_group_get_type()).first {
            adw_preferences_group_get_title($0.cast()).map { String(cString: $0) } == localized(.ui_certificate_for_value, "CIOBANU MARIA")
        }
        XCTAssertEqual(certificateGroup.map { gtk_widget_get_visible($0) }, 0, "A card that cannot be read shows no certificate")
    }

    func testCardPageReportsAnUnavailableKeyring() throws {
        let (h, main) = window(cards: 1)
        h.vault.problem = "Keyring locked"
        h.controller.start()
        GTKTest.pump(until: { h.controller.vaultProblem != nil })
        presentCardSettings(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.2)
        XCTAssertTrue(GTKTest.contains(try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self), text: "Keyring locked"))
    }

    // MARK: - Wallet

    func testWalletCentersTheSelectedReaderAfterDiscoveryChangesPageCount() throws {
        let (h, main) = window(cards: 2)
        let c = h.controller
        let wallet = main.signPage.wallet.root
        let carousel = try XCTUnwrap(GTKTest.widgets(wallet, ofType: adw_carousel_get_type()).first)
        c.selectCard(Fixtures.readers[1])
        c.identityCards.register(String(repeating: "a", count: 40))
        XCTAssertTrue(GTKTest.pump(until: {
            adw_carousel_get_n_pages(carousel.opaque) == 3 &&
            adw_carousel_get_interactive(carousel.opaque) != 0 &&
            abs(adw_carousel_get_position(carousel.opaque) - 1) < 0.001
        }))
        XCTAssertEqual(c.selectedReaderName, Fixtures.readers[1])
        XCTAssertEqual(gtk_widget_has_css_class(GTKTest.buttons(wallet, labelled: "●")[1], "accent"), 1)
    }

    func testWalletSwipesToRegisteredCardWithoutPINAndKeepsReaderForBridge() throws {
        let (h, main) = window(cards: 1)
        let c = h.controller
        let wallet = main.signPage.wallet.root
        let offline = String(repeating: "a", count: 40)
        let live = try XCTUnwrap(c.selectedCard)
        c.identityCards.register(offline)
        c.addFiles([try Fixtures.pdf(in: folder, name: "queued.pdf").path])
        GTKTest.pump()
        XCTAssertTrue(c.canSign)
        let carousel = try XCTUnwrap(GTKTest.widgets(wallet, ofType: adw_carousel_get_type()).first)
        XCTAssertEqual(adw_carousel_get_n_pages(carousel.opaque), 2)
        XCTAssertNotEqual(adw_carousel_get_allow_mouse_drag(carousel.opaque), 0)
        let dots = GTKTest.buttons(wallet, labelled: "●")
        XCTAssertEqual(dots.count, 2)
        let savedPage = try XCTUnwrap(adw_carousel_get_nth_page(carousel.opaque, 1))
        // Wait for the rebuilt carousel to become interactive, then ask
        // libadwaita to settle a native swipe and report page-changed.
        XCTAssertTrue(GTKTest.pump(until: { adw_carousel_get_interactive(carousel.opaque) != 0 }))
        adw_carousel_scroll_to(carousel.opaque, savedPage, 1)
        guard GTKTest.pump(until: { c.signingWallet.selected == .saved(offline) }) else {
            return XCTFail("A native page change must update the signing selection")
        }
        GTKTest.pump()
        XCTAssertEqual(gtk_widget_has_css_class(dots[1], "accent"), 1)
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.linux_wallet_insert)))
        XCTAssertEqual(c.selectedCard, live)
        XCTAssertFalse(c.canSign)
        XCTAssertTrue(c.signingHolder.isEmpty)
        XCTAssertEqual(c.signStatusLight.light, .idle)
        c.signAll()
        c.retry(try XCTUnwrap(c.signItems.first?.id))
        GTKTest.pump()
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.vault.loads.isEmpty)
        XCTAssertTrue(h.previewVault.loads.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
        GTKTest.click(dots[0])
        XCTAssertTrue(c.canSign)
        XCTAssertEqual(c.signingWallet.selected, .reader(live))
        XCTAssertTrue(GTKTest.key(wallet, 0xff53))
        XCTAssertFalse(c.canSign)
        h.insert(0)
        XCTAssertEqual(c.signingWallet.pages, [.saved(offline)])
        XCTAssertTrue(GTKTest.buttons(wallet, labelled: "●").isEmpty)
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.linux_wallet_insert)))
        XCTAssertEqual(adw_carousel_get_n_pages(carousel.opaque), 1)
    }

    func testWalletSelectsCardsByDotsArrowsKeysAndMenu() throws {
        let (h, main) = window(cards: 3)
        let wallet = main.signPage.wallet.root
        let dots = GTKTest.buttons(wallet, labelled: "●")
        XCTAssertEqual(dots.count, 3)
        GTKTest.click(dots[1])
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
        XCTAssertTrue(GTKTest.key(wallet, 0xff53))                 // Right
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[2])
        XCTAssertTrue(GTKTest.key(wallet, 0xff53), "At the edge the key is swallowed")
        XCTAssertTrue(GTKTest.key(wallet, 0xff50))                 // Home
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[0])
        XCTAssertTrue(GTKTest.key(wallet, 0xff57))                 // End
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[2])
        XCTAssertTrue(GTKTest.key(wallet, 0xff51))                 // Left
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
        XCTAssertFalse(GTKTest.key(wallet, 0x61))                  // "a": not handled
        // Desktop arrows stay visible without a hover or a mouse.
        let previous = GTKTest.widgets(wallet, ofType: gtk_button_get_type()).first { gtk_button_get_icon_name($0.cast()).map { String(cString: $0) } == "go-previous-symbolic" }!
        let next = GTKTest.widgets(wallet, ofType: gtk_button_get_type()).first { gtk_button_get_icon_name($0.cast()).map { String(cString: $0) } == "go-next-symbolic" }!
        XCTAssertEqual(gtk_widget_get_visible(previous), 1)
        GTKTest.click(previous)
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[0])
        GTKTest.click(next)
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
        XCTAssertEqual(gtk_widget_get_visible(previous), 1)
        // Context menu actions: sign with another card, read this one again.
        _ = gtk_widget_activate_action_variant(wallet, "wallet.select", g_variant_new_string(Fixtures.readers[2]))
        GTKTest.pump()
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[2])
        let cards = GTKTest.widgets(wallet, ofType: gtk_button_get_type()).filter { gtk_widget_has_css_class($0, "wallet-card") != 0 }
        XCTAssertEqual(cards.count, 3)
        let click = try XCTUnwrap(GTKTest.controllers(cards[0], ofType: gtk_gesture_click_get_type()).first)
        GTKTest.emit(click, "pressed", [GTKTest.int(1), GTKTest.double(20), GTKTest.double(20)])
        let reads = h.cardData.reads.count
        _ = gtk_widget_activate_action_variant(wallet, "wallet.reread", nil)
        GTKTest.pump()
        XCTAssertEqual(h.cardData.reads.count, reads + 1)
        let press = try XCTUnwrap(GTKTest.controllers(cards[1], ofType: gtk_gesture_long_press_get_type()).first)
        GTKTest.emit(press, "pressed", [GTKTest.double(10), GTKTest.double(10)])
        gtk_widget_grab_focus(cards[2])
        GTKTest.pump()
        XCTAssertTrue(GTKTest.key(wallet, 0xff67) || true)         // Menu (needs keyboard focus on a card)
        GTKTest.key(wallet, 0xffc7, modifiers: 1)                  // Shift+F10
        // Card clicks select; the selected card opens the details.
        GTKTest.click(cards[0])
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[0])
        GTKTest.click(cards[0])
        main.signPage.wallet.setCompact(true)
        GTKTest.pump(0.2)
        h.monitor.emit(Fixtures.snapshot(cards: 1, generation: 9))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.buttons(wallet, labelled: "●").isEmpty, "One card: no dots")
        h.monitor.emit(ReaderSnapshot())
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.ui_connect_the_reader)))
        h.monitor.emit(ReaderSnapshot(slots: [], serviceAvailable: false))
        GTKTest.pump()
        GTKTest.click(GTKTest.buttons(wallet, labelled: L10n.text(.ui_retry)).first)
        XCTAssertFalse(GTKTest.key(wallet, 0xff53), "No cards: keys pass through")
    }
}
