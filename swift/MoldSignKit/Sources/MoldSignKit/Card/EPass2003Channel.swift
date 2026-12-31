import Foundation
import CPCSC

/// Secure messaging cipher of one token generation, from tag 80 of its 0186 profile.
enum EPass2003Cipher {
    case aes128, tdea

    var blockSize: Int { self == .aes128 ? 16 : 8 }
}

/// The 0186 profile selects AES-128 or two-key TDEA in CBC mode, without the eID's CMAC or per-message
/// encryption IV. See docs/epass2003.md. Only the public transport profile is common to all these tokens.
enum EPass2003Crypto {
    static func crypt(_ data: Data, key: Data, cipher: EPass2003Cipher, decrypt: Bool = false) throws -> Data {
        cipher == .aes128 ? try crypt(data, key: key, decrypt: decrypt) : try tdea(data, key: key, decrypt: decrypt)
    }

    private static func tdea(_ data: Data, key: Data, decrypt: Bool = false) throws -> Data {
        guard key.count == 16, (8...4096).contains(data.count), data.count.isMultiple(of: 8) else {
            throw CryptoError.invalidLength
        }
        var output = [UInt8](repeating: 0, count: data.count)
        let status = c_bac_tdea_cbc(decrypt ? 0 : 1, [UInt8](key + key.prefix(8)), 24,
                                    [UInt8](data), data.count, &output)
        guard status == 0 else { throw CryptoError.cbcFailed(status) }
        return Data(output)
    }

    static func crypt(_ data: Data, key: Data, iv: Data = Data(count: 16), decrypt: Bool = false) throws -> Data {
        guard key.count == 16, iv.count == 16, (16...4096).contains(data.count),
              data.count.isMultiple(of: 16) else { throw CryptoError.invalidLength }
        var output = [UInt8](repeating: 0, count: data.count)
        let status = c_epass_aes_cbc(decrypt ? 0 : 1, [UInt8](key), key.count,
                                     [UInt8](iv), [UInt8](data), data.count, &output)
        guard status == 0 else { throw CryptoError.cbcFailed(status) }
        return Data(output)
    }

    /// Handshake cryptograms: the final block of the full cipher with a zero IV, in both profiles.
    static func cryptogram(_ message: Data, key: Data, cipher: EPass2003Cipher) throws -> Data {
        let blocks = try crypt(AES.iso9797Pad(message, blockSize: cipher.blockSize), key: key, cipher: cipher)
        return Data(blocks.suffix(cipher.blockSize).prefix(8))
    }

    /// Protected messages. AES keeps the final CBC block. TDEA uses the ISO 9797-1 algorithm 3 retail MAC:
    /// single DES with the first key half up to the final block, then TDEA. The counter is the IV.
    static func mac(_ message: Data, key: Data, counter: Data, cipher: EPass2003Cipher) throws -> Data {
        guard counter.count == cipher.blockSize else { throw CryptoError.invalidLength }
        let padded = AES.iso9797Pad(message, blockSize: cipher.blockSize)
        if cipher == .aes128 { return Data(try crypt(padded, key: key, iv: counter).suffix(16).prefix(8)) }
        var blocks = AES.xorBytes(Data(padded.prefix(8)), counter) + padded.dropFirst(8)
        if blocks.count > 8 {
            let k1 = Data(key.prefix(8))
            let prior = try tdea(Data(blocks.dropLast(8)), key: k1 + k1)
            blocks = AES.xorBytes(Data(blocks.suffix(8)), Data(prior.suffix(8)))
        }
        return try tdea(blocks, key: key)
    }

    static func check(_ actual: Data, against expected: Data) throws {
        guard actual.count == 8, expected.count == 8 else { throw CardError.macVerificationFailed }
        var difference: UInt8 = 0
        for (a, b) in zip(actual, expected) { difference |= a ^ b }
        guard difference == 0 else { throw CardError.macVerificationFailed }
    }

    /// OpenSC's external-key method, reference 1. Only the synthetic vector is independently
    /// reproducible for this step. The PIN exchange in the Windows capture was redacted.
    static func answer(challenge: Data, pin: String) throws -> Data {
        guard challenge.count == 8, ExperimentalTokens.acceptsPIN(pin) else {
            throw CardError.signFailed("Unsupported ePass2003 PIN or challenge format")
        }
        var output = [UInt8](repeating: 0, count: 8)
        let status = pin.withCString { pointer in
            c_epass_answer(UnsafeRawPointer(pointer).assumingMemoryBound(to: UInt8.self), pin.utf8.count,
                           [UInt8](challenge), &output)
        }
        guard status == 0 else {
            throw CardError.signFailed("ePass2003 challenge response unavailable")
        }
        return Data(output)
    }

