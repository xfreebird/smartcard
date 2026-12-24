import Foundation
import CPCSC

/// The 17-byte 0186 profile uses AES-128 CBC, without the eID's CMAC or per-message encryption IV.
/// See docs/epass2003.md. Only the public transport profile is common to all these tokens.
enum EPass2003Crypto {
    static func crypt(_ data: Data, key: Data, iv: Data = Data(count: 16), decrypt: Bool = false) throws -> Data {
        guard key.count == 16, iv.count == 16, (16...4096).contains(data.count),
              data.count.isMultiple(of: 16) else { throw CryptoError.invalidLength }
        var output = [UInt8](repeating: 0, count: data.count)
        let status = c_epass_aes_cbc(decrypt ? 0 : 1, [UInt8](key), key.count,
                                     [UInt8](iv), [UInt8](data), data.count, &output)
        guard status == 0 else { throw CryptoError.cbcFailed(status) }
        return Data(output)
    }

    static func mac(_ message: Data, key: Data, iv: Data = Data(count: 16)) throws -> Data {
        let blocks = try crypt(AES.iso9797Pad(message), key: key, iv: iv)
        return Data(blocks.suffix(16).prefix(8))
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
        guard challenge.count == 8, (4...16).contains(pin.utf8.count),
              pin.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) else {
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
}

/// One live connection, one counter increment per command/response pair. Any failure ends the session.
final class EPass2003Channel {
    static let atr = Data(hex: "3B9F958131FE9F006646530540081871DF000000000053")
    private let transport: CardTransport
    private var key: Data
    private var counter: Data
    private var ready = true

    init(transport: CardTransport) throws {
        var rng = SystemRandomNumberGenerator()
        let host = Data((0..<8).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
        guard transport.atr == Self.atr else { throw CardError.cardChanged }
        let profile = try transport.transmit(Data(hex: "00CA018600"))
        guard profile.count == 19, profile.prefix(5) == Data(hex: "8001018102"),
              profile.suffix(12) == Data(hex: "820100830200008401019000") else {
            throw CardError.signFailed("Unsupported ePass2003 secure messaging profile")
        }
        let response = try transport.transmit(Data(hex: "8050000008") + host)
        let setup = try Self.handshake(host: host, response: response)
        let result = try transport.transmit(setup.command)
        guard result == Data([0x90, 0]) else { throw CardError.macVerificationFailed }
        self.transport = transport
        key = setup.key
        counter = Data(setup.command.suffix(8)) + Data(count: 8)
    }

    deinit {
        key.resetBytes(in: 0..<key.count)
        counter.resetBytes(in: 0..<counter.count)
    }

    static func handshake(host: Data, response: Data) throws -> (command: Data, key: Data) {
        guard host.count == 8, response.count == 30, response.suffix(2) == Data([0x90, 0]) else {
            throw CardError.cardNotResponding
        }
        let card = Data(response.dropFirst(12).prefix(8))
        var input = Data(card.suffix(4))
        input.append(host.prefix(4))
        input.append(card.prefix(4))
        input.append(host.suffix(4))
        // The published ePass2003 transport key is the same for encryption and MAC.
        let key = try EPass2003Crypto.crypt(input, key: Data(UInt8(1)...UInt8(16)))
        try EPass2003Crypto.check(Data(response.dropFirst(20).prefix(8)),
                                  against: EPass2003Crypto.mac(host + card, key: key))
        var command = Data(hex: "8482030010")
        command += try EPass2003Crypto.mac(card + host, key: key)
        command += try EPass2003Crypto.mac(command, key: key)
        return (command, key)
    }

    /// Le is absent for external authentication and MSE, zero for SELECT and the RSA operation.
    func send(_ ins: UInt8, _ p1: UInt8, _ p2: UInt8, data: Data = Data(), le: UInt16? = nil) throws -> Data {
        guard ready else { throw CardError.cardNotResponding }
        ready = false
        for i in counter.indices.reversed() {
            counter[i] &+= 1
            if counter[i] != 0 { break }
        }
        let command = try Self.wrap(header: Data([0x0C, ins, p1, p2]), data: data, le: le, key: key, counter: counter)
        let response = try transport.transmit(command)
        let result = try Self.unwrap(response, key: key, counter: counter)
        ready = true
        return result
    }

    static func wrap(header: Data, data: Data, le: UInt16?, key: Data, counter: Data) throws -> Data {
        guard header.count == 4, data.count <= 256, !data.isEmpty || le != nil else { throw CryptoError.invalidLength }
        var objects = Data()
        if !data.isEmpty {
            let encrypted = try EPass2003Crypto.crypt(AES.iso9797Pad(data), key: key)
            objects += DER.tlv(0x87, Data([1]) + encrypted)
        }
        var tail = Data()
        if let le {
            if le > 255 { tail.append(UInt8(le >> 8)) }
            tail.append(UInt8(truncatingIfNeeded: le))
            objects += DER.tlv(0x97, tail)
        }
        let tag = try EPass2003Crypto.mac(AES.iso9797Pad(header) + objects, key: key, iv: counter)
        objects += DER.tlv(0x8E, tag)
        var result = header
        if objects.count > 255 { result += [0, UInt8(objects.count >> 8)] }
        result.append(UInt8(truncatingIfNeeded: objects.count))
        result.append(objects)
        result.append(tail)
        return result
    }

    static func unwrap(_ response: Data, key: Data, counter: Data) throws -> Data {
        // Fixed trailer: authenticated 99 02 SW, then 8E 08 tag, then the identical transport SW.
        guard (16...2048).contains(response.count) else { throw CardError.macVerificationFailed }
        let trailer = Data(response.suffix(16))
        guard trailer.prefix(2) == Data([0x99, 2]), trailer[4] == 0x8E, trailer[5] == 8,
              trailer[2] == trailer[14], trailer[3] == trailer[15] else { throw CardError.macVerificationFailed }
        let expected = try EPass2003Crypto.mac(Data(response.dropLast(12)), key: key, iv: counter)
        try EPass2003Crypto.check(Data(trailer[6..<14]), against: expected)
        let sw = UInt16(trailer[2]) << 8 | UInt16(trailer[3])
        guard sw == 0x9000 else { throw CardError.apduError(sw) }
        let object = Data(response.dropLast(16))
        if object.isEmpty { return Data() }
        let field = try DER.element(object, at: 0)
        guard field.tag == 0x87, field.range.upperBound == object.count, field.content.count >= 17,
              object[field.content.lowerBound] == 1 else { throw CardError.macVerificationFailed }
        let plain = try EPass2003Crypto.crypt(Data(object[field.content.dropFirst()]), key: key, decrypt: true)
        guard let end = plain.lastIndex(where: { $0 != 0 }), plain[end] == 0x80, plain.count - end <= 16 else {
            throw CardError.macVerificationFailed
        }
        return Data(plain.prefix(end))
    }
}
