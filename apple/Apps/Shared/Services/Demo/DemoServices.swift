import Foundation
import MoldSignKit

@MainActor
struct DemoServices: DemoServiceProviding {
    let files: any DemoDocumentProviding
    var signer: any DocumentSigning {
        #if DEBUG
        if let scenario = ScenarioDocumentSigner.selected { return ScenarioDocumentSigner(scenario: scenario, files: files) }
        #endif
        return DemoDocumentSigner(files: files)
    }
    var verifier: any DocumentVerifying { DemoDocumentVerifier() }

    init() {
        files = DemoDocumentFiles(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("eSemnBun-demo-\(UUID().uuidString)", isDirectory: true), notice: L10n.text(.demo_output_notice))
    }

    func protectionPreview(scenario: String) -> ProtectionPreview? { ProtectionPreview(scenario: scenario) }

    func cards(count: Int, certificates: [SigningService.CertificateSummary]?) -> [CardSlot] {
        var firstHolder = "Popescu Ion"
        #if DEBUG
        if ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] == "documents-tray-long" {
            firstHolder = "Popescu-Dumitrescu Alexandrina-Margareta Ioana"
        }
        #endif
        let holders = [firstHolder, "Rusu Ana", L10n.text(.ui_mindru_stefan)]
        let expiry = Calendar(identifier: .gregorian).date(from:
            DateComponents(year: 2030, month: 5, day: 29, hour: 12))
        return (0..<max(0, count)).map { index in
            let reader = index == 0 ? "bit4id miniLector POCKET EVO" : "bit4id miniLector POCKET EVO 0\(index)"
            let holder = holders[index % holders.count]
            let sha = String(format: "%02x", Int(UInt8(truncatingIfNeeded: index * 97 + 20)))
                + String(format: "%038x", index + 1)
            let certificate = SigningService.CertificateSummary(
                der: Data(), holder: holder, subjectDN: "CN=\(holder),C=MD",
                issuer: "CN=DEMO ONLY,C=MD", issuerName: "DEMO ONLY", serialDecimal: "129807421487749921073812555453694\(index + 1)",
                sha1Hex: sha, notAfter: expiry)
            return CardSlot(reader: reader, generation: 1,
                            certificate: certificates.flatMap { index < $0.count ? $0[index] : nil } ?? certificate)
        }
    }
}
