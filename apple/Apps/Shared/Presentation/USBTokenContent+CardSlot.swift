import MoldSignKit

extension USBTokenContent {
    init(slot: CardSlot, busy: Bool = false) {
        let selection = slot.certificate.map { certificate in
            Selection(holder: certificate.holder, issuerLabel: L10n.text(.ui_issuer),
                      issuerName: certificate.issuerName, expiry: certificate.signingExpiry,
                      expiryDate: certificate.signingExpiryDate,
                      status: L10n.text(busy ? .ui_signing : .ui_ready_to_sign), busy: busy)
        }
        var parts = [TokenFamily.ePass2003.displayName, slot.reader]
        if let certificate = slot.certificate {
            parts += [certificate.signingLabel, certificate.issuerName]
        } else {
            parts.append(L10n.text(.token_choose_certificate))
        }
        self.init(reader: slot.reader, certificatesLabel: L10n.text(.token_signing_certificates),
                  count: slot.tokenCertificates.count, selection: selection,
                  accessibilityLabel: parts.joined(separator: ", "))
    }
}
