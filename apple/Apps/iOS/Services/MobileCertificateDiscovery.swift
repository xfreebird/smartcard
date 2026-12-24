import Foundation
import MoldSignKit

/// Only lives between the two application selections in one foreground NFC sheet.
/// An identifier can change when iOS reactivates the chip for the signing application.
struct MobileCertificateDiscovery {
    static let signingAID = "A000000077030C60000000FE00000500"
    static let genericAID = "E828BD080FD25047656E65726963"
    private let identifier: Data

    init?(identifier: Data) {
        guard !identifier.isEmpty else { return nil }
        self.identifier = identifier
    }

    enum Selection { case sameTag, identifierChanged, missingIdentifier, wrongApplication }

    func selection(identifier: Data, application: String) -> Selection {
        guard application.uppercased() == Self.signingAID else { return .wrongApplication }
        guard !identifier.isEmpty else { return .missingIdentifier }
        return identifier == self.identifier ? .sameTag : .identifierChanged
    }
}

extension MobileIdentityVault.Copy {
    /// Keep the two application reads in a single flow. If the identifier
    /// changed, reject conflicting links before accepting the matching holder.
    func validateRediscoveredCard(markers: [String: String], expected: String?,
                                  unlocked: MobileIdentityVault.Copy?) throws {
        guard let reference = certificateReference, let der = certificateDER else {
            throw MobileIdentityVault.Failure.mismatch
        }
        let legacy = markers[reference] != nil
        let verifiedLegacy = legacy && unlocked?.account == reference && unlocked?.certificateDER == der &&
            unlocked?.document.documentReference == account
        guard !legacy || verifiedLegacy,
              !markers.contains(where: { key, value in
                  key != account && key != reference && value == reference
              }),
              markers[account] == nil || matchesSavedCopy(account, markers: markers),
              !legacy || matchesSavedCopy(reference, markers: markers) else {
            throw MobileIdentityVault.Failure.mismatch
        }
        if let expected, MobileIdentityVault.validAccount(expected) {
            guard matchesSavedCopy(expected, markers: markers) else { throw MobileIdentityVault.Failure.mismatch }
        }
    }
}
