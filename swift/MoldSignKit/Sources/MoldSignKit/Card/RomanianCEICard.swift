import Foundation

/// An original RO CEI driver over a single owned-by-caller transport. No other card's profile is tried.
/// The commands are the ones other programs send to real cards; none was sent to a card by this project (RO-09).
public final class RomanianCEICard {
    private let transport: CardTransport
    private let access: RomanianCEIProfile.Access
    private var consumed = false

    fileprivate init(transport: CardTransport, access: RomanianCEIProfile.Access) {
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
            let parameters = try PACE.readParameters(on: transport)
            return try openNational(on: transport, parameters: parameters, can: can)
        }
        try CEIAPDU.select(RomanianCEIProfile.genericAID, on: connection)
        return RomanianCEICard(transport: connection, access: access)
    }

    /// Asks a card in a local reader whether it is a CEI: read-only commands, never a PIN or an authentication.
    /// A card that answers any of them with a refusal, or holds something else there, is not one (nil): the
    /// Moldovan card has the same two applications and no such file. A lost connection is an error.
    static func probe(on transport: CardTransport) throws -> RomanianCEICard? {
        guard transport.isLocalReader else { return nil }
        do {
            try CEIAPDU.select(RomanianCEIProfile.nationalAID, on: transport)
            try CEIAPDU.select(RomanianCEIProfile.genericAID, on: transport)
            _ = try CEIAPDU.file(0xCE8E, tag: 0x30, on: transport, limit: 2)
        } catch CardError.apduError {
            return nil
        } catch let error as RomanianCEIError where error == .invalidResponse {
            return nil
        }
        return RomanianCEICard(transport: transport, access: .contact)
    }

    /// Another operation on a session that is already open: the PACE channel of one NFC presentation.
    static func resume(_ session: RomanianCEISession) throws -> RomanianCEICard {
        try CEIAPDU.select(RomanianCEIProfile.genericAID, on: session.channel)
        return RomanianCEICard(transport: session.channel, access: .nfc)
    }

    /// The travel application and the national applet have independent secure messaging state.
    static func openNational(on transport: CardTransport, parameters: PACEParameters, can: String) throws -> RomanianCEICard {
        try CEIAPDU.select(RomanianCEIProfile.nationalAID, on: transport, p2: 0)
        let channel = try PACE.establish(on: transport, parameters: parameters, can: can)
        try CEIAPDU.select(RomanianCEIProfile.genericAID, on: channel)
        return RomanianCEICard(transport: channel, access: .nfc)
    }

    /// Close only the protected channel. The caller still owns the NFC presentation.
    func endContactlessAccess() {
        if access == .nfc { transport.disconnect() }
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

    /// One signature for this operation. The caller supplies the certificate it approved.
    /// Do not reconstruct DigestInfo: this card signs the 48-byte SHA-384 digest directly.
    public func signSHA384(_ digest: Data, expectedCertificate: Data, pin: String,
                           verified: (() -> Void)? = nil) throws -> Data {
        guard !consumed else { throw RomanianCEIError.consumed }
        guard digest.count == 48, RomanianCEIProfile.PINRole.signing.accepts(pin) else { throw RomanianCEIError.invalidInput }
        try verifyPIN(.signing, expectedCertificate: expectedCertificate, pin: pin)
        verified?()
        return try sign(digest, certificate: expectedCertificate, with: CEISigningCommand.signing) {
            try self.sendPIN(.signing, pin: pin)
        }
    }

    /// Selects the key and asks for the signature, one known form after another, the same in a reader and
    /// in the NFC channel. Only explicit unsupported commands allow fallback. The 96 bytes
    /// the card returns are the answer and must be this certificate's signature. `again` sends the PIN the
    /// card has just accepted once more, where a form needs it between choosing the key and signing.
    private func sign(_ digest: Data, certificate: Data, with commands: [CEISigningCommand],
                      again: () throws -> Void) throws -> Data {
        var refusal: UInt16 = 0x6A88
        for command in commands {
            try Task.checkCancellation()
            let (reply, selected) = try CEIAPDU.exchange(command.selection, on: transport)
            guard selected == 0x9000 else {
                guard reply.isEmpty, [0x6A80, 0x6A86, 0x6A88, 0x6D00].contains(selected) else {
                    throw CardError.apduError(selected)
                }
                refusal = selected
                continue
            }
            if command.asksPINAgain { try again() }
            let (raw, status) = try CEIAPDU.exchange(command.header + Data([48]) + digest + Data([0]), on: transport)
            if status == 0x6D00 && raw.isEmpty { refusal = status; continue }
            guard status == 0x9000 else { throw CardError.apduError(status) }
            guard raw.count == 96 else { throw RomanianCEIError.invalidResponse }
            let encoded = try CEISignature.der(fromRaw: raw)
            guard CEISignature.verify(signatureDER: encoded, digest: digest, certificate: certificate) else {
                throw RomanianCEIError.invalidResponse
            }
            return encoded
        }
        throw CardError.apduError(refusal)
    }

    /// The certificate is compared first, then the PIN goes to the card. A refusal ends the operation.
    private func verifyPIN(_ role: RomanianCEIProfile.PINRole, expectedCertificate: Data, pin: String) throws {
        guard !consumed, role.accepts(pin) else { throw RomanianCEIError.invalidInput }
        defer { consumed = true }
        guard try readCertificate(role) == expectedCertificate else { throw RomanianCEIError.identityMismatch }
        try Task.checkCancellation()
        try sendPIN(role, pin: pin)
    }

    /// VERIFY: the PIN as ASCII, filled to twelve bytes with FF. Anything but success is an error:
    /// the caller never sends a PIN the card did not accept a second time.
    private func sendPIN(_ role: RomanianCEIProfile.PINRole, pin: String) throws {
        var block = Data(pin.utf8)
        guard role.accepts(pin), block.count <= 12 else { throw RomanianCEIError.invalidInput }
        block += Data(repeating: 0xFF, count: 12 - block.count)
        defer { block.resetBytes(in: 0..<block.count) }
        let (_, status) = try CEIAPDU.exchange(Data([0, 0x20, 0, role.reference, 12]) + block, on: transport)
        if status == 0x6983 || status == 0x63C0 { throw CardError.pinBlocked }
        if status & 0xFFF0 == 0x63C0 { throw CardError.wrongPIN(remaining: Int(status & 15)) }
        guard status == 0x9000 else { throw CardError.apduError(status) }
    }

    /// Only the dedicated HUB TLS client supplies the transcript digest. Both transports use
    /// the authentication key and the card PIN, never the document signing key or PIN.
    func authenticateHUB(digest: Data, expectedCertificate: Data, pin: String) throws -> Data {
        guard digest.count == 48 else { throw RomanianCEIError.invalidInput }
        try verifyPIN(.authentication, expectedCertificate: expectedCertificate, pin: pin)
        return try sign(digest, certificate: expectedCertificate, with: CEISigningCommand.authentication) {}
    }
}

