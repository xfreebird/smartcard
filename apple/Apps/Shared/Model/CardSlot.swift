import SwiftUI
import MoldSignKit

/// One inserted card. `generation` comes from the reader monitor: a new value means a (re)inserted card.
struct CardSlot: Identifiable, Equatable {
    let reader: String
    let generation: Int
    var certificate: SigningService.CertificateSummary?
    /// Eligible identities on this physical token, scoped to this insertion.
    var tokenCertificates: [SigningService.CertificateSummary] = []
    var isToken: Bool { !tokenCertificates.isEmpty || certificate?.isEPass2003 == true }
    var needsCertificateChoice: Bool { tokenCertificates.count > 1 && certificate == nil }
    var tokenAccessibilityLabel: String {
        var parts = [TokenFamily.ePass2003.displayName, reader]
        if let certificate {
            parts += [certificate.signingLabel, certificate.issuerName]
        } else {
            parts.append(L10n.text(.token_choose_certificate))
        }
        return parts.joined(separator: ", ")
    }

    var problemText: PresentationText?
    var problem: String? { problemText?.text }
    var id: String { reader }

    mutating func setCertificates(_ values: [SigningService.CertificateSummary]) throws {
        guard !values.isEmpty, values.count == 1 || values.allSatisfy(\.isEPass2003),
              Set(values.map(\.der)).count == values.count else { throw CardError.cardNotResponding }
        tokenCertificates = values.filter(\.isEPass2003)
        certificate = values.count == 1 ? values[0] : nil
        problemText = nil
    }

    /// A portal can explicitly request a different token identity than the one chosen for local files.
    func browserToken(_ request: BridgeRequest) -> SigningService.CertificateSummary? {
        guard request.isEPass2003, request.tokenReader == reader, problemText == nil,
              let der = request.tokenCertificateDER, let fingerprint = request.certificateSHA1 else { return nil }
        return tokenCertificates.first { $0.der == der && $0.sha1Hex == fingerprint && $0.isCurrentlyValid }
    }
}

extension SigningService.CertificateSummary {
    /// Display only. Signing always uses the complete certificate, never the abbreviated hash.
    var signingFingerprint: String {
        "SHA-256 \(der.sha256().hexString.prefix(16).uppercased())"
    }

    var signingExpiryDate: String {
        notAfter?.formatted(date: .numeric, time: .omitted) ?? "—"
    }

    var signingExpiry: String {
        "\(L10n.text(.cert_label_valid_until)) \(signingExpiryDate)"
    }

    var signingLabel: String {
        guard isEPass2003 else { return holder }
        return "\(holder) · \(signingExpiry) · \(signingFingerprint)"
    }
}
