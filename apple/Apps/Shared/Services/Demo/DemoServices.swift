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

    /// Fictional tokens. Their "certificates" are plain labels, so nothing can be signed or verified with them.
    static func tokens() -> [CardSlot] {
        let expiry = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2028, month: 11, day: 14, hour: 12))
        func token(_ reader: String, _ holder: String, _ organization: String?, epass: Bool) -> CardSlot {
            let label = Data("DEMO \(reader)".utf8)
            let certificate = SigningService.CertificateSummary(
                der: label, holder: holder, subjectDN: "CN=\(holder),C=MD", issuer: "CN=DEMO ONLY,C=MD", issuerName: "DEMO ONLY",
                serialDecimal: "1298074214877499210738125554536950", sha1Hex: String(label.sha256().hexString.lowercased().prefix(40)),
                notAfter: expiry, organization: organization, isEPass2003: epass, isIDPrime: !epass)
            return CardSlot(reader: reader, generation: 1, certificate: certificate, tokenCertificates: [certificate])
        }
        return [token("Feitian ePass2003", "Popescu Ion", nil, epass: true),
                token("SafeNet eToken 5110", "Rusu Ana", "Exemplu SRL", epass: false)]
    }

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
        // MSIGN_DEMO_CEI=1 makes the last fictional card a Romanian CEI, so its screens can be seen without one.
        var romanian: Int?
        #if DEBUG
        if ProcessInfo.processInfo.environment["MSIGN_DEMO_CEI"] == "1" { romanian = max(0, count) - 1 }
        #endif
        return (0..<max(0, count)).map { index in
            let reader = index == 0 ? "bit4id miniLector POCKET EVO" : "bit4id miniLector POCKET EVO 0\(index)"
            if index == romanian {
                let certificate = SigningService.CertificateSummary(
                    der: Data("DEMO CEI".utf8), holder: "Ionescu Maria", subjectDN: "CN=Ionescu Maria,C=RO",
                    issuer: "CN=DEMO ONLY,C=RO", issuerName: "DEMO ONLY", serialDecimal: "7300158894201",
                    sha1Hex: String(format: "ce%038x", index + 1), notAfter: expiry, country: .romania)
                return CardSlot(reader: reader, generation: 1, certificate: certificate)
            }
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
