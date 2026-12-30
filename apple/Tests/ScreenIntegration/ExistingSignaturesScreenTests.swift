#if DEBUG
import SwiftUI
import XCTest
@testable import MoldSignKit

extension TokenSettingsFixtureTests {
    @MainActor func testExistingSignaturesInADocumentRow() async throws {
        let b = try bench(epass: false)
        func signature(_ name: String, company: String? = nil, trusted: Bool = true, day: Int) -> Validator.Report {
            var report = Validator.Report(kind: "PAdES", name: "Signature\(day)", signer: name, contentIntact: true,
                                          signatureValid: true, chainTrusted: trusted, signingTime: "26111\(day)081500Z",
                                          timestampTime: nil, level: "PAdES-B-T")
            report.certificateDetails["Subject · Organization"] = company
            return report
        }
        let one = [signature("Rusu Ana", day: 1)]
        var own = signature("Munteanu Ion", company: "\"EXEMPLU\" S.R.L. 1234567890123", day: 2)
        own.certificateDetails["SHA-256 fingerprint"] = b.certificate.der.sha256().hexString
        let many = [signature("Rusu Ana", trusted: false, day: 1), own] + (3..<8).map { signature("Popescu Maria \($0)", day: $0) }
        for (name, reports) in [("none", []), ("one", one), ("two", one + [own]), ("many", many)] {
            for dark in [false, true] {
                AppPreferencesStore.defaults.set(dark ? "dark" : "light", forKey: "appTheme")
                try await capture(ExistingSignaturesView(reports: reports, certificate: b.certificate).padding(12),
                                  model: b.model, name: "existing-signatures-\(name)" + (dark ? "-dark" : ""),
                                  size: CGSize(width: 340, height: 420), appearance: dark ? .dark : .light)
            }
        }
    }
}
#endif
