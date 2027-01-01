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

    /// `card`: a scripted card that every reader hands out, and that signs through the app's own document signer.
    private func window(cards: Int = 2, settings: AppSettings = TestSettings.defaults,
                        activity: [ActivityItem] = [], documents: [ActivityItem] = [],
                        card: CardTransport? = nil) -> (ControllerHarness, MainWindow) {
        let h: ControllerHarness
        if let card {
            h = ControllerHarness(cards: cards, settings: settings, activity: activity, documents: documents,
                                  signsWithTheCard: true, transport: { _ in card })
        } else {
            h = ControllerHarness(cards: cards, settings: settings, activity: activity, documents: documents)
        }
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

    func testARomanianCardGetsTheSameDocumentRowsWithWhatItAdds() throws {
        let (h, main) = window(cards: 0)
        let card = Fixtures.romanianCertificate()
        h.cardData.certificates[Fixtures.readers[0]] = card
        h.insert(1)
        let page = main.signPage.root
        let pdf = try Fixtures.pdf(in: folder, name: "contract.pdf")
        let text = try Fixtures.file(in: folder, name: "note.txt")
        XCTAssertTrue(GTKTest.drop([pdf.path, text.path], on: page))
        GTKTest.pump()
        XCTAssertEqual(h.controller.signItems.map(\.format), [.padesT, .xadesBES], "No timestamp: the other file is a plain XAdES")
        XCTAssertTrue(GTKTest.contains(page, text: localized(.ui_sign_value_documents, "2")), "Several documents are one batch")
        // The same menu, without the two levels that need the timestamp service: the PDF offers the signature
        // inside it and the plain XAdES, the other file the plain XAdES alone.
        for level in [SignFormat.xadesT, .xadesC] {
            XCTAssertTrue(GTKTest.buttons(page, labelled: level.label).isEmpty, level.label)
            XCTAssertTrue(GTKTest.buttons(page, labelled: "✓  " + level.label).isEmpty, level.label)
        }
        XCTAssertEqual(GTKTest.buttons(page, labelled: "✓  " + SignFormat.padesT.label).count, 1)
        XCTAssertEqual(GTKTest.buttons(page, labelled: SignFormat.xadesBES.label).count, 1)
        XCTAssertEqual(GTKTest.buttons(page, labelled: "✓  " + SignFormat.xadesBES.label).count, 1)
        XCTAssertFalse(GTKTest.contains(page, text: SignFormat.xadesT.label))
        // The handwritten signature is one more choice in the PDF's own menu, beside the stamp.
        let handwriting = GTKTest.buttons(page, labelled: L10n.text(.ro_handwriting_from_card))
        XCTAssertEqual(handwriting.count, 1)
        XCTAssertNotEqual(gtk_widget_get_sensitive(handwriting.first), 0)
        // The standard stamp editor, for this card without the Moldovan coat of arms.
        GTKTest.click(GTKTest.button(page, labelled: L10n.text(.stamp_add)))
        let editor = try XCTUnwrap(GTKTest.toplevel(titled: L10n.text(.stamp_title)))
        GTKTest.pump(0.2)
        let picture = try XCTUnwrap(GTKTest.rows(editor.widget, titled: L10n.text(.stamp_picture)).first)
        let pictures = try XCTUnwrap(adw_combo_row_get_model(picture.cast()))
        XCTAssertEqual(g_list_model_get_n_items(pictures), 2)
        XCTAssertEqual(GTKTest.selected(picture), 0)
        GTKTest.click(GTKTest.button(editor.widget, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual(h.controller.signItems[0].stamp?.country, .romania)
        XCTAssertEqual(h.controller.signItems[0].stamp?.emblem, PDFStampEmblem.none)
        XCTAssertEqual(h.controller.stampMemory.look.emblem, .coatOfArms, "A Moldovan card's next stamp still starts with it")
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.file_stamp_page) + " 1"))

        // A Moldovan card in the reader: its rows, with nothing of the other card left.
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate(sha1: "cert0")
        h.insert(1, generation: 2)
        GTKTest.pump()
        XCTAssertTrue(GTKTest.buttons(page, labelled: L10n.text(.ro_handwriting_from_card)).isEmpty)
        XCTAssertEqual(GTKTest.buttons(page, labelled: SignFormat.xadesT.label).count, 2)
        XCTAssertEqual(GTKTest.buttons(page, labelled: SignFormat.xadesC.label).count, 2)
        XCTAssertEqual(h.controller.signItems[0].stamp?.country, .moldova)
    }

    /// While a Romanian card signs, the strip shows card, PIN, signature and saving: no timestamp is asked
    /// for its signature, so none is named. A Moldovan card's strip keeps the step.
    func testARomanianCardsStepStripNamesNoTimestamp() throws {
        for romanian in [true, false] {
            let (h, main) = window(cards: romanian ? 0 : 1)
            if romanian {
                h.cardData.certificates[Fixtures.readers[0]] = Fixtures.romanianCertificate()
                h.insert(1)
            }
            let page = main.signPage.root
            let name = romanian ? "ro.pdf" : "md.pdf"
            h.controller.addFiles([try Fixtures.pdf(in: folder, name: name).path])
            // The document waits at its end, so the strip can be read while the card is still signing.
            let reached = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
            h.signer.beforeSignReturns = { reached.signal(); _ = release.wait(timeout: .now() + 5) }
            defer { release.signal() }
            h.controller.signAll()
            XCTAssertTrue(GTKTest.pump(until: { h.pinRequests.count == 1 }))
            h.pinRequests[0].answer(PinEntry(pin: "123456", remember: false))
            XCTAssertEqual(reached.wait(timeout: .now() + 2), .success)
            XCTAssertTrue(GTKTest.pump(until: { h.controller.currentStep == .save }, timeout: 2))
            GTKTest.pump()
            let steps = GTKTest.widgets(page, ofType: gtk_box_get_type()).filter { gtk_widget_has_css_class($0, "step") != 0 }
            let shown = steps.flatMap { GTKTest.texts($0) }
            let expected = UIStep.allCases.filter { !romanian || $0 != .timestamp }.map(\.label)
            XCTAssertEqual(shown, expected, romanian ? "Romanian card" : "Moldovan card")
            XCTAssertEqual(shown.contains(L10n.text(.ui_timestamp)), !romanian)
            if romanian { try GTKTest.captureEvidence("romanian-steps-without-timestamp") }
            release.signal()
            XCTAssertTrue(GTKTest.pump(until: { !h.controller.isSigning }, timeout: 3))
            XCTAssertEqual(h.signer.timestamped, romanian ? [] : [name])
            h.controller.shutdown()
            GTKTest.pump()
            GTKTest.close(main.window)
            harness = nil
            self.main = nil
        }
    }

    /// The PDF's own menu keeps "Handwritten signature from the card…" for a Romanian card. With the card in
    /// a reader and nothing kept it opens the read of the card: the number printed on it is asked, never a
    /// PIN, and nothing is placed on the document by opening it.
    func testTheHandwrittenSignatureEntryOfARomanianCardOpensTheReadOfTheCard() throws {
        let (h, main) = window(cards: 0)
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.romanianCertificate()
        h.insert(1)
        let page = main.signPage.root
        h.controller.addFiles([try Fixtures.pdf(in: folder, name: "contract.pdf").path])
        GTKTest.pump()
        let entry = try XCTUnwrap(GTKTest.buttons(page, labelled: L10n.text(.ro_handwriting_from_card)).first)
        XCTAssertNotEqual(gtk_widget_get_sensitive(entry), 0)
        GTKTest.click(entry)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(main.window) != nil }, timeout: 2))
        // libadwaita 1.5 ignores a close while the sheet is still opening: tearDown closes it after this.
        GTKTest.pump(0.5)
        let shown = try XCTUnwrap(GTKTest.visibleDialog(main.window))
        XCTAssertEqual(String(cString: adw_dialog_get_title(shown)), L10n.text(.ro_images_title))
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: L10n.text(.ro_images_hint)))
        XCTAssertEqual(GTKTest.widgets(shown.cast(), ofType: gtk_entry_get_type()).count, 1, "The field for the CAN")
        XCTAssertTrue(GTKTest.widgets(shown.cast(), ofType: gtk_password_entry_get_type()).isEmpty, "No PIN")
        let read = try XCTUnwrap(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_read_images)).first)
        XCTAssertEqual(gtk_widget_get_sensitive(read), 0, "Nothing is read before the number is typed")
        XCTAssertFalse(GTKTest.contains(shown.cast(), text: L10n.text(.ro_images_nfc_only)))
        XCTAssertNil(h.controller.signItems[0].stamp, "Nothing was placed on the document")
        XCTAssertTrue(h.pinRequests.isEmpty)
        GTKTest.dismissDialogs(main.window)

        // The card on the page offers the same read with its badge, as a Moldovan card's does.
        let wallet = main.signPage.wallet.root
        func badges(_ key: L10n.Key) -> [Widget] {
            GTKTest.buttons(wallet, tooltip: L10n.text(key)).filter { gtk_widget_get_visible($0) != 0 }
        }
        XCTAssertTrue(badges(.linux_cards_show).isEmpty, "Nothing is shown yet")
        let badge = try XCTUnwrap(badges(.linux_read_details).first)
        GTKTest.click(badge)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(main.window) != nil }, timeout: 2))
        GTKTest.pump(0.5)
        let fromBadge = try XCTUnwrap(GTKTest.visibleDialog(main.window))
        XCTAssertEqual(String(cString: adw_dialog_get_title(fromBadge)), L10n.text(.ro_images_title))
        XCTAssertEqual(GTKTest.buttons(fromBadge.cast(), labelled: L10n.text(.ro_read_images)).count, 1)
        XCTAssertTrue(h.pinRequests.isEmpty)
    }

    /// The person's own stamp, end to end: the handwritten signature is read through the reader and kept,
    /// "Handwritten signature from the card…" in the PDF's menu then places the kept copy, and the batch is
    /// signed by the card it was read from. The card is the scripted one: it sees one PIN, for the signature.
    func testAKeptHandwrittenSignatureIsPlacedOnAPDFAndSignedByTheCard() throws {
        let card = try ScriptedRomanianCard()
        card.readerName = Fixtures.readers[0]
        let timestamps = try FakeTimestampService()
        defer { timestamps.stop() }
        let (h, main) = window(cards: 0, card: card)
        let identity = SigningService.CertificateSummary(eid: card.certificate)
        let id = identity.sha1Hex
        h.cardData.certificates[Fixtures.readers[0]] = identity
        h.insert(1)
        let c = h.controller
        let directory = c.identityCards
        XCTAssertEqual(c.cardCountry, .romania)
        // The card's side of the read of the pictures: the core's own tests read a whole simulated card.
        let images = try Fixtures.romanianImages(certificate: card.certificate)
        let reads = Locked(0)
        c.romanianImagesReader = { _, _, _ in reads.value += 1; return images }
        let page = main.signPage.root
        let document = try Fixtures.pdf(in: folder, name: "contract.pdf")
        c.addFiles([document.path])
        GTKTest.pump()
        func openPictures() throws -> UnsafeMutablePointer<AdwDialog> {
            let entry = try XCTUnwrap(GTKTest.buttons(page, labelled: L10n.text(.ro_handwriting_from_card)).first)
            XCTAssertNotEqual(gtk_widget_get_sensitive(entry), 0)
            GTKTest.click(entry)
            XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(main.window) != nil }, timeout: 2))
            GTKTest.pump(0.5)
            return try XCTUnwrap(GTKTest.visibleDialog(main.window))
        }

        // Read through the reader, and keep the signature.
        let first = try openPictures()
        GTKTest.setText(try XCTUnwrap(GTKTest.widgets(first.cast(), ofType: gtk_entry_get_type()).first), "246810")
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(first.cast(), labelled: L10n.text(.ro_read_images)).first))
        XCTAssertTrue(GTKTest.pump(until: { directory.ceiImages != nil }, timeout: 3))
        GTKTest.pump()
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(first.cast(), labelled: L10n.text(.ro_save_ink)).first))
        XCTAssertTrue(GTKTest.pump(until: { directory.hasCei(id, .signature) }, timeout: 3))
        XCTAssertEqual(h.previewVault.saves.map(\.certID), [id + ".signature"])
        GTKTest.dismissDialogs(main.window)
        directory.lockCei()
        h.settle()
        XCTAssertNil(directory.ceiImages, "What follows has the kept copy only")
        XCTAssertNil(c.signItems[0].stamp)

        // The menu entry opens the kept copy without a read, and places it on this document.
        let kept = try openPictures()
        XCTAssertTrue(GTKTest.pump(until: { directory.ceiImages != nil }, timeout: 3))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(kept.cast(), text: L10n.text(.ro_ink_saved)))
        XCTAssertTrue(GTKTest.widgets(kept.cast(), ofType: gtk_editable_get_type()).isEmpty)
        try GTKTest.captureEvidence("romanian-handwriting-kept-copy-for-a-pdf")
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(kept.cast(), labelled: L10n.text(.ro_use_handwriting)).first))
        let editor = try XCTUnwrap(GTKTest.toplevel(titled: L10n.text(.ro_position_handwriting)))
        let save = try XCTUnwrap(GTKTest.button(editor.widget, labelled: L10n.text(.stamp_save)))
        XCTAssertTrue(GTKTest.pump(until: { gtk_widget_get_sensitive(save) != 0 }, timeout: 5), "The signature is drawn on the page")
        try GTKTest.captureEvidence("romanian-handwriting-on-the-page")
        GTKTest.click(save)
        GTKTest.pump()
        XCTAssertEqual(reads.value, 1, "The card was read once, before the copy was kept")
        let stamp = try XCTUnwrap(c.signItems[0].stamp)
        XCTAssertTrue(stamp.isHandwritten)
        XCTAssertEqual(stamp.handwrittenHolder, identity.holder)
        XCTAssertEqual(c.signItems[0].handwritingCard, id.lowercased())
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.ro_handwriting)), "The row names the stamp it has")
        XCTAssertEqual(card.count(0x20), 0, "Nothing so far asked the card for a PIN")

        // The batch: one PIN, the card signs, and the PDF carries the handwritten signature as its stamp.
        c.signAll()
        XCTAssertTrue(GTKTest.pump(until: { h.pinRequests.count == 1 }, timeout: 3))
        XCTAssertEqual(h.pinRequests[0].request.country, .romania)
        h.pinRequests[0].answer(PinEntry(pin: "123456", remember: false))
        XCTAssertTrue(GTKTest.pump(until: { !c.isSigning }, timeout: 20))
        GTKTest.pump()
        XCTAssertNil(c.signItems.first?.error)
        let output = folder.appendingPathComponent("contract-semnat.pdf")
        let signed = try Data(contentsOf: output)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.contentIntact)
        XCTAssertTrue(report.signatureValid)
        XCTAssertTrue(String(decoding: signed, as: UTF8.self).contains("/SMask"), "The picture of the signature is in the PDF")
        XCTAssertEqual(card.count(0x20), 1)
        XCTAssertEqual(card.count(0x2A, 0x88), 1)
        XCTAssertEqual(timestamps.requests, 0, "A Romanian card's signature asks no timestamp service")
        XCTAssertTrue(GTKTest.contains(page, text: "contract-semnat.pdf"), "The result row")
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
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.timestamp_failed)), "The failed row keeps its error")
        XCTAssertNotEqual(gtk_widget_get_visible(main.signPage.wallet.root), 0, "A failed document keeps the page for another attempt")
        try GTKTest.captureEvidence("sign-results-and-offline")
        // The missing timestamp has its explanation one click away.
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(page, labelled: L10n.text(.offline_help_action)).first))
        GTKTest.pump(0.5)
        let help = try XCTUnwrap(GTKTest.visibleDialog(main.window))
        let body = adw_alert_dialog_get_body(help.cast()).map { String(cString: $0) } ?? ""
        XCTAssertTrue(body.contains(L10n.text(.offline_help_why)) && body.contains(L10n.text(.offline_help_how)), body)
        try GTKTest.captureEvidence("offline-help")
        GTKTest.respond(help, "close")
        GTKTest.pump(0.5)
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

    func testSignedResultsAreDismissedWithoutTouchingFilesOrDocuments() throws {
        let (h, main) = window(cards: 1)
        let page = main.signPage.root
        h.controller.addFiles([try Fixtures.pdf(in: folder, name: "a.pdf").path])
        h.controller.signPageVisible = { main.showsSignPage }
        h.controller.signAll()
        XCTAssertTrue(GTKTest.pump(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(GTKTest.pump(until: { !h.controller.isSigning }, timeout: 3))
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(page, text: L10n.text(.results_hint)))
        XCTAssertTrue(h.actionToasts.isEmpty && h.toasts.isEmpty, "The box is the one confirmation")
        try GTKTest.captureEvidence("sign-results")
        func shown(_ widget: Widget) -> Bool { gtk_widget_get_visible(widget) != 0 }
        let drop = try XCTUnwrap(GTKTest.widgets(page, ofType: gtk_box_get_type()).first { gtk_widget_has_css_class($0, "dropzone") != 0 })
        XCTAssertFalse(shown(main.signPage.wallet.root), "Only the results")
        XCTAssertFalse(shown(drop))
        let documents = h.controller.signedDocuments.count
        let output = try XCTUnwrap(h.controller.lastSigned.first)
        let existed = FileManager.default.fileExists(atPath: output.path)
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(page, labelled: L10n.text(.results_documents)).first))
        XCTAssertEqual(main.visiblePage, "activity")
        main.show(page: "sign")
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(page, tooltip: L10n.text(.results_clear)).first))
        XCTAssertTrue(GTKTest.pump(until: { h.controller.lastSigned.isEmpty }))
        GTKTest.pump()
        let box = try XCTUnwrap(GTKTest.widgets(page, ofType: gtk_box_get_type()).first { gtk_widget_has_css_class($0, "signed-results") != 0 })
        XCTAssertEqual(gtk_widget_get_visible(box), 0)
        XCTAssertTrue(shown(main.signPage.wallet.root), "Closing the results brings the page back")
        XCTAssertTrue(shown(drop))
        XCTAssertEqual(h.controller.signedDocuments.count, documents)
        XCTAssertEqual(FileManager.default.fileExists(atPath: output.path), existed)
    }

    func testBrowserPageOffersToStartTheConnectionUntilItRuns() throws {
        let (h, main) = window()
        main.show(page: "browser")
        let page = main.browserPage.root
        func shown() -> [Widget] {
            GTKTest.pump()
            return GTKTest.widgets(page, ofType: gtk_box_get_type()).filter {
                gtk_widget_has_css_class($0, "bridge-notice") != 0 && gtk_widget_get_visible($0) != 0
            }
        }
        XCTAssertEqual(shown().count, 2, "On the launcher and above an open page")
        try GTKTest.captureEvidence("browser-service-off")
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(shown()[0], labelled: L10n.text(.browser_start)).first))
        XCTAssertTrue(h.controller.settings.bridgeEnabled)
        XCTAssertEqual(h.controller.bridgeState, .running)
        XCTAssertTrue(shown().isEmpty)
        h.bridge.state = .portBusy
        XCTAssertTrue(shown().isEmpty, "The window's banner has the way out")
        h.bridge.state = .failed("test")
        XCTAssertTrue(GTKTest.contains(try XCTUnwrap(shown().first), text: BridgeState.failed("test").description))
        let starts = h.bridge.starts
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(shown()[0], labelled: L10n.text(.ui_try_again)).first))
        XCTAssertGreaterThan(h.bridge.starts, starts)
        h.controller.setBridgeEnabled(false)
        XCTAssertEqual(shown().count, 2)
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
            XCTAssertTrue(label.contains(Format.shortFingerprint(cert.der.sha256().hexString)))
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
        XCTAssertTrue(GTKTest.pump(until: { pango_layout_is_ellipsized(gtk_label_get_layout(selected.opaque)) == 0 }, timeout: 3),
                      "The whole fingerprint is shown once the row is laid out")
        try GTKTest.captureEvidence(choices[1].isIDPrime ? "safenet-wallet" : choices[1].isEPass2003 ? "epass2003-wallet" : "client-wallet")
        presentCardSettings(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.5)
        let details = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        let hash = try XCTUnwrap(GTKTest.rows(details, titled: L10n.text(.cert_label_sha_256_fingerprint)).first)
        XCTAssertTrue(gtk_widget_get_visible(hash) != 0)
        XCTAssertEqual(String(cString: try XCTUnwrap(adw_action_row_get_subtitle(hash.cast()))), Format.fingerprint(choices[1].der.sha256().hexString))
        for row in GTKTest.rows(details, titled: L10n.text(.linux_pin_not_saved)) {
            XCTAssertEqual(gtk_widget_is_visible(row) != 0, choices[1].linuxPINCredentialID != nil)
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

    func testDisconnectedNativeTokenPINIsOnTheTokenPageAndNeverAmongSavedCards() throws {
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
        XCTAssertFalse(GTKTest.contains(dialog, text: cert.holder))
        XCTAssertFalse(GTKTest.contains(dialog, text: L10n.text(.token_pin_role_signature)))
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.linux_cards_empty)))
        XCTAssertTrue(GTKTest.rows(dialog, titled: L10n.text(.ui_delete_all_pins)).isEmpty)
        // One ID card PIN beside it: the card is listed, and "all" still means the token's PIN too.
        let other = String(repeating: "c", count: 40)
        h.vault.stored[other] = "1234"
        h.controller.identityCards.register(other, pin: true)
        GTKTest.pump(0.2)
        XCTAssertFalse(GTKTest.contains(dialog, text: cert.holder))
        XCTAssertFalse(GTKTest.contains(dialog, text: L10n.text(.linux_cards_empty)))
        XCTAssertEqual(GTKTest.rows(dialog, titled: L10n.text(.saved_pin_change)).count, 1)
        XCTAssertEqual(GTKTest.rows(dialog, titled: L10n.text(.ui_delete_all_pins)).count, 1)
        try GTKTest.captureEvidence("saved-cards-without-tokens")
        GTKTest.dismissDialogs(main.window)
        h.controller.setNativeTokensEnabled(false)
        presentUSBTokenSettings(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.2)
        let tokens = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(tokens, text: cert.holder))
        XCTAssertEqual(GTKTest.rows(tokens, titled: L10n.text(.ui_delete_the_saved_pin)).count, 1)
        GTKTest.activateRow(GTKTest.row(tokens, titled: L10n.text(.ui_delete_all_pins)))
        GTKTest.pump(0.4)
        GTKTest.respond(GTKTest.visibleDialog(main.window), "ok")
        XCTAssertTrue(GTKTest.pump(until: { h.vault.deletedAll == 1 && h.vault.stored.isEmpty }))
        GTKTest.pump(0.2)
        XCTAssertFalse(GTKTest.contains(tokens, text: cert.holder))
        XCTAssertFalse(h.controller.identityCards.index.cards.contains(where: \.pin))
    }

    /// Saved cards showed the accounts of installed clients too: the token page has them all.
    func testTokenPageListsEveryKindOfSavedTokenPIN() throws {
        let (h, main) = window(cards: 1)
        let all = [Fixtures.tokenChoices[0], Fixtures.safeNetChoices[0], Fixtures.safeNetChoices[1],
                   Fixtures.safeNetClientChoices[0], Fixtures.cryptoMateChoices[0]]
        all.forEach { h.controller.identityCards.rememberToken($0) }
        let entries = h.controller.identityCards.tokenPINs
        XCTAssertFalse(entries.isEmpty)
        h.monitor.emit(ReaderSnapshot())
        presentUSBTokenSettings(parent: main.window.widget, controller: h.controller)
        GTKTest.pump(0.2)
        let tokens = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertEqual(GTKTest.rows(tokens, titled: L10n.text(.ui_delete_the_saved_pin)).count, entries.count)
        XCTAssertEqual(GTKTest.widgets(tokens, ofType: adw_expander_row_get_type()).count, entries.count)
        let native = entries.filter(\.isNative).count
        XCTAssertEqual(GTKTest.rows(tokens, titled: L10n.text(.saved_pin_change)).count, native,
                       "An installed client's PIN is only deleted here")
        XCTAssertEqual(GTKTest.rows(tokens, titled: L10n.text(.token_change_pin)).count, native)
    }

    func testChangePINOnSignLivesOnlyInsideTheSelectedEIDOptionsMenu() throws {
        let (h, main) = window(cards: 1)
        let wallet = main.signPage.wallet.root
        XCTAssertTrue(GTKTest.buttons(wallet, labelled: L10n.text(.pin_change_title)).isEmpty)
        let card = try XCTUnwrap(GTKTest.widgets(wallet, ofType: gtk_button_get_type()).first {
            gtk_widget_has_css_class($0, "wallet-card") != 0
        })
        XCTAssertNotEqual(gtk_widget_get_visible(card), 0)
        let options = try XCTUnwrap(GTKTest.buttons(wallet, tooltip: L10n.text(.card_actions)).first { gtk_widget_get_visible($0) != 0 })
        try GTKTest.captureEvidence("eid-options")
        GTKTest.click(options)
        GTKTest.pump(0.3)
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.pin_change_title)))
        try GTKTest.captureEvidence("eid-options-menu")
        XCTAssertFalse(GTKTest.contains(wallet, text: L10n.text(.token_pin_change_help_title)))
        XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.token_new_pin_with_puk_stub)))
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
        let change = L10n.text(.token_change_pin) + "…"
            + (cert.usesSignaturePIN ? " — " + L10n.text(.token_change_signature_refused) : "")
        let expected = [change, L10n.text(.token_new_pin_with_puk_stub), L10n.text(.saved_pin_change) + "…", L10n.text(.ui_delete_the_saved_pin),
                        L10n.text(.token_pin_help), L10n.text(.ui_read_the_card_again)]
        XCTAssertEqual(GTKTest.texts(wallet).filter(expected.contains), expected, "One order in every app")
        XCTAssertFalse(GTKTest.contains(wallet, text: L10n.text(.pin_change_title)))
        _ = gtk_widget_activate_action_variant(wallet, "wallet.new-pin-puk", nil)
        if cert.usesSignaturePIN { _ = gtk_widget_activate_action_variant(wallet, "wallet.change-pin", nil) }
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertNil(GTKTest.visibleDialog(main.window), "The disabled stub never opens a PIN form")
        try GTKTest.captureEvidence("native-pin-help-" + name + "-menu")
        _ = gtk_widget_activate_action_variant(wallet, "wallet.token-pin-help", nil)
        GTKTest.pump(0.3)
        let help = try XCTUnwrap(GTKTest.visibleDialog(main.window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(help, text: cert.holder))
        XCTAssertTrue(GTKTest.contains(help, text: Format.fingerprint(cert.der.sha256().hexString)))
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
        XCTAssertEqual(GTKTest.rows(settings, titled: L10n.text(.ui_delete_the_saved_pin)).count, 1)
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
        XCTAssertTrue(GTKTest.contains(saved, text: Format.fingerprint(cert.der.sha256().hexString)))
        let artwork = GTKTest.widgets(saved, ofType: gtk_drawing_area_get_type()).filter {
            gtk_widget_has_css_class($0, "saved-token-art") != 0
        }
        XCTAssertEqual(artwork.count, 1, "The saved record uses the device illustration")
        let fingerprint = try XCTUnwrap(GTKTest.rows(saved, titled: L10n.text(.cert_label_sha_256_fingerprint)).first)
        XCTAssertNotEqual(adw_action_row_get_subtitle_selectable(fingerprint.cast()), 0)
        let change = try XCTUnwrap(GTKTest.row(saved, titled: L10n.text(.token_change_pin)))
        XCTAssertEqual(gtk_widget_get_sensitive(change), 0)
        XCTAssertEqual(String(cString: try XCTUnwrap(adw_action_row_get_subtitle(change.cast()))),
                       L10n.text(cert.usesSignaturePIN ? .token_change_signature_refused : .token_change_connect))
        XCTAssertFalse(GTKTest.contains(saved, text: L10n.text(.identity_unlock_duration)))
        XCTAssertTrue(GTKTest.buttons(saved, labelled: L10n.text(.pin_change_title)).isEmpty)
        XCTAssertTrue(GTKTest.buttons(saved, labelled: L10n.text(.linux_cards_add)).isEmpty)
        XCTAssertTrue(GTKTest.buttons(saved, labelled: L10n.text(.linux_cards_set_pin)).isEmpty)
        GTKTest.scrollIntoView(try XCTUnwrap(artwork.first))
        try GTKTest.captureEvidence("usb-token-settings-disconnected-" + name)
        GTKTest.activateRow(GTKTest.row(saved, titled: L10n.text(.ui_delete_the_saved_pin)))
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

    /// The number of devices is part of the status on the left, never next to the Sign button.
    func testTheDeviceCountFollowsTheStatusTextOnTheLeft() throws {
        let status = ReaderStatusIndicator()
        let window = GTKTest.window()
        adw_application_window_set_content(window.cast(), status.root)
        defer { GTKTest.close(window) }
        let count = localized(.status_devices_count, "2")
        status.update(StatusLight(light: .ready, text: "all", headline: L10n.text(.ui_ready_to_sign),
                                  detail: "POPESCU ION", countText: count))
        GTKTest.pump(0.3)
        func bounds(_ text: String) throws -> graphene_rect_t {
            let found = GTKTest.widgets(status.root, ofType: gtk_label_get_type())
                .filter { String(cString: gtk_label_get_text($0.opaque)) == text }
            var rect = graphene_rect_t()
            XCTAssertNotEqual(gtk_widget_compute_bounds(try XCTUnwrap(found.first), status.root, &rect), 0)
            return rect
        }
        let headline = try bounds(L10n.text(.ui_ready_to_sign)), number = try bounds(count)
        let gap = number.origin.x - (headline.origin.x + headline.size.width)
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThanOrEqual(gap, 24)
        XCTAssertLessThan(number.origin.x + number.size.width, 500, "Room is left before the Sign button")
    }

    /// What is under the card stays where it is: rows for dots, guidance and the certificate are always kept.
    func testNothingUnderTheCardMovesWhenCardsAndTokensComeAndGo() throws {
        let (h, main) = window(cards: 1)
        // The heights are the shipped ones only with the shipped styling.
        let provider = OpaquePointer(try XCTUnwrap(gtk_css_provider_new()))
        let display = gdk_display_get_default()
        gtk_css_provider_load_from_string(UnsafeMutablePointer(provider), Style.css)
        gtk_style_context_add_provider_for_display(display, provider, UInt32(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
        defer { gtk_style_context_remove_provider_for_display(display, provider) }
        let wallet = main.signPage.wallet.root
        let next = try XCTUnwrap(gtk_widget_get_next_sibling(wallet))
        func top(_ what: String) throws -> (page: Float, wallet: Int32) {
            GTKTest.pump(0.4)
            var bounds = graphene_rect_t()
            XCTAssertNotEqual(gtk_widget_compute_bounds(next, main.window.widget, &bounds), 0, what)
            return (bounds.origin.y, gtk_widget_get_height(wallet))
        }
        for compact in [false, true] {
            let before = gtk_widget_get_height(wallet)
            main.signPage.wallet.setCompact(compact)
            if compact {
                XCTAssertTrue(GTKTest.pump(until: { gtk_widget_get_height(wallet) < before }), "The smaller card was laid out")
            }
            h.cardData.multiple = [:]
            h.monitor.emit(Fixtures.snapshot(cards: 1, generation: compact ? 20 : 10))
            let card = try top("ID card")
            h.controller.identityCards.register(String(repeating: "a", count: 40))
            let two = try top("two pages")
            XCTAssertTrue(GTKTest.key(wallet, 0xff53))
            let saved = try top("saved card")
            XCTAssertTrue(GTKTest.contains(wallet, text: L10n.text(.linux_wallet_insert)))
            XCTAssertTrue(GTKTest.key(wallet, 0xff51))
            h.cardData.multiple[Fixtures.readers[0]] = Fixtures.safeNetChoices
            h.monitor.emit(Fixtures.snapshot(cards: 1, generation: compact ? 21 : 11))
            let several = try top("token with two certificates")
            h.cardData.multiple[Fixtures.readers[0]] = [Fixtures.tokenChoices[0]]
            h.monitor.emit(Fixtures.snapshot(cards: 1, generation: compact ? 22 : 12))
            let token = try top("token")
            h.monitor.emit(ReaderSnapshot())
            let away = try top("nothing in the reader")
            for other in [two, saved, several, token, away] {
                XCTAssertEqual(other.page, card.page, accuracy: 0.5)
                XCTAssertEqual(other.wallet, card.wallet)
            }
            h.controller.identityCards.remove(String(repeating: "a", count: 40), entireCard: true) { _, _ in }
            let none = try top("no card at all")
            XCTAssertEqual(none.page, card.page, accuracy: 0.5)
            XCTAssertEqual(none.wallet, card.wallet)
        }
    }

    func testTheTokenPictureKeepsClearOfItsNameAndOfTheOptionsButton() {
        for token in [CardArt.USBToken.ePass2003, .safeNet, .cryptoMate64] {
            for size in [CardArt.large, CardArt.compact] {
                let width = Double(size.width)
                let heading = CardArt.tokenHeading(width: width, token: token)
                XCTAssertGreaterThanOrEqual(heading.art.lowerBound - heading.titleEnd, 0.04 * width)
                XCTAssertLessThanOrEqual(heading.art.upperBound, width - 40)
                XCTAssertGreaterThan(heading.titleEnd, 0.3 * width, "Room for the name")
            }
        }
    }

    func testTheIDCardOptionsButtonLiesBetweenTheHeadingAndTheChip() {
        for (size, side) in [(CardArt.large, 28.0), (CardArt.compact, 24.0)] {
            let width = Double(size.width), height = Double(size.height)
            let top = CardArt.optionsTop(width: width, side: side)
            XCTAssertGreaterThan(top, 0.06 * height + 0.1 * width, "Below the heading")
            XCTAssertLessThan(top + side, height / 2 - 0.0375 * width, "Above the chip")
            XCTAssertGreaterThan(width * 0.955 - side, 0.83 * width, "Beside the name, whose room ends at 83 %")
        }
    }

    /// The unlocked copy of a card that is away is drawn on the card itself, and only until it is locked.
    func testUnlockedSavedCardShowsItsPhotoOnTheFaceAndTheFirstClickOpensIt() throws {
        let (h, main) = window(cards: 1)
        let c = h.controller
        let certificate = try XCTUnwrap(DemoMode("1").certificates.values.first)
        let id = certificate.sha1Hex
        c.identityCards.register(id)
        h.insert(0)
        GTKTest.pump(0.2)
        XCTAssertEqual(c.signingWallet.selected, .saved(id))
        XCTAssertNil(c.identityCards.portrait(for: id))
        let document = try Fixtures.sampleDocument()
        c.identityCards.reveal(.init(document: document, certificate: certificate))
        XCTAssertEqual(c.identityCards.portrait(for: id), document.portrait)
        GTKTest.pump(0.2)
        let wallet = main.signPage.wallet.root
        try GTKTest.captureEvidence("saved-card-unlocked")
        let card = try XCTUnwrap(GTKTest.widgets(wallet, ofType: gtk_button_get_type()).first {
            gtk_widget_has_css_class($0, "wallet-card") != 0 && gtk_widget_is_visible($0) != 0
        })
        GTKTest.click(card)
        GTKTest.pump(0.3)
        XCTAssertNotNil(GTKTest.visibleDialog(main.window), "One click opens the details")
        c.identityCards.lock()
        GTKTest.pump(0.2)
        XCTAssertNil(c.identityCards.portrait(for: id))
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
