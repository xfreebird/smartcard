import CAdwaita
import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// Preferences: the signature reason, the diagnostic log's rows and the device report dialog, driven through
/// their real rows and buttons. The device is a scripted one; no reader is opened.
final class DiagnosticsDialogTests: GnomeTestCase {
    private var window: UnsafeMutablePointer<GtkWindow>!
    private var harness: ControllerHarness?
    private var folder: URL!

    override func setUpWithError() throws {
        try GTKTest.require()
        L10n.language = "en"
        window = GTKTest.window()
        folder = TestEnvironment.directory()
    }

    override func tearDown() {
        while let chooser = GTKTest.fileChooser() { gtk_window_destroy(chooser.cast()); GTKTest.pump() }
        harness?.controller.shutdown()
        GTKTest.pump()
        if let window { GTKTest.dismissDialogs(window); GTKTest.close(window) }
        harness = nil
        L10n.language = nil
    }

    /// `transport` is the device in the reader. Without one there is no reader: no test reaches PC/SC.
    private func make(transport: @escaping (String?) throws -> CardTransport = { _ in throw CardError.noReader }) -> ControllerHarness {
        let h = ControllerHarness(cards: 1, transport: transport)
        harness = h
        return h
    }

    /// Opens Preferences and lets the opening animation finish: a dialog closed or covered while it is still
    /// opening stays open with libadwaita 1.5.
    private func preferences(_ controller: AppController) throws -> Widget {
        presentPreferences(parent: window.widget, controller: controller)
        GTKTest.pump(until: { GTKTest.visibleDialog(self.window) != nil }, timeout: 2)
        let dialog = try XCTUnwrap(GTKTest.visibleDialog(window))
        GTKTest.pump(0.4)
        return dialog.cast(GtkWidget.self)
    }

    private func row(_ root: Widget, _ key: L10n.Key, file: StaticString = #filePath, line: UInt = #line) throws -> Widget {
        try XCTUnwrap(GTKTest.row(root, titled: L10n.text(key), file: file, line: line), file: file, line: line)
    }

    private func subtitle(_ row: Widget) -> String {
        adw_action_row_get_subtitle(row.cast()).map { String(cString: $0) } ?? ""
    }

    private func clipboardText() -> String? {
        guard let display = gdk_display_get_default(),
              let provider = gdk_clipboard_get_content(gdk_display_get_clipboard(display)) else { return nil }
        var value = GValue()
        g_value_init(&value, g_type_from_name("gchararray"))
        defer { g_value_unset(&value) }
        guard gdk_content_provider_get_value(provider, &value, nil) != 0, let text = g_value_get_string(&value) else { return nil }
        return String(cString: text)
    }

    /// The report as the dialog shows it: the one selectable label.
    private func shownReport(_ dialog: Widget) -> String? {
        GTKTest.widgets(dialog, ofType: gtk_label_get_type())
            .first { gtk_label_get_selectable($0.opaque) != 0 && gtk_widget_get_mapped($0) != 0 }
            .flatMap { gtk_label_get_text($0.opaque) }.map { String(cString: $0) }
    }

    // MARK: - Signature reason

    func testStampPreferencesFeedThePreviewAndRetainTheLastCustomImage() throws {
        let h = make()
        let dialog = try preferences(h.controller)
        let picture = try row(dialog, .stamp_picture)
        let choose = try row(dialog, .stamp_picture_choose)
        let pictureURL = folder.appendingPathComponent("mark.svg")
        try Fixtures.svg.write(to: pictureURL)
        XCTAssertEqual(GTKTest.selected(picture), 0)
        GTKTest.select(picture, 2)
        XCTAssertTrue(GTKTest.answerFileChooser(pictureURL.path))
        XCTAssertEqual(h.controller.requestStamp.emblem, .svg(Fixtures.svg))
        XCTAssertNotEqual(gtk_widget_get_visible(choose), 0)
        GTKTest.select(picture, 1)
        XCTAssertEqual(h.controller.requestStamp.emblem, PDFStampEmblem.none)
        XCTAssertEqual(gtk_widget_get_visible(choose), 0)
        GTKTest.select(picture, 2)
        XCTAssertNil(GTKTest.fileChooser())
        XCTAssertEqual(h.controller.requestStamp.emblem, .svg(Fixtures.svg))
        GTKTest.setActive(try row(dialog, .stamp_app_line), false)
        XCTAssertFalse(h.controller.requestStamp.showsAppName)
        XCTAssertNil(h.controller.requestStamp.reason)
    }

