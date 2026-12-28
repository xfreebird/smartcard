import MoldSignKit

extension USBTokenContent {
    init(slot: CardSlot, busy: Bool = false) {
        let selection = slot.certificate.map { certificate in
            Selection(holder: certificate.holder, organization: certificate.organizationName, issuerLabel: L10n.text(.ui_issuer),
                      issuerName: certificate.issuerName, expiry: certificate.signingExpiry,
                      expiryDate: certificate.signingExpiryDate,
                      status: L10n.text(busy ? .ui_signing : .ui_ready_to_sign), busy: busy)
        }
        let brand: String, title: String, artwork: String?, name: String
        if slot.isCryptoMate {
            (brand, title, artwork, name) = ("ACS", "CryptoMate64", nil, TokenFamily.cryptoMate64.displayName)
        } else if slot.isSafeNet {
            (brand, title, artwork, name) = ("THALES", "SafeNet eToken", "SafeNet", "Thales SafeNet eToken")
        } else {
            (brand, title, artwork, name) = ("FEITIAN", "ePass2003", "EPass2003", TokenFamily.ePass2003.displayName)
        }
        var parts = [name, slot.reader]
        if let certificate = slot.certificate {
            parts += [certificate.signingLabel, certificate.issuerName]
        } else {
            parts.append(L10n.text(.token_choose_certificate))
        }
        self.init(brand: brand, title: title, artwork: artwork,
                  reader: slot.reader, certificatesLabel: L10n.text(.token_signing_certificates),
                  count: slot.tokenCertificates.count, selection: selection,
                  accessibilityLabel: parts.joined(separator: ", "))
    }
}
