import SwiftUI
import MoldSignKit

/// One inserted card. `generation` comes from the reader monitor: a new value means a (re)inserted card.
struct CardSlot: Identifiable, Equatable {
    let reader: String
    let generation: Int
    var certificate: SigningService.CertificateSummary?
    /// Eligible identities on this physical token, scoped to this insertion.
    var tokenCertificates: [SigningService.CertificateSummary] = []
    var isToken: Bool { !tokenCertificates.isEmpty || certificate?.isUSBToken == true }
    var isSafeNet: Bool {
        guard let summary = certificate ?? tokenCertificates.first else { return false }
        return summary.isIDPrime || summary.isSafeNetClient
    }
    var isCryptoMate: Bool { (certificate ?? tokenCertificates.first)?.isCryptoMateClient == true }
    var needsCertificateChoice: Bool { tokenCertificates.count > 1 && certificate == nil }
    var problemText: PresentationText?
    var problem: String? { problemText?.text }
    var id: String { reader }

    mutating func setCertificates(_ values: [SigningService.CertificateSummary]) throws {
        // One insertion can have several keys and PIN references, but only one card family.
        guard let first = values.first, values.count == 1 || first.isUSBToken,
              [first.isIDPrime, first.isEPass2003, first.isSafeNetClient, first.isCryptoMateClient].filter({ $0 }).count <= 1,
              !first.isUSBToken || first.tokenPIN != nil,
              values.allSatisfy({ $0.isIDPrime == first.isIDPrime && $0.isEPass2003 == first.isEPass2003 &&
                  $0.isSafeNetClient == first.isSafeNetClient && $0.isCryptoMateClient == first.isCryptoMateClient &&
                  (!$0.usesSignaturePIN || $0.isIDPrime) }),
              Set(values.map(\.der)).count == values.count else { throw CardError.cardNotResponding }
        tokenCertificates = first.isUSBToken ? values : []
        certificate = values.count == 1 ? first : nil
        problemText = nil
    }

    /// A portal can explicitly request a different token identity than the one chosen for local files.
    func browserToken(_ request: BridgeRequest) -> SigningService.CertificateSummary? {
        guard request.isUSBToken, request.tokenReader == reader, problemText == nil,
              let der = request.tokenCertificateDER, let fingerprint = request.certificateSHA1 else { return nil }
        return tokenCertificates.first {
            request.matchesToken($0) && $0.der == der && $0.sha1Hex == fingerprint && $0.isCurrentlyValid
        }
    }
}

extension BridgeRequest {
    func matchesToken(_ certificate: SigningService.CertificateSummary) -> Bool {
        isUSBToken && isEPass2003 == certificate.isEPass2003 && isIDPrime == certificate.isIDPrime &&
            isSafeNetClient == certificate.isSafeNetClient && isCryptoMateClient == certificate.isCryptoMateClient &&
            usesSignaturePIN == certificate.usesSignaturePIN
    }
}

extension SigningService.CertificateSummary {
    var requiresPINPerSignature: Bool { usesSignaturePIN || isSafeNetClient || isCryptoMateClient }

    var tokenPIN: USBTokenPIN? {
        #if os(macOS) && !APP_STORE
        if isCryptoMateClient { return .cryptoMateClient }
        #endif
        #if os(macOS)
        if isSafeNetClient { return .safeNetClient }
        #endif
        if isIDPrime { return usesSignaturePIN ? .safeNetSignature : .safeNetUser }
        return isEPass2003 ? .ePass2003 : nil
    }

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
        guard isUSBToken else { return holder }
        return [holder, organizationName, signingExpiry, signingFingerprint].compactMap { $0 }.joined(separator: " · ")
    }
}
