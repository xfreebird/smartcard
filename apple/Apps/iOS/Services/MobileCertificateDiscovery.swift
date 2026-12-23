import Foundation

/// Only lives between the two application selections in one foreground NFC sheet.
/// A newly discovered tag is never assumed to be the card that supplied the document.
struct MobileCertificateDiscovery {
    static let signingAID = "A000000077030C60000000FE00000500"
    private let identifier: Data

    init?(identifier: Data) {
        guard !identifier.isEmpty else { return nil }
        self.identifier = identifier
    }

    func accepts(identifier: Data, application: String) -> Bool {
        identifier == self.identifier && application.uppercased() == Self.signingAID
    }
}
