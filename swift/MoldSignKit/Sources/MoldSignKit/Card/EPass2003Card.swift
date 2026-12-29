import Foundation

/// TOK-08. STISC CardFS signing identities on one reader. Never route this session through
/// CosmoX authentication, recovery, a PIN vault or the general raw-signing API.
final class EPass2003Card {
    private let channel: EPass2003Channel
    let identities: [EPass2003Objects]
    private let transport: CardTransport
    private let signingEnabled: () -> Bool
    private var consumed = false

    init(transport: CardTransport, eligible: (Data) throws -> Bool,
         signingEnabled: @escaping () -> Bool) throws {
        self.transport = transport
        self.signingEnabled = signingEnabled
        let channel = try EPass2003Channel(transport: transport)
        // The capture selects DF 2003 directly. Check its complete FCI including ENTERSAFE-ESPK.
        let df = try channel.send(0xA4, 0, 0, data: Data(hex: "2003"), le: 0)
        guard df == Data(hex: "6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF") else {
            throw CardError.signFailed("Unsupported ePass2003 application")
        }
        let directory = try Self.readFile(channel, fid: 0x6F01, size: 1500)
        let all = try EPass2003Objects.loadAll(directory: directory) { fid, size in
            try Self.readFile(channel, fid: fid, size: size)
        }
        identities = try all.filter {
            let current = try X509Validity($0.certificate).isCurrent
            return try current && eligible($0.certificate)
        }
        guard !identities.isEmpty else {
            throw CardError.signFailed("No current MDQSign signing certificate on this ePass2003")
        }
        self.channel = channel
    }

    private static func word(_ value: UInt16) -> Data { Data([UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]) }

    private static func readFile(_ channel: EPass2003Channel, fid: UInt16, size: Int) throws -> Data {
        guard (1...4096).contains(size) else { throw CardError.cardNotResponding }
        let fci = try channel.send(0xA4, 0, 0, data: word(fid), le: 0)
        var expected = Data(hex: "6F168002") + word(UInt16(size))
        expected += Data(hex: "820201008302") + word(fid)
        expected += Data(hex: "86089096FF96FFFFFFFF")
        guard fci == expected else { throw CardError.signFailed("Unexpected ePass2003 file metadata") }
        var output = Data()
        while output.count < size {
            let count = min(0x738, size - output.count)
            let chunk = try channel.send(0xB0, UInt8(output.count >> 8), UInt8(truncatingIfNeeded: output.count),
                                         le: UInt16(count))
            guard chunk.count == count else { throw CardError.cardNotResponding }
            output.append(chunk)
        }
        return output
    }

    /// Public CardFS metadata for holder-change preparation. The first byte of
    /// DF 2003 / EF 9F00 describes the configured ceiling on the MSCP layout.
    /// Neither byte establishes remaining attempts. Never query by trying a PIN.
    func readUserPINLimit(reader: String, certificate: Data) throws -> TokenPINRetries {
        guard !consumed else { throw CardError.cardChanged }
        consumed = true
        defer { transport.disconnect() }
        try checkSigningEnabled()
        guard transport.isLocalReader, !reader.isEmpty, reader == transport.readerName,
              transport.atr == EPass2003Channel.atr,
              identities.filter({ $0.certificate == certificate }).count == 1,
              try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
        let file = try Self.readFile(channel, fid: 0x9F00, size: 2)
        try checkSigningEnabled()
        guard let maximum = file.first, (1...15).contains(maximum) else {
            throw CardError.signFailed("Unsupported ePass2003 PIN limit")
        }
        return TokenPINRetries(maximum: Int(maximum))
    }

    /// One verified certificate and one signature per secure session. Release the reader
    /// before the caller can contact the timestamp authority, including on failure.
    func sign(_ info: Data, certificate: Data, askingPIN: () throws -> String,
              progress: ((SigningService.Step) -> Void)? = nil) throws -> Data {
        guard !consumed, let selected = identities.first(where: { $0.certificate == certificate }) else {
            throw CardError.cardChanged
        }
        consumed = true
        defer { transport.disconnect() }
        let block = try Self.signatureBlock(info)
        try checkSigningEnabled()
        try transport.prepareForTokenSigning()
        let pin = try askingPIN()
        guard ExperimentalTokens.acceptsPIN(pin) else { throw CardError.signFailed("Unsupported ePass2003 PIN format") }
        progress?(.verifyingPIN)
        let challenge = try channel.send(0x84, 0, 0, le: 8)
        // Consent or a USB exchange can outlive the active setting or signing task.
        try checkSigningEnabled()
        guard try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
        try authenticate(EPass2003Crypto.answer(challenge: challenge, pin: pin))
        progress?(.signing)
        let mse = Data(hex: "8001848102") + Self.word(selected.privateHandle)
        guard try channel.send(0x22, 0x41, 0xB8, data: mse).isEmpty else { throw CardError.cardNotResponding }
        let signature = try channel.send(0x2A, 0x80, 0x86, data: block, le: 0)
        guard signature.count == 256,
              PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: certificate)
        else { throw CardError.signFailed("ePass2003 signature did not verify") }
        return signature
    }

    private func checkSigningEnabled() throws {
        try Task.checkCancellation()
        guard signingEnabled() else { throw UnsupportedTokenError(family: .ePass2003) }
    }

    /// The token accepts a full RSA block. Build it only from a supported canonical DigestInfo.
    static func signatureBlock(_ info: Data) throws -> Data {
        guard PhoneSignerDigestPolicy.algorithm(of: info) != nil else {
            throw CardError.signFailed("Expected a SHA-256 or SHA-1 DigestInfo")
        }
        return Data([0, 1]) + Data(repeating: 0xFF, count: 253 - info.count) + Data([0]) + info
    }

    private func authenticate(_ answer: Data) throws {
        do {
            guard try channel.send(0x82, 1, 0x81, data: answer).isEmpty else { throw CardError.cardNotResponding }
        } catch CardError.apduError(0x6983) {
            throw CardError.pinBlocked
        } catch CardError.apduError(let sw) where sw & 0xFFF0 == 0x63C0 {
            throw CardError.wrongPIN(remaining: Int(sw & 15))
        } catch {
            throw CardError.signFailed("ePass2003 PIN outcome unknown. Stop and check the token before another attempt.")
        }
    }
}
