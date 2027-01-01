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

    func acceptsSigningPIN(_ pin: String) -> Bool {
        if let tokenPIN { return tokenPIN.accepts(pin) }
        if country == .romania { return !isUSBToken && RomanianCEIProfile.PINRole.signing.accepts(pin) }
        return !isUSBToken && (4...8).contains(pin.utf8.count) && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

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

    /// The whole certificate hash in groups a person can compare; it wraps between groups.
    var fullFingerprint: String {
        let digest = Array(der.sha256().hexString.uppercased())
        return "SHA-256 " + stride(from: 0, to: digest.count, by: 8)
            .map { String(digest[$0..<min($0 + 8, digest.count)]) }.joined(separator: " ")
    }

    /// Display only. Signing always uses the complete certificate, never the abbreviated hash.
    var signingFingerprint: String {
        "SHA-256 \(der.sha256().hexString.prefix(16).uppercased())"
    }

    var signingExpiryDate: String {
        IdentityCardContent.certificateExpiryDate(notAfter)
    }

    var signingExpiry: String {
        "\(L10n.text(.cert_label_valid_until)) \(signingExpiryDate)"
    }

    var signingLabel: String {
        guard isUSBToken else { return holder }
        return [holder, organizationName, signingExpiry, signingFingerprint].compactMap { $0 }.joined(separator: " · ")
    }
}

extension SavedTokenIdentityStore.Entry {
    init?(_ certificate: SigningService.CertificateSummary, mpass: Bool, verified: Bool) {
        guard !certificate.der.isEmpty, [certificate.isIDPrime, certificate.isEPass2003,
            certificate.isSafeNetClient, certificate.isCryptoMateClient].filter({ $0 }).count == 1,
            !certificate.usesSignaturePIN || certificate.isIDPrime,
            !mpass || (certificate.isIDPrime && !certificate.usesSignaturePIN) else { return nil }
        let family: Family
        if mpass { family = .sacMPass }
        else if certificate.isIDPrime { family = .idPrime }
        else if certificate.isEPass2003 { family = .ePass2003 }
        else { family = certificate.isSafeNetClient ? .safeNetClient : .cryptoMateClient }
        self.init(certificateDER: certificate.der, family: family, signaturePIN: certificate.usesSignaturePIN,
                  verified: verified)
    }

    var certificate: SigningService.CertificateSummary {
        .init(der: certificateDER, isEPass2003: family == .ePass2003, isIDPrime: family == .idPrime || family == .sacMPass,
              isSafeNetClient: family == .safeNetClient, isCryptoMateClient: family == .cryptoMateClient,
              usesSignaturePIN: signaturePIN)
    }
}

extension SigningService.CertificateSummary {
    /// The same DER may be used by a native driver and several independent desktop providers.
    func pinAccount(mpass: Bool = false) -> String? {
        if !mpass && !isSafeNetClient && !isCryptoMateClient { return savedPINCredentialID }
        #if os(macOS)
        #if APP_STORE
        guard !isCryptoMateClient else { return nil }
        #endif
        return SavedTokenIdentityStore.Entry(self, mpass: mpass, verified: false)?.id
        #else
        return nil
        #endif
    }
}
