import Foundation

extension IdentityCardContent {
    // DG1 records the document expiry as YYMMDD. Its calendar day must not move across time zones.
    static func printedDate(_ text: String, expiry: Bool = false, separator: String = ".") -> String {
        let year = text.count == 8 ? String(text.prefix(4)) : (expiry ? "20" : "") + String(text.prefix(2))
        return [String(text.suffix(2)), String(text.suffix(4).prefix(2)), year].joined(separator: separator)
    }

    init(card: CardSlot, documentExpiry: String? = nil) {
        let certificate = card.certificate
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd MM yyyy"
        let validity: String?
        let validityLabel: String
        #if os(macOS)
        // Until a chip read succeeds, only the signing certificate's own expiry is known.
        validity = documentExpiry.map { Self.printedDate($0, expiry: true, separator: " ") }
            ?? certificate.map { $0.notAfter.map(formatter.string(from:)) ?? "—" }
        validityLabel = L10n.text(documentExpiry == nil ? .identity_certificate : .identity_expiry)
        #else
        validity = certificate.map { $0.notAfter.map(formatter.string(from:)) ?? "—" }
        validityLabel = L10n.text(.ui_valid_until_2)
        #endif
        let accessible: String
        if let problem = card.problem {
            accessible = "\(certificate?.holder ?? card.reader), \(problem)"
        } else if let certificate {
            #if os(macOS)
            accessible = [certificate.holder, validityLabel, validity ?? "—"].joined(separator: ", ")
            #else
            let until = certificate.notAfter.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—"
            accessible = L10n.text(.ui_value_identity_card_valid_until_value, certificate.holder, until)
            #endif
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