/// How a key is chosen (MANAGE SECURITY ENVIRONMENT) and asked to sign. The card's documentation is not
/// public, so the forms are the ones programs that work with real cards send, in their order: ID Signer
/// 1.6.13 first (docs/18, "What ID Signer does"), then the one this project started with.
struct CEISigningCommand: Equatable {
    /// `00 22 41 A4` (authentication template) or `00 22 41 B6` (signature template), with its data.
    let selection: Data
    /// INTERNAL AUTHENTICATE `00 88 00 00` or COMPUTE DIGITAL SIGNATURE `00 2A 9E 9A`.
    let header: Data
    /// The signing PIN once more after the key is chosen: the signature key may ask it for every signature.
    let asksPINAgain: Bool

    private init(_ template: UInt8, _ data: String, signature: Bool, asksPINAgain: Bool = false) {
        let data = Data(hex: data)
        selection = Data([0, 0x22, 0x41, template, UInt8(data.count)]) + data
        header = Data(signature ? [0, 0x2A, 0x9E, 0x9A] : [0, 0x88, 0, 0])
        self.asksPINAgain = asksPINAgain
    }

    static let signing = [
        CEISigningCommand(0xA4, "8004FF20080084018E", signature: false),
        CEISigningCommand(0xB6, "8004FF15080084018E", signature: true, asksPINAgain: true),
        CEISigningCommand(0xB6, "84018E", signature: true, asksPINAgain: true),
        CEISigningCommand(0xB6, "80010484018E", signature: true, asksPINAgain: true),
    ]
    static let authentication = [
        CEISigningCommand(0xA4, "8004FF200800840181", signature: false),
        CEISigningCommand(0xA4, "840181", signature: false),
        CEISigningCommand(0xA4, "840181800104", signature: false),
        CEISigningCommand(0xA4, "950140840181", signature: false),
        CEISigningCommand(0xA4, "800104840181", signature: false),
        CEISigningCommand(0xB6, "8004FF150800840181", signature: true),
    ]
}

/// The protected channel of one NFC presentation, kept for the documents of a batch. Whoever opened the
/// connection ends it: `disconnect()` from a signing session leaves the channel open.
public final class RomanianCEISession: CardTransport {
    let channel: PACESecureTransport
    private let base: CardTransport
    /// The signing certificate read inside the channel, before any PIN.
    public let certificate: Data
    public var readerName: String { base.readerName }

    /// Card access number → PACE → national application → signing certificate. One attempt, nothing retried.
    public init(transport: CardTransport, can: String) throws {
        guard RomanianCEIProfile.acceptsCAN(can) else { throw RomanianCEIError.invalidInput }
        let parameters = try PACE.readParameters(on: transport)
        try CEIAPDU.select(RomanianCEIProfile.nationalAID, on: transport, p2: 0)
        channel = try PACE.establish(on: transport, parameters: parameters, can: can, reportCANRejection: true)
        base = transport
        try CEIAPDU.select(RomanianCEIProfile.genericAID, on: channel)
        certificate = try RomanianCEICard(transport: channel, access: .nfc).readSigningCertificate()
    }

    public func transmit(_ apdu: Data) throws -> Data { try channel.transmit(apdu) }
    public func disconnect() {}
    /// Forgets the session keys. The connection itself belongs to the caller.
    public func end() { channel.disconnect() }
}
