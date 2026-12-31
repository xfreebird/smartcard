import MoldSignKit

extension USBTokenContent {
    init(slot: CardSlot, busy: Bool = false) {
        self.init(certificate: slot.certificate, family: slot.isCryptoMate ? .cryptoMate64 : slot.isSafeNet ? .idPrime : .ePass2003,
                  reader: slot.reader, count: slot.tokenCertificates.count, busy: busy)
    }

    /// Also a token in a paired phone, whose certificate carries no driver of this computer. `away`: the phone is
    /// not connected, so its name stands where "Ready to sign" would.
    init(certificate: SigningService.CertificateSummary?, family: TokenFamily, reader: String, count: Int, busy: Bool = false, away: Bool = false) {
        let selection = certificate.map { certificate in
            Selection(holder: certificate.holder, organization: certificate.organizationName, issuerLabel: L10n.text(.ui_issuer),
                      issuerName: certificate.issuerName, expiry: certificate.signingExpiry,
                      expiryDate: certificate.signingExpiryDate,
                      status: away ? reader : L10n.text(busy ? .ui_signing : .ui_ready_to_sign), busy: busy || away)
        }
        let brand: String, title: String, artwork: String?, name: String
        switch family {
        case .cryptoMate64:
            (brand, title, artwork, name) = ("ACS", "CryptoMate64", nil, TokenFamily.cryptoMate64.displayName)
        case .idPrime, .safeNetJava:
            (brand, title, artwork, name) = ("THALES", "SafeNet eToken", "SafeNet", "SafeNet eToken")
        case .ePass2003:
            (brand, title, artwork, name) = ("FEITIAN", "ePass2003", "EPass2003", TokenFamily.ePass2003.displayName)
        }
        var parts = [name, reader]
        if let certificate {
            parts += [certificate.signingLabel, certificate.issuerName]
        } else {
            parts.append(L10n.text(.token_choose_certificate))
        }
        self.init(brand: brand, title: title, artwork: artwork,
                  reader: reader, certificatesLabel: L10n.text(.token_signing_certificates),
                  count: count, selection: selection,
                  accessibilityLabel: parts.joined(separator: ", "))
    }
}
