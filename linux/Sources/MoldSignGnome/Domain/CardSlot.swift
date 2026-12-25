import Foundation
import MoldSignKit

extension SigningService.CertificateSummary {
    var requiresSingleDocument: Bool { usesSignaturePIN || isSafeNetClient }
}

/// One inserted card. `generation` comes from the reader monitor: a new value means a (re)inserted card.
struct CardSlot: Equatable {
    let reader: String
    let generation: Int
    var tokenSettingsRevision = 0
    var certificate: SigningService.CertificateSummary?
    var problem: String?
    var hasStoredPIN = false
    /// A multi-container token has no signing certificate until the owner chooses one.
    var certificateChoices: [SigningService.CertificateSummary] = []
    var needsCertificateChoice: Bool { !certificateChoices.isEmpty && certificate == nil }
    var tokenFamily: TokenFamily? {
        guard let cert = certificate ?? certificateChoices.first, cert.isUSBToken else { return nil }
        if cert.isSafeNetClient { return .safeNetJava }
        return cert.isIDPrime ? .idPrime : .ePass2003
    }
    var isUSBToken: Bool { tokenFamily != nil }
    var availableCertificates: [SigningService.CertificateSummary] {
        certificateChoices.isEmpty ? (certificate.map { [$0] } ?? []) : certificateChoices
    }

    func fingerprint(_ cert: SigningService.CertificateSummary) -> String {
        let hash = cert.der.sha256()
        let ambiguous = certificateChoices.contains { $0.der != cert.der && $0.der.sha256().starts(with: hash.prefix(8)) }
        return ambiguous ? hash.hexString : hash.prefix(8).hexString
    }

    /// Shared by the picker and approval prompts. Keep the distinguishing fields before long names.
    func certificateLabel(_ cert: SigningService.CertificateSummary) -> String {
        guard cert.isUSBToken else { return cert.holder }
        return [cert.notAfter.map(Format.tokenDate), fingerprint(cert), cert.holder].compactMap { $0 }.joined(separator: " · ")
    }

    /// Identity of this insertion (the wallet rebuilds its pages when the set of keys changes).
    var key: String { "\(reader)#\(generation)#\(tokenSettingsRevision)" }
}
