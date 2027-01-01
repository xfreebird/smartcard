import Foundation

/// Finds out which identity card was presented over NFC, before any PIN. Nobody chooses a country: the
/// Moldovan card lets its signing certificate be read, the Romanian CEI answers only after its card
/// access number (CAN, six digits printed on the card) opens a protected channel.
public enum ContactlessEID {
    public enum Failure: Error, Equatable {
        /// A Romanian CEI was presented and no access number was supplied. Nothing was asked of it.
        case accessNumberRequired
        /// The card did not accept the access number. A CAN has no counter to exhaust.
        case accessNumberRejected
    }

    public struct Card {
        public let certificate: SigningService.CertificateSummary
        /// What the signing service uses for this card: the same connection for a Moldovan card,
        /// the protected channel for a CEI. The caller owns and ends the connection.
        public let transport: CardTransport
        /// The channel to end when the presentation is over. nil for a Moldovan card.
        public let session: RomanianCEISession?
    }

    /// - Parameters:
    ///   - can: what the person entered or saved for the card they chose. nil when none is known.
    ///   - expecting: the country of the identity the person chose, when they chose one. A CEI is then
    ///     opened directly, without first asking it the Moldovan card's questions.
    public static func identify(using transport: CardTransport, can: String? = nil,
                                expecting: CardCountry? = nil) throws -> Card {
        // A card's answer to selection names it (`atr`: the historical bytes, where the platform gives them).
        let history = transport.atr
        if expecting == .romania || RomanianCEIProfile.isRomanian(atr: history) {
            guard let can else { throw Failure.accessNumberRequired }
            return try romanian(transport, can: can)
        }
        do {
            let der = try ContactlessCertificateReader.read(using: transport)
            return Card(certificate: .init(der: der), transport: transport, session: nil)
        } catch let refusal as CardError {
            // Only an answer from the card leads to the other profile. A lost connection stays what it is.
            switch refusal {
            case .apduError, .cardNotResponding: break
            default: throw refusal
            }
            try Task.checkCancellation()
            guard !RomanianCEIProfile.isMoldovan(atr: history),
                  (try? PACE.readParameters(on: transport)) != nil else { throw refusal }
            guard let can else { throw Failure.accessNumberRequired }
            return try romanian(transport, can: can)
        }
    }

    private static func romanian(_ transport: CardTransport, can: String) throws -> Card {
        guard RomanianCEIProfile.acceptsCAN(can) else { throw RomanianCEIError.invalidInput }
        do {
            let session = try RomanianCEISession(transport: transport, can: can)
            return Card(certificate: .init(der: session.certificate, country: .romania), transport: session, session: session)
        } catch let error as CardError {
            switch error {
            case .apduError, .macVerificationFailed: throw Failure.accessNumberRejected
            default: throw error
            }
        } catch RomanianCEIError.cryptographyFailed {
            throw Failure.accessNumberRejected
        }
    }
}
