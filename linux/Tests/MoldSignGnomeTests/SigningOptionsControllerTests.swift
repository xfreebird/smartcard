import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// The signature reason, the stamp's remembered look, PDF failures on a document's row, the diagnostic log
/// and the device report, through AppController with fakes. No card and no reader.
final class SigningOptionsControllerTests: GnomeTestCase {
    private var harness: ControllerHarness?
    private var folder: URL!

    override func setUp() {
        super.setUp()
        L10n.language = "en"
        folder = TestEnvironment.directory()
    }

    override func tearDown() {
        harness?.controller.shutdown()
        harness = nil
        L10n.language = nil
        super.tearDown()
    }

    /// `transport` is the device in the reader. Without one there is no reader: no test reaches PC/SC.
    private func make(settings: AppSettings = TestSettings.defaults, diagnosticsFile: URL? = nil,
                      transport: @escaping (String?) throws -> CardTransport = { _ in throw CardError.noReader }) -> ControllerHarness {
        let h = ControllerHarness(cards: 1, settings: settings, diagnosticsFile: diagnosticsFile, transport: transport)
        harness = h
        return h
    }

    private func sign(_ h: ControllerHarness, file: StaticString = #filePath, line: UInt = #line) {
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }), file: file, line: line)
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3), file: file, line: line)
    }

    // MARK: - Reason

    func testDocumentsSignedInTheAppCarryTheReasonFromPreferences() throws {
        let h = make()
        XCTAssertEqual(h.controller.signatureReason, .standard)
        let saves = h.settings.saves
        h.controller.setSignatureReason(.standard)
        XCTAssertEqual(h.settings.saves, saves, "the same reason is not saved again")
        var notified = 0
        let observer = h.controller.observe { notified += 1 }
        defer { h.controller.unobserve(observer) }
        h.controller.setSignatureReason(.custom("Pentru conformitate"))
        XCTAssertEqual(h.settings.value.signatureReason, "custom:Pentru conformitate")
        XCTAssertEqual(h.controller.signatureReason, .custom("Pentru conformitate"))
        XCTAssertGreaterThan(notified, 0)

        h.controller.addFiles([try Fixtures.pdf(in: folder).path, try Fixtures.file(in: folder, name: "note.txt").path])
        sign(h)
        XCTAssertEqual(h.signer.signed.count, 2)
        XCTAssertEqual(h.signer.reasons, [.custom("Pentru conformitate"), .custom("Pentru conformitate")],
                       "the reason is taken once, when the batch starts")
    }

    func testAStoredReasonIsUsedAfterARestart() throws {
        var settings = TestSettings.defaults
        settings.signatureReason = "endorsed"
        let h = make(settings: settings)
        XCTAssertEqual(h.controller.signatureReason, .endorsed)
        h.controller.addFiles([try Fixtures.pdf(in: folder).path])
        sign(h)
        XCTAssertEqual(h.signer.reasons, [.endorsed])
    }

    // MARK: - The stamp's look

    func testASavedStampLeavesItsLookForTheNextOne() {
        let h = make()
        XCTAssertEqual(h.controller.stampMemory.look, StampLook())
        XCTAssertNil(h.controller.stampMemory.picture)

        let stamp = PDFStampPlacement(page: 2, reason: .approved, emblem: .svg(Fixtures.svg), showsAppName: false)
        h.controller.stampMemory.remember(stamp)
        XCTAssertEqual(h.settings.value.signatureReason, "approved", "the stamp's reason is the app's reason from now on")
        XCTAssertEqual(h.settings.value.stampPicture, "svg")
        XCTAssertFalse(h.settings.value.stampShowsAppName)
        XCTAssertEqual(h.pictures.load(), Fixtures.svg)
        let next = h.controller.stampMemory
        XCTAssertEqual(next.look.reason, .approved)
        XCTAssertEqual(next.look.emblem, .svg(Fixtures.svg))
        XCTAssertFalse(next.look.showsAppName)
        XCTAssertEqual(next.picture, Fixtures.svg)
        var fresh = PDFStampPlacement()
        next.look.apply(to: &fresh)
        XCTAssertEqual(fresh.page, 0, "the place and the pages are the document's, never remembered")
        XCTAssertEqual(fresh.reason, .approved)

        // Another picture: the file stays at hand for the next "SVG file". A website's stamp names no reason.
        h.controller.rememberStamp(PDFStampPlacement(emblem: .none))
        XCTAssertEqual(h.settings.value.stampPicture, "none")
        XCTAssertEqual(h.settings.value.signatureReason, "approved")
        XCTAssertTrue(h.settings.value.stampShowsAppName)
        XCTAssertEqual(h.controller.stampMemory.look.emblem, PDFStampEmblem.none)
        XCTAssertEqual(h.controller.stampMemory.picture, Fixtures.svg)
    }

    // MARK: - A PDF that cannot be signed

    func testAProtectedPDFSaysWhyOnItsRowAndTheBatchGoesOn() throws {
        let h = make()
        h.signer.failures["locked.pdf"] = CardError.signFailed(PDFSigningFailure.encrypted)
        h.signer.failures["broken.pdf"] = CardError.signFailed(PDFSigningFailure.damaged)
        h.signer.failures["logo.pdf"] = CardError.signFailed(PDFSigningFailure.emblem)
        h.signer.failures["other.pdf"] = CardError.signFailed("The signature stamp must fit inside the page")
        let names = ["locked.pdf", "broken.pdf", "logo.pdf", "other.pdf", "contract.pdf"]
        h.controller.addFiles(try names.map { try Fixtures.pdf(in: folder, name: $0).path })
        sign(h)
        XCTAssertEqual(h.signer.signed.count, 5, "one document's failure never stops the others")
        XCTAssertEqual(h.controller.lastSigned.map(\.lastPathComponent), ["contract-semnat.pdf"])
        let errors = Dictionary(uniqueKeysWithValues: h.controller.signItems.map { ($0.url.lastPathComponent, $0.error ?? "") })
        XCTAssertEqual(errors["locked.pdf"], L10n.text(.error_pdf_encrypted) + ". " + L10n.text(.error_pdf_encrypted_recovery))
        XCTAssertEqual(errors["broken.pdf"], L10n.text(.error_pdf_damaged) + ". " + L10n.text(.error_pdf_damaged_recovery))
        XCTAssertEqual(errors["logo.pdf"], L10n.text(.error_stamp_picture) + ". " + L10n.text(.error_stamp_picture_recovery))
        XCTAssertEqual(errors["other.pdf"], L10n.text(.error_sign_failed))
        for text in errors.values {
            XCTAssertFalse(text.contains(PDFSigningFailure.encrypted))
            XCTAssertFalse(text.contains(PDFSigningFailure.damaged))
            XCTAssertFalse(text.contains(PDFSigningFailure.emblem))
        }
    }

    func testAnErrorShownToThePersonIsLoggedAsItsCodeWithoutTheFileName() throws {
        let h = make()
        h.controller.setDiagnosticLogEnabled(true)
        h.signer.failures["Popescu Ion contract.pdf"] = CardError.signFailed(PDFSigningFailure.encrypted)
        h.signer.failures["second.pdf"] = CardError.wrongPIN(remaining: 2)
        h.controller.addFiles([try Fixtures.pdf(in: folder, name: "Popescu Ion contract.pdf").path,
                               try Fixtures.pdf(in: folder, name: "second.pdf").path])
        sign(h)
        let text = try String(contentsOf: h.diagnostics.file, encoding: .utf8)
        let lines = text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3, "the start line and one line per error shown")
        XCTAssertTrue(lines[1].contains("ui.error") && lines[1].contains("pdf.encrypted"), lines[1])
        XCTAssertTrue(lines[2].contains("ui.error") && lines[2].contains("card.wrong-pin.2"), lines[2])
        for word in ["Popescu", "contract", "1234", "POPESCU", folder.lastPathComponent, PDFSigningFailure.encrypted] {
            XCTAssertFalse(text.contains(word), "the log holds codes, never \(word)")
        }
        // Off: an error is shown as before and nothing is written.
        h.controller.setDiagnosticLogEnabled(false)
        h.controller.retry(h.controller.signItems[0].id)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        h.pinRequests[1].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(try String(contentsOf: h.diagnostics.file, encoding: .utf8), text)
    }

    // MARK: - Diagnostic log

    func testTheLogIsOffUntilTurnedOnAndStopsWhenTurnedOff() throws {
        let h = make()
        XCTAssertFalse(h.diagnosticLog.isEnabled)
        XCTAssertFalse(h.controller.diagnosticLogHasContent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.diagnostics.file.path), "nothing is written while it is off")
        XCTAssertFalse(h.controller.saveDiagnosticLog(to: folder.appendingPathComponent("nothing.jsonl")))

        h.controller.setDiagnosticLogEnabled(true)
        XCTAssertTrue(h.diagnosticLog.isEnabled)
        XCTAssertTrue(h.settings.value.diagnosticLogEnabled)
        XCTAssertTrue(h.controller.diagnosticLogHasContent)
        var text = try String(contentsOf: h.diagnostics.file, encoding: .utf8)
        XCTAssertEqual(text.split(separator: "\n").count, 1)
        XCTAssertTrue(text.contains("log.start"))
        XCTAssertTrue(text.contains("eSemnBun"))
        XCTAssertTrue(text.contains(AppDiagnostics.platform))
        XCTAssertTrue(text.contains("\"en\""))
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: h.diagnostics.file.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o077, 0, "the log is the person's own file")

        // A copy to send; never over the log itself.
        let copy = folder.appendingPathComponent("copy.jsonl")
        XCTAssertTrue(h.controller.saveDiagnosticLog(to: copy))
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: h.diagnostics.file))
        XCTAssertFalse(h.controller.saveDiagnosticLog(to: h.diagnostics.file))
        let blocker = try Fixtures.file(in: folder, name: "not-a-folder")
        XCTAssertFalse(h.controller.saveDiagnosticLog(to: blocker.appendingPathComponent("copy.jsonl")))

        // Deleting while it is on starts a new file.
        h.diagnosticLog.record("test.event", ["count": .int(3)])
        XCTAssertEqual(try String(contentsOf: h.diagnostics.file, encoding: .utf8).split(separator: "\n").count, 2)
        h.controller.deleteDiagnosticLog()
        XCTAssertTrue(h.diagnosticLog.isEnabled)
        text = try String(contentsOf: h.diagnostics.file, encoding: .utf8)
        XCTAssertEqual(text.split(separator: "\n").count, 1)
        XCTAssertFalse(text.contains("test.event"))

        // Off: the file stays for the person to save, and nothing more is written.
        h.controller.setDiagnosticLogEnabled(false)
        XCTAssertFalse(h.diagnosticLog.isEnabled)
        XCTAssertFalse(h.settings.value.diagnosticLogEnabled)
        XCTAssertTrue(h.controller.diagnosticLogHasContent)
        h.diagnosticLog.record("test.event", ["count": .int(4)])
        XCTAssertEqual(try String(contentsOf: h.diagnostics.file, encoding: .utf8), text)
        h.controller.deleteDiagnosticLog()
        XCTAssertFalse(h.controller.diagnosticLogHasContent)
        XCTAssertFalse(h.diagnosticLog.isEnabled, "deleting a log that is off does not turn it on")
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.diagnostics.file.path))
    }

    func testALogLeftOnContinuesAtLaunchAndStopsWhenTheAppQuits() throws {
        var settings = TestSettings.defaults
        settings.diagnosticLogEnabled = true
        settings.language = "ru"
        let file = folder.appendingPathComponent("kept/esemnbun-diagnostics.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"e\":\"earlier\"}\n".utf8).write(to: file)
        let h = make(settings: settings, diagnosticsFile: file)
        XCTAssertTrue(h.diagnosticLog.isEnabled)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("{\"e\":\"earlier\"}\n"), "the file is continued, not replaced")
        XCTAssertEqual(text.split(separator: "\n").count, 2)
        XCTAssertTrue(text.contains("\"ru\""), "the app's own language, not the system's")
        h.controller.shutdown()
        XCTAssertFalse(h.diagnosticLog.isEnabled)
        harness = nil
    }

    func testALogThatCannotBeWrittenStaysOff() throws {
        let blocker = try Fixtures.file(in: folder, name: "not-a-folder")
        let h = make(diagnosticsFile: blocker.appendingPathComponent("log/esemnbun-diagnostics.jsonl"))
        h.controller.setDiagnosticLogEnabled(true)
        XCTAssertFalse(h.diagnosticLog.isEnabled)
        XCTAssertFalse(h.settings.value.diagnosticLogEnabled, "the switch goes back: the app does not say it records when it cannot")
        XCTAssertFalse(h.controller.diagnosticLogHasContent)
    }

    func testThePreviewNeverWritesTheRealLog() throws {
        let demo = AppDiagnostics.demo()
        XCTAssertNotEqual(demo.file, Store.diagnosticLogURL)
        XCTAssertFalse(demo.file.path.hasPrefix(Store.diagnosticLogURL.deletingLastPathComponent().path))
        XCTAssertTrue(demo.start(language: "ro"))
        XCTAssertFalse(DiagnosticLog.shared.isEnabled, "the core's own log is not the preview's")
        XCTAssertTrue(demo.hasContent)
        demo.delete(restart: nil)
        XCTAssertFalse(demo.isRunning)
        XCTAssertFalse(demo.hasContent)
    }

    // MARK: - Device report

    func testTheDeviceReportStartsWithTheAppLineAndOnlyReads() throws {
        let token = ScriptedToken()
        let asked = Locked<[String?]>([])
        let h = make(transport: { reader in asked.value.append(reader); return token })
        var reports: [String?] = []
        h.controller.readDeviceReport { reports.append($0) }
        XCTAssertTrue(reports.isEmpty, "the device is read off the main thread")
        XCTAssertTrue(h.settle(until: { !reports.isEmpty }, timeout: 5))
        let report = try XCTUnwrap(reports.first ?? nil)
        let lines = report.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, AppDiagnostics.appLine)
        XCTAssertEqual(lines.dropFirst().first, "reader Scripted-token")
        XCTAssertTrue(lines.contains { $0.hasPrefix("eSemnBun device probe ") })
        XCTAssertEqual(asked.value, [h.controller.selectedCard?.reader], "the reader of the card chosen in the app")
        XCTAssertNotNil(h.controller.selectedCard?.reader)
        XCTAssertFalse(token.sent.isEmpty)
        XCTAssertTrue(token.sent.allSatisfy(DeviceProbe.allows), "nothing that verifies, authenticates, signs or writes")
        XCTAssertEqual(token.disconnects, 1)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertFalse(h.diagnosticLog.isEnabled, "reading a device does not turn the log on")
    }

    func testNoDeviceGivesNoReportAndThePreviewReadsNone() throws {
        let h = make()
        var reports: [String?] = []
        h.controller.readDeviceReport { reports.append($0) }
        XCTAssertTrue(h.settle(until: { !reports.isEmpty }, timeout: 5))
        XCTAssertEqual(reports.count, 1)
        XCTAssertNil(reports[0])

        let token = ScriptedToken()
        let demo = AppController(service: SigningService(), vault: FakeVault(), monitor: FakeMonitor(),
                                 transportFactory: { _ in token }, settingsStore: TestSettings(),
                                 bridge: FakeBridge(), demo: DemoMode("1"))
        demo.start()
        defer { demo.shutdown() }
        var answers: [String?] = []
        demo.readDeviceReport { answers.append($0) }
        GTKTest.pump(0.3)
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0])
        XCTAssertTrue(token.sent.isEmpty, "the preview sends nothing to a device")
        demo.setDiagnosticLogEnabled(true)
        XCTAssertFalse(DiagnosticLog.shared.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Store.diagnosticLogURL.path))
        demo.deleteDiagnosticLog()
        demo.setDiagnosticLogEnabled(false)
    }
}
