import XCTest
@testable import MoldSignKit
@testable import VerificationPolicies

@MainActor
final class ExistingSignaturesModelTests: XCTestCase {
    func testReadsOnlyNewDocumentsAndForgetsRemovedOnes() async {
        let verifier = RecordingVerifier()
        let model = ExistingSignaturesModel()
        let first = (id: UUID(), url: URL(fileURLWithPath: "/first.pdf"))
        let second = (id: UUID(), url: URL(fileURLWithPath: "/second.pdf"))
        await model.update([first], using: verifier).value
        await model.update([first, second], using: verifier).value
        XCTAssertEqual(Set(model.reports.keys), [first.id, second.id])
        await model.update([second], using: verifier).value
        XCTAssertEqual(Set(model.reports.keys), [second.id])
        let reads = await verifier.reads
        XCTAssertEqual(reads, [first.url, second.url])
    }

    func testAnUnreadableDocumentIsNotReportedAsUnsigned() async {
        let model = ExistingSignaturesModel()
        let missing = (id: UUID(), url: URL(fileURLWithPath: "/unreadable.pdf"))
        let unsigned = (id: UUID(), url: URL(fileURLWithPath: "/unsigned.pdf"))
        await model.update([missing, unsigned], using: RecordingVerifier(failing: missing.url)).value
        XCTAssertNil(model.reports[missing.id])
        XCTAssertEqual(model.reports[unsigned.id]?.count, 0)
    }

    func testAReplacedQueueCannotPublishLateResults() async {
        let model = ExistingSignaturesModel()
        let removed = (id: UUID(), url: URL(fileURLWithPath: "/removed.pdf"))
        let late = model.update([removed], using: RecordingVerifier())
        await model.update([], using: RecordingVerifier()).value
        await late.value
        XCTAssertTrue(model.reports.isEmpty)
    }

    func testReplacingAFileWithTheSameQueueIdentityInvalidatesItsPreview() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("first".utf8).write(to: url)
        let document = (id: UUID(), url: url)
        let verifier = RecordingVerifier()
        let model = ExistingSignaturesModel()
        await model.update([document], using: verifier).value
        try Data("replacement with another size".utf8).write(to: url, options: .atomic)
        await model.update([document], using: verifier).value
        let reads = await verifier.reads
        XCTAssertEqual(reads, [url, url])
    }

    func testOnlyATrustedSignatureIsKeptApartFromWhatWasAddedAfterIt() {
        var report = Validator.Report(kind: "PAdES", name: "Signature1", signer: "Test Semnatar",
                                      contentIntact: false, signatureValid: true, chainTrusted: true,
                                      signingTime: "-", timestampTime: nil, level: "PAdES-B-B")
        XCTAssertEqual(report.listStatus, .other, "changed content is not an addition")
        report.unsignedAddition = .validationData
        XCTAssertEqual(report.listStatus, .extended)
        report.unsignedAddition = .other
        XCTAssertEqual(report.listStatus, .extended)
        report.chainTrusted = false
        XCTAssertEqual(report.listStatus, .other)
        report.chainTrusted = true
        report.signatureValid = false
        XCTAssertEqual(report.listStatus, .other)
    }

    func testSignerLabelNamesTheCompanyWithoutItsIDNO() {
        var report = Validator.Report(kind: "PAdES", name: "Signature1", signer: "Test Semnatar",
                                      contentIntact: true, signatureValid: true, chainTrusted: true,
                                      signingTime: "-", timestampTime: nil, level: "PAdES-B-B")
        XCTAssertEqual(report.signerLabel, "Test Semnatar")
        report.certificateDetails["Subject · Organization"] = "\"EXEMPLU\" S.R.L. 1234567890123"
        XCTAssertEqual(report.signerLabel, "Test Semnatar · \"EXEMPLU\" S.R.L.")
        report.signer = "?"
        XCTAssertNil(report.signerLabel)
    }
}

private actor RecordingVerifier: DocumentVerifying {
    private(set) var reads: [URL] = []
    private let failing: URL?
    init(failing: URL? = nil) { self.failing = failing }
    func verify(_ url: URL) async -> [Validator.Report] { (try? await inspect(url)) ?? [] }
    func inspect(_ url: URL) async throws -> [Validator.Report] {
        reads.append(url)
        if url == failing { throw CocoaError(.fileReadNoPermission) }
        return []
    }
}
