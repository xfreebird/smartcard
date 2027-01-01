import Foundation
import CEICrypto

enum CEIPrimitives {
    static func hash(_ input: Data, bits: UInt32) throws -> Data {
        guard [160, 256, 384].contains(bits) else { throw RomanianCEIError.invalidInput }
        var output = [UInt8](repeating: 0, count: Int(bits / 8))
        let ok = input.withUnsafeBytes { esb_cei_hash($0.bindMemory(to: UInt8.self).baseAddress, input.count, bits, &output) }
        guard ok == 1 else { throw RomanianCEIError.cryptographyFailed }
        return Data(output)
    }

    static func aes(_ input: Data, key: Data, iv: Data?, encrypt: Bool) throws -> Data {
        guard [16, 24, 32].contains(key.count), !input.isEmpty, input.count % 16 == 0,
              iv == nil ? input.count == 16 : iv?.count == 16 else { throw RomanianCEIError.invalidInput }
        var output = [UInt8](repeating: 0, count: input.count + 16)
        let ok = key.withUnsafeBytes { k in input.withUnsafeBytes { bytes in
            if let iv {
                return iv.withUnsafeBytes { vector in
                    esb_cei_aes(k.bindMemory(to: UInt8.self).baseAddress, key.count,
                                vector.bindMemory(to: UInt8.self).baseAddress,
                                bytes.bindMemory(to: UInt8.self).baseAddress, input.count, &output, encrypt ? 1 : 0)
                }
            }
            return esb_cei_aes(k.bindMemory(to: UInt8.self).baseAddress, key.count, nil,
                               bytes.bindMemory(to: UInt8.self).baseAddress, input.count, &output, encrypt ? 1 : 0)
        } }
        guard ok == 1 else { throw RomanianCEIError.cryptographyFailed }
        return Data(output.prefix(input.count))
    }

    static func cmac(_ input: Data, key: Data) throws -> Data {
        guard [16, 24, 32].contains(key.count) else { throw RomanianCEIError.invalidInput }
        var output = [UInt8](repeating: 0, count: 16)
        let ok = key.withUnsafeBytes { k in input.withUnsafeBytes { bytes in
            esb_cei_cmac(k.bindMemory(to: UInt8.self).baseAddress, key.count,
                         bytes.bindMemory(to: UInt8.self).baseAddress, input.count, &output)
        } }
        guard ok == 1 else { throw RomanianCEIError.cryptographyFailed }
        return Data(output)
    }

    static func equal(_ left: Data, _ right: Data) -> Bool {
        guard !left.isEmpty, left.count == right.count else { return false }
        return left.withUnsafeBytes { a in right.withUnsafeBytes { b in
            esb_cei_equal(a.bindMemory(to: UInt8.self).baseAddress, b.bindMemory(to: UInt8.self).baseAddress, left.count) == 1
        } }
    }
}

/// Owns only the ephemeral EC state. No private scalar or mapped generator crosses the C boundary.
final class PACEAgreement {
    private let context: OpaquePointer
    init(parameterID: UInt8) throws {
        guard let context = esb_cei_ec_new(UInt32(parameterID)) else { throw RomanianCEIError.unsupportedPACE }
        self.context = context
    }
    deinit { esb_cei_ec_free(context) }

    func publicPoint() throws -> Data {
        var output = [UInt8](repeating: 0, count: 97), length = output.count
        guard esb_cei_ec_public(context, &output, &length) == 1 else { throw RomanianCEIError.cryptographyFailed }
        return Data(output.prefix(length))
    }
    func map(nonce: Data, peer: Data) throws {
        let ok = nonce.withUnsafeBytes { n in peer.withUnsafeBytes { p in
            esb_cei_ec_map(context, n.bindMemory(to: UInt8.self).baseAddress, nonce.count,
                           p.bindMemory(to: UInt8.self).baseAddress, peer.count)
        } }
        guard ok == 1 else { throw RomanianCEIError.invalidResponse }
    }
    func sharedSecret(peer: Data) throws -> Data {
        var output = [UInt8](repeating: 0, count: 48), length = output.count
        let ok = peer.withUnsafeBytes {
            esb_cei_ec_shared(context, $0.bindMemory(to: UInt8.self).baseAddress, peer.count, &output, &length)
        }
        defer { _ = output.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        guard ok == 1 else { throw RomanianCEIError.invalidResponse }
        return Data(output.prefix(length))
    }
}
