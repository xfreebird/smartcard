import Foundation

extension IdentityCardContent {
    init(card: CardSlot, documentExpiry: String? = nil) {
        let certificate = card.certificate
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd MM yyyy"
        let validity: String?
        let validityLabel: String
        // Until a chip read succeeds, only the signing certificate's own expiry is known.
        validity = documentExpiry.map(Self.documentExpiryDate)
            ?? certificate.map { $0.notAfter.map(formatter.string(from:)) ?? "—" }
        validityLabel = L10n.text(documentExpiry == nil ? .identity_certificate : .identity_expiry)
        let accessible: String
        if card.needsCertificateChoice {
            accessible = [card.reader, L10n.text(.token_choose_certificate)].joined(separator: ", ")
        } else if let problem = card.problem {
            accessible = "\(certificate?.holder ?? card.reader), \(problem)"
        } else if let certificate {
            accessible = [certificate.signingLabel, validityLabel, validity ?? "—"].joined(separator: ", ")
        } else {
            accessible = L10n.text(.ui_card_in_value_reading, card.reader)
        }
        let byte = certificate.flatMap { UInt8($0.sha1Hex.prefix(2), radix: 16) } ?? 128
        self.init(reader: card.reader, surname: certificate?.surname, givenNames: certificate?.givenNames,
                  validUntil: validity,
                  issuer: certificate?.issuerName, hasIdentity: certificate != nil, problem: card.problem,
                  hueShift: Double(byte) / 255 * 40 - 20, accessibilityLabel: accessible,
                  labels: IdentityCardLabels(surname: L10n.text(.ui_surname), givenNames: L10n.text(.ui_given_names),
                    validUntil: validityLabel, issuer: L10n.text(.ui_issuer),
                    selected: L10n.text(.ui_used_for_signing), reading: L10n.text(.ui_reading_the_card),
                    signing: L10n.text(.ui_signing), ready: L10n.text(.ui_ready_to_sign)))
    }
}
