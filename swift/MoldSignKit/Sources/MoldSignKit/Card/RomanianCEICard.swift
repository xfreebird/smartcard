import Foundation

/// An original RO CEI driver over a single owned-by-caller transport. No profile or command fallback.
/// Source-derived contact/NFC command choices remain subject to hardware acceptance (RO-09).
public final class RomanianCEICard {
    private let transport: CardTransport
    private let access: RomanianCEIProfile.Access
    private var consumed = false

    private init(transport: CardTransport, access: RomanianCEIProfile.Access) {
        self.transport = transport; self.access = access
    }

    public static func open(transport: CardTransport, access: RomanianCEIProfile.Access,
                            can: String? = nil) throws -> RomanianCEICard {
        let connection: CardTransport
        switch access {
        case .contact:
            guard transport.isLocalReader, can == nil else { throw RomanianCEIError.invalidInput }
            try CEIAPDU.select(RomanianCEIProfile.nationalAID, on: transport)
            connection = transport
        case .nfc:
            guard let can, RomanianCEIProfile.acceptsCAN(can) else { throw RomanianCEIError.invalidInput }
            _ = try CEIAPDU.checked(Data([0, 0xA4, 0, 0x0C, 2, 0x3F, 0]), on: transport)
            let parameters = try PACEParameters(cardAccess: CEIAPDU.file(0x011C, tag: 0x31, on: transport))
            try CEIAPDU.select(RomanianCEIProfile.nationalAID, on: transport, p2: 0)
            connection = try PACE.establish(on: transport, parameters: parameters, can: can)
        }
        try CEIAPDU.select(RomanianCEIProfile.genericAID, on: connection)
        return RomanianCEICard(transport: connection, access: access)
    }

    /// Public discovery never sends VERIFY. For NFC it occurs only inside the authenticated PACE tunnel.
    public func readSigningCertificate() throws -> Data {
        try readCertificate(.signing)
    }

    func readCertificate(_ role: RomanianCEIProfile.PINRole) throws -> Data {
        guard !consumed else { throw RomanianCEIError.consumed }
        let certificate = try CEIAPDU.file(role == .signing ? 0xCE8E : 0xCE81, tag: 0x30, on: transport)
        try CEISignature.requireP384Certificate(certificate)
        return certificate
    }

    /// Exactly one attempt and signature for this operation. The caller supplies the certificate it approved.
    /// Do not reconstruct DigestInfo: this card signs the 48-byte SHA-384 digest directly.
    public func signSHA384(_ digest: Data, expectedCertificate: Data, pin: String) throws -> Data {
        guard !consumed else { throw RomanianCEIError.consumed }
        guard digest.count == 48, RomanianCEIProfile.PINRole.signing.accepts(pin) else { throw RomanianCEIError.invalidInput }
        try verifyPIN(.signing, expectedCertificate: expectedCertificate, pin: pin)
        let certificate = expectedCertificate
        let raw: Data
        switch access {
        case .contact:
            _ = try CEIAPDU.checked(Data(hex: "002241B60680010484018E"), on: transport)
            raw = try CEIAPDU.checked(Data([0, 0x2A, 0x9E, 0x9A, 48]) + digest + Data([0]), on: transport)
        case .nfc:
            _ = try CEIAPDU.checked(Data(hex: "002241A4098004FF20080084018E"), on: transport)
            raw = try CEIAPDU.checked(Data([0, 0x88, 0, 0, 48]) + digest + Data([0]), on: transport)
        }
        let encoded = try CEISignature.der(fromRaw: raw)
        guard CEISignature.verify(signatureDER: encoded, digest: digest, certificate: certificate) else {
            throw RomanianCEIError.invalidResponse
        }
        return encoded
    }

    private func verifyPIN(_ role: RomanianCEIProfile.PINRole, expectedCertificate: Data, pin: String) throws {
        guard !consumed, role.accepts(pin) else { throw RomanianCEIError.invalidInput }
        defer { consumed = true }
        guard try readCertificate(role) == expectedCertificate else { throw RomanianCEIError.identityMismatch }
        try Task.checkCancellation()
        var block = Data(pin.utf8)
        block += Data(repeating: 0xFF, count: 12 - block.count)
        defer { block.resetBytes(in: 0..<block.count) }
        let (_, status) = try CEIAPDU.exchange(Data([0, 0x20, 0, role.reference, 12]) + block, on: transport)
        if status == 0x6983 || status == 0x63C0 { throw CardError.pinBlocked }
        if status & 0xFFF0 == 0x63C0 { throw CardError.wrongPIN(remaining: Int(status & 15)) }
        guard status == 0x9000 else { throw CardError.apduError(status) }
    }

    /// Only the dedicated HUB TLS client supplies the transcript digest. The contact profile
    /// uses the authentication template, never the document signing key or PIN.
    func authenticateHUB(digest: Data, expectedCertificate: Data, pin: String) throws -> Data {
        guard access == .contact, digest.count == 48 else { throw RomanianCEIError.invalidInput }
        try verifyPIN(.authentication, expectedCertificate: expectedCertificate, pin: pin)
        _ = try CEIAPDU.checked(Data(hex: "002241A406800104840181"), on: transport)
        let raw = try CEIAPDU.checked(Data([0, 0x88, 0, 0, 48]) + digest + Data([0]), on: transport)
        let encoded = try CEISignature.der(fromRaw: raw)
        guard CEISignature.verify(signatureDER: encoded, digest: digest, certificate: expectedCertificate) else {
            throw RomanianCEIError.invalidResponse
        }
        return encoded
    }
}
