import Foundation
import MoldSignKit

/// One inserted card. `generation` comes from the reader monitor: a new value means a (re)inserted card.
struct CardSlot: Equatable {
    let reader: String
    let generation: Int
    var certificate: SigningService.CertificateSummary?
    var problem: String?
    var hasStoredPIN = false
    /// A multi-container token has no signing certificate until the owner chooses one.
    var certificateChoices: [SigningService.CertificateSummary] = []
    var needsCertificateChoice: Bool { !certificateChoices.isEmpty && certificate == nil }
    var isEPass2003: Bool { certificate?.isEPass2003 == true || certificateChoices.contains(where: \.isEPass2003) }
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
        guard cert.isEPass2003 else { return cert.holder }
        return [cert.notAfter.map(Format.tokenDate), fingerprint(cert), cert.holder].compactMap { $0 }.joined(separator: " · ")
    }

    /// Identity of this insertion (the wallet rebuilds its pages when the set of keys changes).
    var key: String { "\(reader)#\(generation)" }
}
