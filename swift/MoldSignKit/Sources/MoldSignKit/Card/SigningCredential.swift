import Foundation

/// The two operations shared by the eID and supported USB signing tokens.
/// Keep eID-specific features (including file decryption) on SigningService.withCard.
enum SigningCredential {
    case eid(CosmoXCard)
    /// The Romanian CEI. It signs a SHA-384 digest with ECDSA: `withSignature` hands its format writer a
    /// callback that takes the 48 bytes, not an RSA DigestInfo.
    case cei(RomanianCEICard)
    case ePass2003(EPass2003Card)
    case idPrime(IDPrimeCard)
    #if os(macOS) || os(Linux)
    case installedClient(SafeNetClientCard)

    var tokenBinding: Int? {
        if case .installedClient(let client) = self { return client.tokenBinding }
        return nil
    }
    #endif

    func certificates() throws -> [SigningService.CertificateSummary] {
        switch self {
        case .eid(let card):
            try card.selectMF()
            try card.selectGenericADF()
            return [.init(der: try card.readCertificate())]
        case .cei(let card):
            return [.init(der: try card.readSigningCertificate(), country: .romania)]
        case .ePass2003(let token):
            return token.identities.map { .init(der: $0.certificate, isEPass2003: true) }
        case .idPrime(let token):
            return token.identities.map {
                .init(der: $0.certificate, isIDPrime: true, usesSignaturePIN: $0.usesSignaturePIN)
            }
        #if os(macOS) || os(Linux)
        case .installedClient(let token):
            return token.certificates.map {
                .init(der: $0, clientFamily: token.family, tokenBinding: token.tokenBinding)
            }
        #endif
        }
    }

    /// Bind the live credential before asking for the PIN. The format writer can prepare
    /// its complete input before invoking the single-use signature callback.
    func withSignature<T>(
        expectedSHA1: String? = nil, expectedSHA256: String? = nil, expectedDER: Data? = nil,
        expectedTokenBinding: Int? = nil, expectedSignaturePIN: Bool? = false, askingPIN: (Bool) throws -> String,
        progress: ((SigningService.Step) -> Void)? = nil, idPrimeMPassSHA1: Bool = false,
        _ body: (Data, (Data) throws -> Data) throws -> T
    ) throws -> T {
        progress?(.readingCertificate)
        // Require a strong selector for the driver itself, even if a provider omitted
        // the token family from its certificate metadata. SHA-1 is a legacy lookup ID.
        if expectedDER == nil && expectedSHA256 == nil {
            switch self {
            case .eid, .cei: break
            default: throw CardError.cardChanged
            }
        }
        let fingerprint = expectedSHA256?.uppercased()
        let matching = try certificates().filter { candidate in
            if let expectedDER, candidate.der != expectedDER { return false }
            if let fingerprint, candidate.sha256Hex != fingerprint { return false }
            if let expectedSHA1, candidate.sha1Hex != expectedSHA1.lowercased() { return false }
            return true
        }
        guard matching.count == 1, let selected = matching.first,
              selected.tokenBinding == expectedTokenBinding else { throw CardError.cardChanged }
        // The CLI prompts from this live identity. App and bridge prompts have already
        // named a PIN, so a replacement with a different PIN role must be rejected.
        if let expectedSignaturePIN, selected.usesSignaturePIN != expectedSignaturePIN { throw CardError.cardChanged }
        let cert = selected.der
        var used = false
        // Both callbacks are synchronous. The format writer may request its one signature
        // only while this reader session is held.
        return try withoutActuallyEscaping(askingPIN) { askingPIN in
            return try body(cert) { digestInfo in
                guard !used else { throw CardError.cardChanged }
                used = true
                if case .cei(let card) = self {
                    // The card compares its certificate once more, then takes the PIN once.
                    let pin = try askingPIN(false)
                    progress?(.verifyingPIN)
                    return try card.signSHA384(digestInfo, expectedCertificate: cert, pin: pin) { progress?(.signing) }
                }
                try selected.checkTokenSignature(sha256: PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha256,
                                                 idPrimeMPassSHA1: idPrimeMPassSHA1)
                switch self {
                case .eid(let card):
                    let pin = try askingPIN(false)
                    try card.selectGenericADF()
                    progress?(.verifyingPIN)
                    try card.verifyPIN(pin)
                    try card.selectMF()
                    try card.selectGenericADF()
                    progress?(.signing)
                    return try card.sign(digestInfo: digestInfo)
                case .cei:
                    throw CardError.cardChanged
                case .ePass2003(let token):
                    return try token.sign(digestInfo, certificate: cert, askingPIN: { try askingPIN(false) }, progress: progress)
                case .idPrime(let token):
                    return try token.sign(digestInfo, certificate: cert,
                                          askingPIN: { try askingPIN(selected.usesSignaturePIN) }, progress: progress)
                #if os(macOS) || os(Linux)
                case .installedClient(let token):
                    return try token.sign(digestInfo, certificate: cert, askingPIN: { try askingPIN(false) }, progress: progress)
                #endif
                }
            }
        }
    }
}
