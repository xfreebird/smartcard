import CAdwaita
import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// Who already signed a queued PDF: which rows are shown, "you", and the place of the block.
final class ExistingSignaturesTests: GnomeTestCase {
    private var harness: ControllerHarness!
    private var main: MainWindow?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try GTKTest.require()
        L10n.language = "en"
    }

    override func tearDown() {
        harness?.controller.shutdown()
        if let main { GTKTest.dismissDialogs(main.window); GTKTest.close(main.window) }
        main = nil
        harness = nil
        L10n.language = nil
        super.tearDown()
    }

    private func report(_ signer: String, valid: Bool = true, trusted: Bool = true, day: Int = 11,
                        details: [String: String] = [:]) -> SignatureReport {
        var report = Fixtures.report(valid: valid, intact: valid, trusted: trusted)
        report.signer = signer
        report.signingTime = "2026-11-\(day)T08:15:00Z"
        report.timestampTime = nil
        report.certificateDetails = details
        return report
    }

    /// A throwaway self-signed certificate of "TEST HOLDER" with the fictional number 2000000000000.
    private static let numberedCertificate = """
        MIIBqzCCAVCgAwIBAgIUGNIFAdyy9POpnZyDcmEWuWzZGogwCgYIKoZIzj0EAwIwOzELMAkGA1UEBhMCTUQxFDASBgNVBAMMC1RFU1QgSE9MRE\
        VSMRYwFAYDVQQFEw0yMDAwMDAwMDAwMDAwMB4XDTI2MTIzMDA4MDk1MloXDTM2MTIyNzA4MDk1MlowOzELMAkGA1UEBhMCTUQxFDASBgNVBAMM\
        C1RFU1QgSE9MREVSMRYwFAYDVQQFEw0yMDAwMDAwMDAwMDAwMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEIJVwTdNlIx8zQJ4uBEFbcjsMGp\
        3bTi35LiKFRlPzFm2Vz3WEoT80IS8kNnGjJqSCTYmfKitHNRvppTIKEZYaN6MyMDAwHQYDVR0OBBYEFFvHy0HhHd4N4I0mOQr1caeyh6SPMA8G\
        A1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDSQAwRgIhAOKJZAgAhv+hwIm/WcR3zyv8RZxH64eZWkpblMA1XC+YAiEAg23SwSttGB05TQFBwk\
        anYpoA9x1oDO72eMdBFiUyh1Q=
        """

    func testEverySignatureWithAProblemAndTheNewestAreShownInDocumentOrder() {
        let good = report("A"), bad = report("B", valid: false), unknown = report("C", trusted: false)
        XCTAssertEqual(ExistingSigner.visible([], all: false), [])
        XCTAssertEqual(ExistingSigner.visible([good, bad, good], all: false), [0, 1, 2])
        XCTAssertEqual(ExistingSigner.visible([good, good, good, good, good], all: false), [2, 3, 4])
        XCTAssertEqual(ExistingSigner.visible([bad, good, good, good, good], all: false), [0, 3, 4])
        XCTAssertEqual(ExistingSigner.visible([bad, unknown, bad, good, unknown], all: false), [0, 1, 2, 4],
                       "A problem is never hidden")
        XCTAssertEqual(ExistingSigner.visible([bad, good, good, good, good], all: true), [0, 1, 2, 3, 4])
    }

    func testYouIsAPersonalNumberOrTheExactCertificateAndNeverAName() throws {
        let certificate = Fixtures.certificate("POPESCU ION")
        let hash = certificate.der.sha256().hexString
        let same = ["SHA-256 fingerprint": hash.uppercased()]
        XCTAssertTrue(ExistingSigner.includes(certificate, in: [report("X"), report("POPESCU ION", details: same)]))
        XCTAssertFalse(ExistingSigner.includes(certificate, in: [report("POPESCU ION")]), "Not by name")
        XCTAssertFalse(ExistingSigner.includes(certificate, in: [report("POPESCU ION", valid: false, details: same)]))
        XCTAssertFalse(ExistingSigner.includes(certificate, in: [report("POPESCU ION", trusted: false, details: same)]))
        var extended = report("X", details: same)
        extended.contentIntact = false
        XCTAssertFalse(ExistingSigner.includes(certificate, in: [extended]))
        extended.extendedAfterSigning = true
        XCTAssertTrue(ExistingSigner.includes(certificate, in: [extended]))
        XCTAssertFalse(ExistingSigner.includes(nil, in: [report("POPESCU ION", details: same)]))
        // Another certificate of the same person.
        let der = try XCTUnwrap(Data(base64Encoded: Self.numberedCertificate))
        let demo = SigningService.CertificateSummary(der: der)
        let number = try XCTUnwrap(demo.subjectSerialNumber)
        XCTAssertEqual(number, "2000000000000")
        XCTAssertTrue(ExistingSigner.includes(demo, in: [report("Y", details: ["Subject · Personal identifier": number])]))
        XCTAssertFalse(ExistingSigner.includes(demo, in: [report("Y", details: ["Subject · Personal identifier": "2000000000009"])]))
    }

    func testTheBlockFollowsTheNewSignaturesChoicesAndOpensTheDetails() throws {
        let h = ControllerHarness(cards: 1)
        harness = h
        let window = MainWindow(app: GTKTest.application, controller: h.controller)
        main = window
        let you = ["SHA-256 fingerprint": try XCTUnwrap(h.controller.certificate).der.sha256().hexString]
        let company = ["Subject · Organization": "EXEMPLU S.R.L. 1000000000000"]
        let reports = [report("RUSU ANA", trusted: false), report("MUNTEANU ION", day: 12), report("CEBAN OLGA", day: 13),
                       report("LUNGU VICTOR", day: 14, details: company), report("POPESCU ION", day: 15, details: you)]
        window.signPage.inspectSignatures = { _ in reports }
        window.present()
        if ProcessInfo.processInfo.environment["MSIGN_UI_EVIDENCE_LANGUAGE"] == "ro" { L10n.language = "ro" }
        h.controller.addFiles([try Fixtures.pdf(in: TestEnvironment.directory(), name: "contract.pdf").path])
        let page = window.signPage.root
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(page, text: L10n.text(.file_signatures_existing)) }))
        let texts = GTKTest.texts(page)
        let format = try XCTUnwrap(texts.firstIndex(of: SignFormat.padesT.label))
        XCTAssertGreaterThan(try XCTUnwrap(texts.firstIndex(of: L10n.text(.file_signatures_existing))), format)
        XCTAssertEqual(rows(page).compactMap { row in GTKTest.texts(row).first { !$0.isEmpty } }, ["RUSU ANA", "LUNGU VICTOR", "POPESCU ION"])
        XCTAssertTrue(texts.contains("EXEMPLU S.R.L."), "The company without its number")
        XCTAssertTrue(texts.contains(L10n.text(.ui_cannot_be_confirmed)))
        XCTAssertTrue(texts.contains(L10n.text(.file_signed_by_you)))
        GTKTest.pump(0.3)
        if let row = rows(page).last { GTKTest.scrollIntoView(row) }
        try GTKTest.captureEvidence("existing-signatures")
        GTKTest.click(GTKTest.button(page, labelled: localized(.file_signatures_all, "5")))
        XCTAssertTrue(GTKTest.pump(until: { self.rows(page).count == 5 }))
        XCTAssertTrue(GTKTest.buttons(page, labelled: localized(.file_signatures_all, "5")).isEmpty)
        GTKTest.click(rows(page)[3])
        GTKTest.pump(0.5)
        let details = try XCTUnwrap(GTKTest.visibleDialog(window.window)).widget
        XCTAssertTrue(GTKTest.contains(details, text: "LUNGU VICTOR"))
        XCTAssertFalse(GTKTest.contains(details, text: "POPESCU ION"), "Only the chosen signature")
        try GTKTest.captureEvidence("existing-signature-details")
    }

    private func rows(_ page: Widget) -> [Widget] {
        GTKTest.widgets(page, ofType: gtk_button_get_type()).filter { gtk_widget_has_css_class($0, "existing-signature") != 0 }
    }
}
