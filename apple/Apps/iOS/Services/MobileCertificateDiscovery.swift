import Foundation
import MoldSignKit

/// Only lives between the two application selections in one foreground NFC sheet.
/// A newly discovered tag is never assumed to be the card that supplied the document.
struct MobileCertificateDiscovery {
    static let signingAID = "A000000077030C60000000FE00000500"
    static let genericAID = "E828BD080FD25047656E65726963"
    private let identifier: Data

    init?(identifier: Data) {
        guard !identifier.isEmpty else { return nil }
        self.identifier = identifier
    }

    enum Selection { case sameTag, confirmCard, missingIdentifier, wrongApplication }

    func selection(identifier: Data, application: String) -> Selection {
        guard application.uppercased() == Self.signingAID else { return .wrongApplication }
        guard !identifier.isEmpty else { return .missingIdentifier }
        // Contactless identifiers can change on activation. A different identifier
        // permits a public certificate read, but never establishes a new binding.
        return identifier == self.identifier ? .sameTag : .confirmCard
    }
}

/// The UI receives only the information needed for a same-card decision.
struct MobileCertificateConfirmation {
    let holder: String
    let documentSuffix: String
    let certificateSuffix: String
}

extension MobileIdentityVault.Copy {
    /// The connected tag changed identifiers. A holder can have several cards,
    /// so only an exact, previously confirmed binding can skip the question.
    func needsCardConfirmation(index: MobileIdentityIndex, expected: String?,
                               unlocked: MobileIdentityVault.Copy?) throws -> Bool {
        guard let reference = certificateReference, let der = certificateDER else {
            throw MobileIdentityVault.Failure.mismatch
        }
        let legacy = index.links[reference] != nil
        let verifiedLegacy = legacy && unlocked?.account == reference && unlocked?.certificateDER == der &&
            unlocked?.document.documentReference == account
        guard !legacy || verifiedLegacy,
              !index.links.contains(where: { key, value in
                  key != account && key != reference && value == reference
              }),
              index.links[account] == nil || matchesSavedCopy(account, markers: index.links),
              !legacy || matchesSavedCopy(reference, markers: index.links) else {
            throw MobileIdentityVault.Failure.mismatch
        }
        if let expected, MobileIdentityVault.validAccount(expected) {
            guard matchesSavedCopy(expected, markers: index.links) else { throw MobileIdentityVault.Failure.mismatch }
        }
        return !verifiedLegacy && !index.confirmsLink(account: account, certificate: der)
    }
}