    func testTheSignatureReasonInPreferencesIsKeptAndFollowsASavedStamp() throws {
        let h = make()
        let dialog = try preferences(h.controller)
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.linux_stamp)))
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.reason_setting_detail)))
        let reason = try row(dialog, .stamp_reason)
        let words = try row(dialog, .reason_custom_field)
        XCTAssertEqual(GTKTest.selected(reason), 0)
        XCTAssertEqual(gtk_widget_get_visible(words), 0)

        GTKTest.select(reason, 1)
        XCTAssertEqual(h.settings.value.signatureReason, "approved")
        GTKTest.select(reason, 3)
        XCTAssertNotEqual(gtk_widget_get_visible(words), 0)
        XCTAssertEqual(GTKTest.selected(reason), 3, "the row stays on the person's own reason while nothing is typed yet")
        XCTAssertEqual(h.controller.signatureReason.text(.en), PDFSignatureReason.standardText, "an empty reason signs as the standard one")
        GTKTest.setText(words, "Verificat juridic")
        XCTAssertEqual(h.settings.value.signatureReason, "custom:Verificat juridic")
        XCTAssertEqual(GTKTest.text(words), "Verificat juridic", "typing is not written back over the field")
        GTKTest.setText(words, String(repeating: "ș", count: 90))
        XCTAssertEqual(h.controller.signatureReason, .custom(String(repeating: "ș", count: PDFSignatureReason.maximumLength)))
        XCTAssertEqual(GTKTest.text(words)?.count, PDFSignatureReason.maximumLength)

        // A stamp saved meanwhile chose another reason: the rows follow it.
        h.controller.rememberStamp(PDFStampPlacement(reason: .endorsed))
        GTKTest.pump()
        XCTAssertEqual(GTKTest.selected(reason), 2)
        XCTAssertEqual(gtk_widget_get_visible(words), 0)
        XCTAssertEqual(h.settings.value.signatureReason, "endorsed")

        // Opened again, Preferences shows what was kept.
        GTKTest.dismissDialogs(window)
        h.controller.setSignatureReason(.custom("Pentru conformitate"))
        let again = try preferences(h.controller)
        XCTAssertEqual(GTKTest.selected(try row(again, .stamp_reason)), 3)
        XCTAssertEqual(GTKTest.text(try row(again, .reason_custom_field)), "Pentru conformitate")
    }

    // MARK: - Diagnostic log

    func testTheDiagnosticLogRowsTurnItOnSaveACopyAndDeleteIt() throws {
        let h = make()
        let dialog = try preferences(h.controller)
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.diag_title)))
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.diag_log_detail)))
        let log = try row(dialog, .diag_log)
        let save = try row(dialog, .diag_save)
        let delete = try row(dialog, .diag_delete)
        XCTAssertEqual(adw_switch_row_get_active(log.opaque), 0, "off until the person turns it on")
        XCTAssertEqual(gtk_widget_get_sensitive(save), 0)
        XCTAssertEqual(subtitle(save), L10n.text(.diag_empty))
        XCTAssertEqual(gtk_widget_get_sensitive(delete), 0)
        // An empty log has nothing to save: the row asks for no file.
        GTKTest.activateRow(save)
        GTKTest.pump(0.2)
        XCTAssertNil(GTKTest.fileChooser())

        GTKTest.setActive(log, true)
        XCTAssertTrue(h.diagnosticLog.isEnabled)
        XCTAssertTrue(h.settings.value.diagnosticLogEnabled)
        XCTAssertNotEqual(gtk_widget_get_sensitive(save), 0)
        XCTAssertEqual(subtitle(save), "")
        XCTAssertNotEqual(gtk_widget_get_sensitive(delete), 0)

        GTKTest.activateRow(save)
        let copy = folder.appendingPathComponent("for-the-developer.jsonl")
        XCTAssertTrue(GTKTest.answerFileChooser(copy.path))
        XCTAssertTrue(GTKTest.pump(until: { FileManager.default.fileExists(atPath: copy.path) }, timeout: 3))
        let saved = try String(contentsOf: copy, encoding: .utf8)
        XCTAssertEqual(saved, try String(contentsOf: h.diagnostics.file, encoding: .utf8))
        XCTAssertTrue(saved.contains("log.start"))
        XCTAssertTrue(GTKTest.contains(dialog, text: L10n.text(.protect_saved)), "the dialog says the copy was written")
        // A dismissed chooser saves nothing.
        GTKTest.activateRow(save)
        XCTAssertTrue(GTKTest.answerFileChooser(nil))

        // Off: the file stays until it is deleted.
        GTKTest.setActive(log, false)
        XCTAssertFalse(h.diagnosticLog.isEnabled)
        XCTAssertFalse(h.settings.value.diagnosticLogEnabled)
        XCTAssertNotEqual(gtk_widget_get_sensitive(save), 0)
        GTKTest.activateRow(delete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.diagnostics.file.path))
        XCTAssertEqual(gtk_widget_get_sensitive(save), 0)
        XCTAssertEqual(subtitle(save), L10n.text(.diag_empty))
        XCTAssertEqual(gtk_widget_get_sensitive(delete), 0)
        XCTAssertEqual(adw_switch_row_get_active(log.opaque), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "the saved copy is the person's")
    }

    func testALogLeftOnShowsOnAndALogThatCannotBeWrittenGoesBackOff() throws {
        var settings = TestSettings.defaults
        settings.diagnosticLogEnabled = true
        let on = ControllerHarness(cards: 1, settings: settings)
        harness = on
        var dialog = try preferences(on.controller)
        XCTAssertEqual(adw_switch_row_get_active(try row(dialog, .diag_log).opaque), 1)
        XCTAssertNotEqual(gtk_widget_get_sensitive(try row(dialog, .diag_save)), 0)
        GTKTest.dismissDialogs(window)
        on.controller.shutdown()

        let blocker = try Fixtures.file(in: folder, name: "not-a-folder")
        let h = ControllerHarness(cards: 1, diagnosticsFile: blocker.appendingPathComponent("log/esemnbun-diagnostics.jsonl"))
        harness = h
        dialog = try preferences(h.controller)
        let log = try row(dialog, .diag_log)
        GTKTest.setActive(log, true)
        XCTAssertFalse(h.diagnosticLog.isEnabled)
        XCTAssertEqual(adw_switch_row_get_active(log.opaque), 0, "the switch never says it records when it cannot")
        XCTAssertFalse(h.settings.value.diagnosticLogEnabled)
    }

    // MARK: - Device report

    func testTheDeviceReportIsReadOnRequestShownThenSavedOrCopied() throws {
        let token = ScriptedToken()
        let h = make(transport: { _ in token })
        let dialog = try preferences(h.controller)
        GTKTest.activateRow(try row(dialog, .diag_probe))
        GTKTest.pump(0.5)   // the report dialog opens over Preferences
        let report = try XCTUnwrap(GTKTest.visibleDialog(window)).cast(GtkWidget.self)
        XCTAssertEqual(String(cString: adw_dialog_get_title(report.cast())), L10n.text(.diag_probe_title))
        XCTAssertTrue(GTKTest.contains(report, text: L10n.text(.diag_probe_detail)))
        XCTAssertTrue(token.sent.isEmpty, "nothing is read until the person asks")
        XCTAssertNil(shownReport(report))
        XCTAssertFalse(GTKTest.showsLabel(report, L10n.text(.diag_probe_none)))
        let save = try XCTUnwrap(GTKTest.button(report, labelled: L10n.text(.diag_probe_save)))
        let copy = try XCTUnwrap(GTKTest.button(report, labelled: L10n.text(.diag_copy)))
        XCTAssertEqual(gtk_widget_get_mapped(save), 0, "nothing to save before the device was read")
        XCTAssertEqual(gtk_widget_get_mapped(copy), 0)

        GTKTest.click(GTKTest.button(report, labelled: L10n.text(.diag_probe_run)))
        XCTAssertTrue(GTKTest.pump(until: { self.shownReport(report) != nil }, timeout: 5))
        let text = try XCTUnwrap(shownReport(report))
        let lines = text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, AppDiagnostics.appLine)
        XCTAssertEqual(lines.dropFirst().first, "reader Scripted-token")
        XCTAssertTrue(lines.contains { $0.hasPrefix("eSemnBun device probe ") })
        XCTAssertTrue(token.sent.allSatisfy(DeviceProbe.allows))
        XCTAssertEqual(token.disconnects, 1)
        XCTAssertTrue(h.pinRequests.isEmpty, "the report never asks for a PIN")
        XCTAssertNotEqual(gtk_widget_get_mapped(save), 0)
        XCTAssertNotEqual(gtk_widget_get_mapped(copy), 0)

        GTKTest.click(copy)
        XCTAssertEqual(clipboardText(), text)
        GTKTest.click(save)
        let file = folder.appendingPathComponent("device.txt")
        XCTAssertTrue(GTKTest.answerFileChooser(file.path))
        XCTAssertTrue(GTKTest.pump(until: { FileManager.default.fileExists(atPath: file.path) }, timeout: 3))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text)
        XCTAssertTrue(GTKTest.contains(report, text: L10n.text(.protect_saved)))
        GTKTest.click(save)
        XCTAssertTrue(GTKTest.answerFileChooser(nil))

        // Reading again replaces the report.
        GTKTest.click(GTKTest.button(report, labelled: L10n.text(.diag_probe_run)))
        XCTAssertTrue(GTKTest.pump(until: { token.disconnects == 2 }, timeout: 5))
        GTKTest.pump(0.2)
        XCTAssertEqual(shownReport(report), text)
    }

    func testWithoutADeviceTheDialogSaysSoAndOffersNothingToSend() throws {
        let answers = Locked(0)
        let token = ScriptedToken()
        // No device first, then one: the message goes away when a report is there.
        let h = make(transport: { _ in
            answers.value += 1
            if answers.value == 1 { throw CardError.noReader }
            return token
        })
        presentDeviceReport(parent: window.widget, controller: h.controller)
        GTKTest.pump(0.5)
        let report = try XCTUnwrap(GTKTest.visibleDialog(window)).cast(GtkWidget.self)
        let run = try XCTUnwrap(GTKTest.button(report, labelled: L10n.text(.diag_probe_run)))
        GTKTest.click(run)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.showsLabel(report, L10n.text(.diag_probe_none)) }, timeout: 5))
        XCTAssertNil(shownReport(report))
        XCTAssertEqual(gtk_widget_get_mapped(try XCTUnwrap(GTKTest.button(report, labelled: L10n.text(.diag_copy)))), 0)
        XCTAssertNotEqual(gtk_widget_get_sensitive(run), 0, "the person can connect the reader and try again")

        GTKTest.click(run)
        XCTAssertTrue(GTKTest.pump(until: { self.shownReport(report) != nil }, timeout: 5))
        XCTAssertFalse(GTKTest.showsLabel(report, L10n.text(.diag_probe_none)))

        // Closed while the device is being read: the answer arrives to nothing.
        GTKTest.click(run)
        GTKTest.dismissDialogs(window)
        XCTAssertTrue(GTKTest.pump(until: { token.disconnects == 2 }, timeout: 5))
        GTKTest.pump(0.2)
        XCTAssertNil(GTKTest.visibleDialog(window))
    }

    func testThePreviewOffersTheLogButNoDeviceReport() throws {
        let demo = AppController(vault: FakeVault(), monitor: FakeMonitor(), settingsStore: TestSettings(), bridge: FakeBridge(),
                                 demo: DemoMode("1"))
        demo.start()
        defer { demo.shutdown() }
        let dialog = try preferences(demo)
        XCTAssertTrue(GTKTest.rows(dialog, titled: L10n.text(.diag_probe)).isEmpty, "the preview has no reader to read")
        let log = try row(dialog, .diag_log)
        XCTAssertEqual(adw_switch_row_get_active(log.opaque), 0)
        GTKTest.setActive(log, true)
        XCTAssertFalse(DiagnosticLog.shared.isEnabled, "the preview's log is its own")
        XCTAssertNotEqual(gtk_widget_get_sensitive(try row(dialog, .diag_save)), 0)
        GTKTest.setActive(log, false)
        GTKTest.activateRow(try row(dialog, .diag_delete))
        XCTAssertEqual(gtk_widget_get_sensitive(try row(dialog, .diag_save)), 0)
        GTKTest.dismissDialogs(window)

        let h = make()
        XCTAssertEqual(GTKTest.rows(try preferences(h.controller), titled: L10n.text(.diag_probe)).count, 1)
    }
}
