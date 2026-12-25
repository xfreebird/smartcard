import Foundation

/// The only two card operations shared by the eID and the supported USB signing token.
/// Keep eID-specific features (including file decryption) on SigningService.withCard.
enum SigningCredential {
    case eid(CosmoXCard)
    case ePass2003(EPass2003Card)

    var isEPass2003: Bool {
        if case .ePass2003 = self { return true }
        return false
    }

    func certificates() throws -> [Data] {
        switch self {
        case .eid(let card):
            try card.selectMF()
            try card.selectGenericADF()
            return [try card.readCertificate()]
        case .ePass2003(let token):
            return token.identities.map(\.certificate)
        }
    }

    /// Bind the live credential before asking for the PIN. The format writer can prepare
    /// its complete input before invoking the single-use signature callback.
    func withSignature<T>(
        expectedSHA1: String? = nil, expectedSHA256: String? = nil, expectedDER: Data? = nil,
        askingPIN: () throws -> String, progress: ((SigningService.Step) -> Void)? = nil,
        _ body: (Data, (Data) throws -> Data) throws -> T
    ) throws -> T {
        progress?(.readingCertificate)
        if isEPass2003 && expectedDER == nil && expectedSHA256 == nil { throw CardError.cardChanged }
        let matching = try certificates().filter { der in
            if let expectedDER, der != expectedDER { return false }
            if let expectedSHA1, der.sha1().hexString.lowercased() != expectedSHA1.lowercased() { return false }
            if let expectedSHA256, der.sha256().hexString.lowercased() != expectedSHA256.lowercased() { return false }
            return true
        }
        guard matching.count == 1, let cert = matching.first else { throw CardError.cardChanged }
        var used = false
        // Both callbacks are synchronous. The format writer may request its one signature
        // only while this reader session is held.
        return try withoutActuallyEscaping(askingPIN) { askingPIN in
            return try body(cert) { digestInfo in
                guard !used else { throw CardError.cardChanged }
                used = true
                switch self {
                case .eid(let card):
                    let pin = try askingPIN()
                    try card.selectGenericADF()
                    progress?(.verifyingPIN)
                    try card.verifyPIN(pin)
                    try card.selectMF()
                    try card.selectGenericADF()
                    progress?(.signing)
                    return try card.sign(digestInfo: digestInfo)
                case .ePass2003(let token):
                    return try token.sign(digestInfo, certificate: cert, askingPIN: askingPIN, progress: progress)
                }
            }
        }
    }
}