    /// The 24-byte material the holder-change write (INS E5) carries for the new PIN:
    /// SHA-1 of the raw value plus its big-endian byte count. Wipe the result after use.
    static func pinHash(_ pin: String) throws -> Data {
        guard ExperimentalTokens.acceptsPIN(pin) else {
            throw CardError.signFailed("Unsupported ePass2003 PIN format")
        }
        var output = [UInt8](repeating: 0, count: 24)
        let status = pin.withCString { pointer in
            c_epass_pin_hash(UnsafeRawPointer(pointer).assumingMemoryBound(to: UInt8.self), pin.utf8.count, &output)
        }
        guard status == 0 else {
            throw CardError.signFailed("ePass2003 PIN digest unavailable")
        }
        return Data(output)
    }
}

/// One live connection, one counter increment per command/response pair. Any failure ends the session.
final class EPass2003Channel {
    static let atr = Data(hex: "3B9F958131FE9F006646530540081871DF000000000053")
    /// Same CardFS layout with the TDEA transport profile, seen on a token with an MDQSign certificate.
    static let tdeaATR = Data(hex: "3B9F958131FE9F006646530540301871DF00000000006B")
    static func supports(atr: Data?) -> Bool { atr == Self.atr || atr == tdeaATR }

    private let transport: CardTransport
    private let cipher: EPass2003Cipher
    private var key: Data
    private var counter: Data
    private var ready = true

