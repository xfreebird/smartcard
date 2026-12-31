#if MOLDSIGN_DEMO
import Foundation

/// Explicit debug-only UI states. No scenario performs signing, network requests or PIN verification.
enum DemoScenario: String, CaseIterable {
    case documents
    case signing
    case pin
    case pinError = "pin-error"
    case success
    case signingError = "signing-error"
    case verifyChecking = "verify-checking"
    case verifyValid = "verify-valid"
    case verifyInvalid = "verify-invalid"
    case verifyUnknown = "verify-unknown"
    case verifyUnsigned = "verify-unsigned"
    case activity
    case settings

    static var current: DemoScenario? {
        guard let value = ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] else { return nil }
        guard let scenario = Self(rawValue: value) else {
            fatalError("Unknown debug scenario; refusing to fall back to hardware mode")
        }
        return scenario
    }

    var page: String {
        if rawValue.hasPrefix("verify-") { return "verify" }
        return self == .activity ? "activity" : "sign"
    }

    /// `MSIGN_DEMO_SIGNERS=1`: what a queued PDF shows about the people who signed it before.
    static var earlierSignatures: [SignatureReport] {
        [("RUSU ANA", 11, false, ""), ("MUNTEANU ION", 12, true, "EXEMPLU S.R.L."), ("CEBAN OLGA", 13, true, "")].map { signer, day, trusted, company in
            var report = SignatureReport()
            report.kind = "PAdES"
            report.signer = signer
            report.contentIntact = true
            report.signatureValid = true
            report.chainTrusted = trusted
            report.signingTime = "2026-11-\(day)T08:15:00Z"
            report.level = "PAdES-B-T"
            report.certificateDetails = ["Subject · Organization": company]
            return report
        }
    }

    func report() -> SignatureReport {
        var report = SignatureReport()
        report.kind = "PAdES"
        report.name = DemoMode.screenshotCapture ? "Signature1" : "DemoSignature1"
        report.signer = DemoMode.screenshotCapture ? "POPESCU ION" : "POPESCU ION · DEMO"
        report.contentIntact = self != .verifyInvalid
        report.signatureValid = true
        report.chainTrusted = self != .verifyUnknown
        report.signingTime = "2026-10-30T12:00:00Z"
        report.timestampTime = "2026-10-30T12:00:02Z"
        report.level = "PAdES-B-T"
        report.summary = DemoMode.screenshotCapture ? "" : L10n.text(.ui_demo_data_cryptographic_verification_was_not_performed)
        if DemoMode.screenshotCapture {
            report.certificateDetails = [
                "Subject · Name": "POPESCU ION", "Issuer · Name": "MDQSign",
                "Serial number": "2001", "Public key": "EC P-256",
                "Valid from": "25.10.2026", "Valid until": "13.03.2030",
            ]
        }
        return report
    }
}

#endif
