import CAdwaita
import Foundation
import MoldSignKit
import XCTest
@testable import MoldSignGnome

/// Exercise the actual settings sheets without credentials, a reader or a phone.
final class CardAndClientDialogTests: GnomeTestCase {
    private var window: UnsafeMutablePointer<GtkWindow>!
    private var harness: ControllerHarness?

    override func setUpWithError() throws {
        try GTKTest.require()
        L10n.language = "en"
        window = GTKTest.window()
    }

    override func tearDown() {
        harness?.controller.shutdown()
        GTKTest.pump()
        if let window {
            GTKTest.dismissDialogs(window)
            GTKTest.close(window)
        }
        while let chooser = GTKTest.fileChooser() { gtk_window_destroy(chooser.cast()); GTKTest.pump() }
        harness = nil
        L10n.language = nil
    }

    private func visibleSheet() throws -> Widget {
        let sheet = try XCTUnwrap(GTKTest.visibleDialog(window))
        // Let libadwaita 1.5 finish opening before driving a nested dialog or a close.
        GTKTest.pump(0.4)
        XCTAssertEqual(GTKTest.visibleDialog(window), sheet)
        return sheet.widget
    }

    private func click(_ key: L10n.Key, on sheet: Widget) throws {
        let button = try XCTUnwrap(GTKTest.buttons(sheet, labelled: L10n.text(key)).last, key.rawValue)
        XCTAssertNotEqual(gtk_widget_get_sensitive(button), 0)
        GTKTest.click(button)
    }

    private func openClients(folder: URL, clients: [MCPClient]) throws -> (ControllerHarness, Widget) {
        var settings = TestSettings.defaults
        settings.mcp = MCPSettings(selection: try MCPFolder.select(url: folder), clients: clients)
        let h = ControllerHarness(cards: 0, settings: settings)
        harness = h
        presentMCPSettings(parent: window.widget, controller: h.controller)
        return (h, try visibleSheet())
    }

