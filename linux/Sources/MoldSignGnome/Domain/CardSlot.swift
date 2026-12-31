import Foundation
import MoldSignKit

extension TokenFamily {
    /// Product names on approval surfaces; diagnostics retain the driver's profile name.
    var signingDeviceName: String {
        switch self {
        case .ePass2003: return "ePass2003"
        case .idPrime: return "SafeNet eToken"
        case .safeNetJava, .cryptoMate64: return displayName
        }
    }
}

extension SigningService.CertificateSummary {
    var requiresSingleDocument: Bool { usesSignaturePIN || isSafeNetClient || isCryptoMateClient }

    var tokenFamily: TokenFamily? {
        if isCryptoMateClient { return .cryptoMate64 }
        if isSafeNetClient { return .safeNetJava }
        if isIDPrime { return .idPrime }
        return isEPass2003 ? .ePass2003 : nil
    }
}

/// One inserted card. `generation` comes from the reader monitor: a new value means a (re)inserted card.
struct CardSlot: Equatable {
    let reader: String
    let generation: Int
    var tokenSettingsRevision = 0
    var certificate: SigningService.CertificateSummary?
    var problem: String?
    var hasStoredPIN = false
    var storedPINCredentialIDs: Set<String> = []
    /// A multi-container token has no signing certificate until the owner chooses one.
    var certificateChoices: [SigningService.CertificateSummary] = []
    var needsCertificateChoice: Bool { !certificateChoices.isEmpty && certificate == nil }
    var tokenFamily: TokenFamily? { (certificate ?? certificateChoices.first)?.tokenFamily }
    var isUSBToken: Bool { tokenFamily != nil }
    var availableCertificates: [SigningService.CertificateSummary] {
        certificateChoices.isEmpty ? (certificate.map { [$0] } ?? []) : certificateChoices
    }

    func fingerprint(_ cert: SigningService.CertificateSummary) -> String {
        let hash = cert.der.sha256()
        let ambiguous = certificateChoices.contains { $0.der != cert.der && $0.der.sha256().starts(with: hash.prefix(8)) }
        return ambiguous ? Format.fingerprint(hash.hexString) : Format.shortFingerprint(hash.hexString)
    }

    /// Who an approval prompt is about. The prompt shows a token's whole fingerprint beside it.
    func approvalIdentity(_ cert: SigningService.CertificateSummary) -> String {
        guard cert.isUSBToken else { return cert.holder }
        return [cert.notAfter.map(Format.tokenDate), cert.holder, cert.organizationName].compactMap { $0 }.joined(separator: " · ")
    }

    /// One line for the picker and the card face. Keep the distinguishing fields before long names.
    func certificateLabel(_ cert: SigningService.CertificateSummary) -> String {
        guard cert.isUSBToken else { return cert.holder }
        return [cert.notAfter.map(Format.tokenDate), fingerprint(cert), cert.holder, cert.organizationName].compactMap { $0 }.joined(separator: " · ")
    }

    /// Identity of this insertion (the wallet rebuilds its pages when the set of keys changes).
    var key: String { "\(reader)#\(generation)#\(tokenSettingsRevision)" }
}
