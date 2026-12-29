import Foundation

/// One experimental SafeNet IDPrime signing operation on an isolated reader session.
final class IDPrimeCard {
    let identities: [IDPrimeIdentity]
    private let session: Session
    private let signingEnabled: () -> Bool
    private let stateLock = NSLock()
    private var consumed = false

    static func matches(_ atr: Data?) -> Bool { TokenRecognizer.idPrimeProfile(atr: atr) != nil }

    init(transport: CardTransport, eligible: (Data) throws -> Bool,
         signingEnabled: @escaping () -> Bool) throws {
        guard signingEnabled(), let atr = transport.atr, let profile = TokenRecognizer.idPrimeProfile(atr: atr)
        else { throw UnsupportedTokenError(family: .idPrime) }
        let session = Session(transport: transport, atr: atr, profile: profile)
        self.session = session
        self.signingEnabled = signingEnabled
        identities = try session.discover().filter {
            try X509Validity($0.certificate).isCurrent && eligible($0.certificate)
        }
        guard !identities.isEmpty else {
            throw CardError.signFailed("No current MDQSign signing certificate on this SafeNet IDPrime")
        }
    }

    func sign(_ info: Data, certificate: Data, askingPIN: () throws -> String,
              progress: ((SigningService.Step) -> Void)? = nil) throws -> Data {
        try stateLock.withLock {
            guard !consumed else { throw CardError.cardChanged }
            consumed = true
        }
        defer { session.transport.disconnect() }
        guard let selected = identities.first(where: { $0.certificate == certificate }) else {
            throw CardError.cardChanged
        }
        guard PhoneSignerDigestPolicy.algorithm(of: info) == .sha256,
              let digest = PhoneSignerDigestPolicy.digest(of: info) else {
            throw CardError.signFailed("SafeNet IDPrime requires SHA-256")
        }
        try checkEnabled()
        try session.transport.prepareForTokenSigning()
        let pin = try askingPIN()
        guard ExperimentalTokens.acceptsSafeNetPIN(pin) else {
            throw CardError.signFailed("Unsupported SafeNet IDPrime PIN format")
        }

        // VERIFY sends a clear PIN to the token. Consent may outlive the original card,
        // its key/PIN mapping, or the experimental setting. Re-read before submitting it.
        progress?(.verifyingPIN)
        try checkEnabled()
        guard try session.discover().contains(selected), try X509Validity(certificate).isCurrent else {
            throw CardError.cardChanged
        }
        try checkEnabled()
        try session.verify(pin, signaturePIN: selected.usesSignaturePIN)
        progress?(.signing)
        try checkEnabled()
        let mse = Data(hex: "002241B6068001428401") + Data([selected.keyReference])
        _ = try session.send(mse, limit: 0)
        let hash = Data(hex: "002A90A0229020") + digest
        guard try session.send(hash, limit: 32, case4Le: 0x20) == digest else { throw CardError.cardNotResponding }
        let signature = try session.send(Data(hex: "002A9E9A00"), limit: selected.keyBytes)
        guard signature.count == selected.keyBytes,
              PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: certificate)
        else { throw CardError.signFailed("SafeNet IDPrime signature did not verify") }
        return signature
    }

    /// Read-only handoff. The installed client must own its own connection and credentials.
    /// This native session can neither verify a PIN nor sign after it has been handed off.
    func releaseForMPass(reader: String, certificate: Data) throws -> IDPrimeIdentity {
        try stateLock.withLock {
            guard !consumed else { throw CardError.cardChanged }
            consumed = true
        }
        defer { session.transport.disconnect() }
        try checkEnabled()
        guard session.profile == .md940, session.transport.isLocalReader, !reader.isEmpty,
              !reader.utf8.contains(0), session.transport.readerName.utf8.elementsEqual(reader.utf8),
              identities.count == 1, let identity = identities.first,
              identity.certificate == certificate, !identity.usesSignaturePIN else {
            throw UnsupportedTokenError(family: .idPrime)
        }
        return identity
    }

    private func checkEnabled() throws {
        try Task.checkCancellation()
        guard signingEnabled() else { throw UnsupportedTokenError(family: .idPrime) }
        guard session.transport.atr == session.atr else { throw CardError.cardChanged }
    }

    private struct Session {
        let transport: CardTransport
        let atr: Data
        let profile: IDPrimeProfile

        func discover() throws -> [IDPrimeIdentity] {
            let containers = try read(0x0204, byPath: true, limit: 100 * 86)
            let keyMap = profile == .md940 ? try read(0x0005, byPath: true, limit: 256 * 8) : nil
            let index = try read(0x0101, byPath: true, limit: 8192)
            return try IDPrimeIdentity.load(profile: profile, containers: containers, keyMap: keyMap, index: index) {
                try read($0, byPath: false, limit: 8192)
            }
        }

        private func read(_ file: UInt16, byPath: Bool, limit: Int) throws -> Data {
            if byPath {
                _ = try send(Data(hex: "00A4040C0BA000000018800000000662"), limit: 0)
            }
            let id = Data([UInt8(file >> 8), UInt8(truncatingIfNeeded: file)])
            let select = Data([0, 0xA4, byPath ? 8 : 0, 0, 2]) + id
            let fci = try send(select, limit: 512, case4Le: 0)
            let size = try fileSize(fci, id: id)
            guard (1...limit).contains(size) else { throw CardError.cardNotResponding }
            var data = Data()
            while data.count < size {
                let length = min(0xE0, size - data.count)
                let read = Data([0, 0xB0, UInt8(data.count >> 8), UInt8(truncatingIfNeeded: data.count), UInt8(length)])
                let chunk = try send(read, limit: length)
                guard chunk.count == length else { throw CardError.cardNotResponding }
                data.append(chunk)
            }
            return data
        }

        private func fileSize(_ fci: Data, id: Data) throws -> Int {
            let outer = try ProtectionASN1.parse(fci)
            guard outer.tag == 0x6F || outer.tag == 0x62 else { throw CardError.cardNotResponding }
            let fields = outer.children.flatMap { $0.tag == 0x62 ? $0.children : [$0] }
            let identifiers = fields.filter { $0.tag == 0x83 }
            let sizes = fields.filter { $0.tag == 0x80 || $0.tag == 0x81 }
            guard identifiers.count <= 1, identifiers.allSatisfy({ $0.content == id }),
                  sizes.count == 1, let bytes = sizes.first?.content, (1...2).contains(bytes.count) else {
                throw CardError.cardNotResponding
            }
            return bytes.reduce(0) { $0 * 256 + Int($1) }
        }

        /// Only GET RESPONSE may follow 61xx. Never replay a command, including after 6Cxx.
        func send(_ command: Data, limit: Int, case4Le: UInt8? = nil) throws -> Data {
            var next = command
            // PC/SC T=0 sends Lc and data first, then reads the result via GET RESPONSE.
            if let case4Le, !transport.usesPCSCT0 { next.append(case4Le) }
            var result = Data()
            for _ in 0..<16 {
                try Task.checkCancellation()
                let response = Data(try transport.transmit(next))
                guard response.count >= 2, response.count - 2 <= limit - result.count else {
                    throw CardError.cardNotResponding
                }
                let sw1 = response[response.count - 2], sw2 = response[response.count - 1]
                result.append(response.dropLast(2))
                if sw1 == 0x90 && sw2 == 0 { return result }
                guard sw1 == 0x61, result.count < limit else { throw CardError.cardNotResponding }
                next = Data([0, 0xC0, 0, 0, sw2])
            }
            throw CardError.cardNotResponding
        }

        /// VERIFY is deliberately outside the continuation loop. An interrupted transfer
        /// may already have consumed a retry. Do not expose card data or the transport error.
        func verify(_ pin: String, signaturePIN: Bool) throws {
            let length = profile == .md940 ? 16 : pin.utf8.count
            var command = Data(count: 5 + length)
            defer { command.resetBytes(in: 0..<command.count) }
            command[1] = 0x20
            command[3] = signaturePIN ? 0x83 : 0x11
            command[4] = UInt8(length)
            for (i, digit) in pin.utf8.enumerated() { command[5 + i] = digit }
            let unknown = CardError.signFailed("SafeNet PIN outcome unknown. Stop and check the token before another attempt.")
            guard let response = try? transport.transmit(command), response.count == 2 else { throw unknown }
            let status = response.reduce(UInt16(0)) { $0 << 8 | UInt16($1) }
            switch status {
            case 0x9000: return
            case 0x6983: throw CardError.pinBlocked
            case 0x63C0...0x63CF: throw CardError.wrongPIN(remaining: Int(status & 15))
            default: throw unknown
            }
        }
    }
}