    init(transport: CardTransport) throws {
        var rng = SystemRandomNumberGenerator()
        let host = Data((0..<8).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
        let atr = transport.atr
        guard Self.supports(atr: atr) else { throw CardError.cardChanged }
        let profile = try transport.transmit(Data(hex: "00CA018600"))
        guard let cipher = Self.cipher(profile: profile), cipher == (atr == Self.atr ? .aes128 : .tdea) else {
            throw CardError.signFailed("Unsupported ePass2003 secure messaging profile")
        }
        let response = try transport.transmit(Data(hex: "8050000008") + host)
        let setup = try Self.handshake(host: host, response: response, cipher: cipher)
        let result = try transport.transmit(setup.command)
        guard result == Data([0x90, 0]) else { throw CardError.macVerificationFailed }
        self.transport = transport
        self.cipher = cipher
        key = setup.key
        counter = Data(setup.command.suffix(8)) + Data(count: cipher.blockSize - 8)
    }

    /// Tag 80 selects the cipher. The TDEA generation appends tags 85 (10 bytes, not interpreted), 86 and 87.
    static func cipher(profile: Data) -> EPass2003Cipher? {
        let bytes = Data(profile)
        guard bytes.count >= 19, bytes[3...4] == Data(hex: "8102"),
              bytes[7..<17] == Data(hex: "82010083020000840101"), bytes.suffix(2) == Data([0x90, 0]) else { return nil }
        if bytes.count == 19, bytes.prefix(3) == Data(hex: "800101") { return .aes128 }
        if bytes.count == 37, bytes.prefix(3) == Data(hex: "800100"), bytes[17..<19] == Data(hex: "850A"),
           bytes[29..<35] == Data(hex: "860100870101") { return .tdea }
        return nil
    }

    deinit {
        key.resetBytes(in: 0..<key.count)
        counter.resetBytes(in: 0..<counter.count)
    }

    static func handshake(host: Data, response: Data,
                          cipher: EPass2003Cipher = .aes128) throws -> (command: Data, key: Data) {
        guard host.count == 8, response.count == 30, response.suffix(2) == Data([0x90, 0]) else {
            throw CardError.cardNotResponding
        }
        let card = Data(response.dropFirst(12).prefix(8))
        var input = Data(card.suffix(4))
        input.append(host.prefix(4))
        input.append(card.prefix(4))
        input.append(host.suffix(4))
        // The published ePass2003 transport key is the same for encryption and MAC.
        let transport = Data(UInt8(1)...UInt8(16))
        // ECB: AES derives the key as one block, TDEA as two independent blocks.
        var key = Data()
        for start in stride(from: 0, to: 16, by: cipher.blockSize) {
            key += try EPass2003Crypto.crypt(input.subdata(in: start..<(start + cipher.blockSize)),
                                             key: transport, cipher: cipher)
        }
        try EPass2003Crypto.check(Data(response.dropFirst(20).prefix(8)),
                                  against: EPass2003Crypto.cryptogram(host + card, key: key, cipher: cipher))
        var command = Data(hex: "8482030010")
        command += try EPass2003Crypto.cryptogram(card + host, key: key, cipher: cipher)
        command += try EPass2003Crypto.cryptogram(command, key: key, cipher: cipher)
        return (command, key)
    }

    /// Le is absent for external authentication and MSE, zero for SELECT and the RSA operation.
    /// `cla` is 0x0C for ISO commands; the proprietary key write (INS E5) uses 0x8C, as captured.
    /// Empty data with no Le is the case-1 remaining probe.
    func send(_ ins: UInt8, _ p1: UInt8, _ p2: UInt8, data: Data = Data(), le: UInt16? = nil,
              cla: UInt8 = 0x0C) throws -> Data {
        guard ready else { throw CardError.cardNotResponding }
        ready = false
        for i in counter.indices.reversed() {
            counter[i] &+= 1
            if counter[i] != 0 { break }
        }
        let command = try Self.wrap(header: Data([cla, ins, p1, p2]), data: data, le: le, key: key, counter: counter,
                                    cipher: cipher)
        let response = try transport.transmit(command)
        let result: Data
        do {
            result = try Self.unwrap(response, key: key, counter: counter, cipher: cipher)
        } catch CardError.apduError(let status) {
            // unwrap verifies the MAC and counter before reporting a card status, so an
            // authenticated refusal (e.g. the probe's 63Cx) leaves the session in sync.
            ready = true
            throw CardError.apduError(status)
        }
        ready = true
        return result
    }

    static func wrap(header: Data, data: Data, le: UInt16?, key: Data, counter: Data,
                     cipher: EPass2003Cipher = .aes128) throws -> Data {
        guard header.count == 4, data.count <= 256 else { throw CryptoError.invalidLength }
        var objects = Data()
        if !data.isEmpty {
            let encrypted = try EPass2003Crypto.crypt(AES.iso9797Pad(data, blockSize: cipher.blockSize),
                                                      key: key, cipher: cipher)
            objects += DER.tlv(0x87, Data([1]) + encrypted)
        }
        var tail = Data()
        if let le {
            if le > 255 { tail.append(UInt8(le >> 8)) }
            tail.append(UInt8(truncatingIfNeeded: le))
            objects += DER.tlv(0x97, tail)
        }
        let tag = try EPass2003Crypto.mac(AES.iso9797Pad(header, blockSize: cipher.blockSize) + objects,
                                          key: key, counter: counter, cipher: cipher)
        objects += DER.tlv(0x8E, tag)
        // ISO 7816 requires Lc and outer Le to use the same short/extended format.
        // DO97 keeps the original expected length; its encoding is authenticated separately.
        var result = header
        let extended = objects.count > 255 || (le ?? 0) > 255
        if extended { result += [0, UInt8(objects.count >> 8)] }
        result.append(UInt8(truncatingIfNeeded: objects.count))
        result.append(objects)
        if extended, tail.count == 1 { result.append(0) }
        result.append(tail)
        return result
    }

    static func unwrap(_ response: Data, key: Data, counter: Data,
                       cipher: EPass2003Cipher = .aes128) throws -> Data {
        // Fixed trailer: authenticated 99 02 SW, then 8E 08 tag, then the identical transport SW.
        guard (16...2048).contains(response.count) else { throw CardError.macVerificationFailed }
        let trailer = Data(response.suffix(16))
        guard trailer.prefix(2) == Data([0x99, 2]), trailer[4] == 0x8E, trailer[5] == 8,
              trailer[2] == trailer[14], trailer[3] == trailer[15] else { throw CardError.macVerificationFailed }
        let expected = try EPass2003Crypto.mac(Data(response.dropLast(12)), key: key, counter: counter, cipher: cipher)
        try EPass2003Crypto.check(Data(trailer[6..<14]), against: expected)
        let sw = UInt16(trailer[2]) << 8 | UInt16(trailer[3])
        guard sw == 0x9000 else { throw CardError.apduError(sw) }
        let object = Data(response.dropLast(16))
        if object.isEmpty { return Data() }
        let field = try DER.element(object, at: 0)
        guard field.tag == 0x87, field.range.upperBound == object.count, field.content.count > cipher.blockSize,
              object[field.content.lowerBound] == 1 else { throw CardError.macVerificationFailed }
        let plain = try EPass2003Crypto.crypt(Data(object[field.content.dropFirst()]), key: key,
                                              cipher: cipher, decrypt: true)
        guard let end = plain.lastIndex(where: { $0 != 0 }), plain[end] == 0x80,
              plain.count - end <= cipher.blockSize else {
            throw CardError.macVerificationFailed
        }
        return Data(plain.prefix(end))
    }
}