    func testClientSetupTracksFormatAndRejectsDuplicateOrBlankNames() throws {
        let existing = try MCPClient.issue(name: "Editor").0
        let (h, settings) = try openClients(folder: TestEnvironment.directory(), clients: [existing])
        try click(.automation_mcp_add, on: settings)
        let form = try visibleSheet()
        let format = try XCTUnwrap(GTKTest.row(form, titled: L10n.text(.automation_mcp_format)))
        let name = try XCTUnwrap(GTKTest.row(form, titled: L10n.text(.automation_mcp_name)))
        let create = try XCTUnwrap(GTKTest.button(form, labelled: L10n.text(.automation_mcp_create_copy)))
        for (index, choice) in MCPConfig.allCases.enumerated() {
            GTKTest.select(format, UInt32(index))
            XCTAssertEqual(GTKTest.text(name), choice == .other ? "" : choice.title)
            XCTAssertTrue(GTKTest.contains(form, text: choice.destination ?? MCPConfig.endpoint))
            XCTAssertEqual(gtk_widget_get_sensitive(create) != 0, choice != .other)
        }
        XCTAssertTrue(GTKTest.contains(form, text: L10n.text(.automation_mcp_manual_setup)))
        GTKTest.setText(name, "  EDITOR  ")
        XCTAssertEqual(gtk_widget_get_sensitive(create), 0)
        GTKTest.setText(name, "Work assistant")
        GTKTest.select(format, UInt32(try XCTUnwrap(MCPConfig.allCases.firstIndex(of: .codex))))
        XCTAssertEqual(GTKTest.text(name), "Work assistant")
        XCTAssertNotEqual(gtk_widget_get_sensitive(create), 0)
        XCTAssertTrue(GTKTest.contains(form, text: localized(.automation_mcp_destination, "TOML")))
        // Leave before issuance. Validating the form must never change the clipboard or register a client.
        adw_dialog_force_close(form.cast())
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window)?.widget == settings }))
        XCTAssertEqual(h.settings.value.mcp.clients, [existing])
        XCTAssertFalse(h.controller.mcp.running)
    }

    func testRevocationAndForgettingTheFolderEachRequireConfirmation() throws {
        let folder = TestEnvironment.directory()
        let first = try MCPClient.issue(name: "Editor").0
        let second = try MCPClient.issue(name: "Assistant").0
        let (h, settings) = try openClients(folder: folder, clients: [first, second])
        let tooltip = localized(.automation_mcp_revoke_client, first.name)
        func answer(_ response: String) throws {
            let prompt = try visibleSheet()
            guard GTKTest.isA(prompt, adw_alert_dialog_get_type()) else { return XCTFail("Missing confirmation") }
            XCTAssertEqual(adw_alert_dialog_get_default_response(prompt.cast()).map { String(cString: $0) }, "cancel")
            GTKTest.respond(prompt.cast(), response)
            XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window)?.widget == settings }))
        }
        for response in ["cancel", "ok"] {
            GTKTest.click(try XCTUnwrap(GTKTest.buttons(settings, tooltip: tooltip).first))
            try answer(response)
            XCTAssertEqual(h.settings.value.mcp.clients, response == "cancel" ? [first, second] : [second])
        }
        XCTAssertTrue(GTKTest.buttons(settings, tooltip: tooltip).isEmpty)
        XCTAssertTrue(GTKTest.contains(settings, text: second.name))
        try click(.automation_mcp_forget, on: settings)
        try answer("cancel")
        XCTAssertEqual(h.settings.value.mcp.selection?.path, folder.path)
        XCTAssertEqual(h.settings.value.mcp.clients, [second])
        try click(.automation_mcp_forget, on: settings)
        try answer("ok")
        XCTAssertEqual(h.settings.value.mcp, MCPSettings())
        let add = try XCTUnwrap(GTKTest.button(settings, labelled: L10n.text(.automation_mcp_add)))
        XCTAssertEqual(gtk_widget_get_sensitive(add), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testMissingFolderOffersRecoveryAndCancellingPickerKeepsSelection() throws {
        let folder = TestEnvironment.directory()
        let (h, settings) = try openClients(folder: folder, clients: [])
        let row = try XCTUnwrap(GTKTest.row(settings, titled: L10n.text(.automation_mcp_folder)))
        GTKTest.activateRow(row)
        XCTAssertTrue(GTKTest.answerFileChooser(nil))
        XCTAssertEqual(h.settings.value.mcp.selection?.path, folder.path)
        // Simulate a removed volume. No listener can start with an invalid grant.
        try FileManager.default.removeItem(at: folder)
        let enabled = try XCTUnwrap(GTKTest.row(settings, titled: L10n.text(.automation_mcp_enable)))
        GTKTest.setActive(enabled, true)
        XCTAssertTrue(h.settings.value.mcp.enabled)
        XCTAssertFalse(h.controller.mcp.running)
        XCTAssertTrue(GTKTest.contains(settings, text: L10n.text(.automation_mcp_retry)))
        GTKTest.setActive(enabled, false)
        XCTAssertFalse(h.settings.value.mcp.enabled)
        XCTAssertTrue(GTKTest.contains(settings, text: L10n.text(.automation_mcp_off)))
    }

    func testDemoDraftGainsCopyControlsOnlyAfterSaveAndCanReopenOffline() throws {
        let vault = FakeVault(), monitor = FakeMonitor()
        let controller = AppController(vault: vault, monitor: monitor, settingsStore: TestSettings(),
                                       bridge: FakeBridge(), demo: DemoMode("2"))
        controller.start()
        defer { controller.shutdown(); GTKTest.pump() }
        let cards = controller.identityCards
        let second = try XCTUnwrap(cards.demoCards.last)
        let id = second.certificate.sha1Hex
        XCTAssertFalse(cards.hasSaved(for: id))
        IdentitySheet(controller, phone: false).present(window.widget)
        let sheet = try visibleSheet()
        GTKTest.click(try XCTUnwrap(GTKTest.button(sheet, labelled: second.certificate.holder)))
        let copyNumber = localized(.identity_copy_value, L10n.text(.identity_number))
        XCTAssertTrue(GTKTest.contains(sheet, text: second.document.documentNumber))
        XCTAssertTrue(GTKTest.contains(sheet, text: L10n.text(.demo_card_source)))
        XCTAssertTrue(GTKTest.buttons(sheet, tooltip: copyNumber).isEmpty)
        XCTAssertTrue(GTKTest.buttons(sheet, labelled: L10n.text(.identity_export)).isEmpty)
        try click(.linux_cards_save, on: sheet)
        XCTAssertTrue(cards.hasSaved(for: id))
        XCTAssertEqual(cards.portrait(for: id), second.document.portrait)
        XCTAssertEqual(GTKTest.buttons(sheet, tooltip: copyNumber).count, 1)
        let export = try XCTUnwrap(GTKTest.button(sheet, labelled: L10n.text(.identity_export)))
        XCTAssertEqual(gtk_widget_get_sensitive(export), 0, "The demo never exports an image")
        try click(.identity_lock_now, on: sheet)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) == nil }))
        XCTAssertFalse(cards.unlocked)
        XCTAssertTrue(cards.hasSaved(for: id))
        IdentitySheet(controller, phone: false, id: id).present(window.widget, open: true)
        let reopened = try visibleSheet()
        XCTAssertTrue(GTKTest.contains(reopened, text: second.document.documentNumber))
        XCTAssertEqual(cards.portrait(for: id), second.document.portrait)
        XCTAssertTrue(vault.saves.isEmpty)
        XCTAssertEqual(monitor.started, 0)
    }

    func testReaderSelectionClearsPreviousFieldsAndFailedReadKeepsNewOnes() throws {
        let reads = Locked<[String]>([])
        let service = SigningService()
        service.identityTransportFactory = { reader in
            reads.value.append(reader ?? "")
            throw TravelDocumentReader.Failure.authenticationFailed
        }
        // Seed both certificates before simulating insertion. A reader without
        // a readable certificate isn't eligible for the document picker.
        let h = ControllerHarness(cards: 2, service: service, start: false)
        harness = h
        h.start(cards: 0)
        IdentitySheet(h.controller, phone: false).present(window.widget)
        let sheet = try visibleSheet()
        func entries() -> [Widget] { GTKTest.widgets(sheet, ofType: adw_entry_row_get_type()) }
        XCTAssertTrue(entries().isEmpty)
        h.insert(2)
        let number = try XCTUnwrap(entries().first)
        GTKTest.setText(number, "AA0000001")
        let title = L10n.text(.phone_source_reader)
        let reader = try XCTUnwrap(GTKTest.row(sheet, titled: title))
        adw_combo_row_set_selected(reader.cast(), 1)
        XCTAssertEqual(GTKTest.rows(sheet, titled: title).first, reader,
                       "The picker must remain mounted through the selection notifications")
        GTKTest.pump()
        XCTAssertEqual(GTKTest.selected(GTKTest.row(sheet, titled: title)), 1)
        let fields = entries()
        XCTAssertEqual(fields.count, 3)
        XCTAssertTrue(fields.allSatisfy { GTKTest.text($0) == "" })
        let values = ["AA0000002", "02 01 1990", "10 08 2034"]
        for (field, text) in zip(fields, values) { GTKTest.setText(field, text) }
        try click(.identity_read, on: sheet)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.showsLabel(sheet, L10n.text(.identity_auth_failed)) }))
        XCTAssertEqual(reads.value, [Fixtures.readers[1]])
        XCTAssertEqual(entries().compactMap { GTKTest.text($0) }, values)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
    }

    func testInvalidScanExplainsFailureWithoutOverwritingManualEntry() throws {
        let h = ControllerHarness(cards: 1)
        harness = h
        IdentitySheet(h.controller, phone: false).present(window.widget)
        let sheet = try visibleSheet()
        let number = try XCTUnwrap(GTKTest.widgets(sheet, ofType: adw_entry_row_get_type()).first)
        GTKTest.setText(number, "AA0000003")
        let image = try Fixtures.file(in: TestEnvironment.directory(), name: "invalid.png", contents: "Not an image")
        try click(.linux_cards_scan, on: sheet)
        // Camera-equipped hosts offer a choice. Always use the file, never the camera.
        if let chooser = GTKTest.visibleDialog(window), chooser.widget != sheet {
            guard GTKTest.isA(chooser, adw_alert_dialog_get_type()) else { return XCTFail("Unexpected scan prompt") }
            GTKTest.pump(0.4)
            GTKTest.respond(chooser, "file")
        }
        XCTAssertTrue(GTKTest.answerFileChooser(image.path))
        let alert = try XCTUnwrap(GTKTest.visibleDialog(window))
        guard GTKTest.isA(alert, adw_alert_dialog_get_type()) else { return XCTFail("No scan feedback") }
        XCTAssertTrue(GTKTest.pump(until: {
            adw_alert_dialog_get_body(alert.cast()).map { String(cString: $0) } == L10n.text(.linux_scan_failed)
        }))
        GTKTest.respond(alert, "cancel")
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window)?.widget == sheet }))
        XCTAssertEqual(GTKTest.text(number), "AA0000003")
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertFalse(h.controller.identityCards.busy)
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
    }
}
