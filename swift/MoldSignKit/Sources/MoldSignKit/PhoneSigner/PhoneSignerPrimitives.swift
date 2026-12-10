import Foundation
import CPCSC
#if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
import CryptoKit
#endif

// The five primitives of the phone-signer link (spec/phone-signer.md §3) behind one small surface:
// CryptoKit on Apple, OpenSSL through the C shim on Linux and in MOLDSIGN_PORTABLE test builds (PS-12).
// Everything above this file is the same code on every platform; spec/vectors/phone-signer.json checks
// that both backends, and the Kotlin and C# ports, produce the same bytes.

/// A P-256 private key used for key agreement only.
struct PhoneSignerECKey: @unchecked Sendable {
    #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
    private let key: P256.KeyAgreement.PrivateKey

    init() { key = P256.KeyAgreement.PrivateKey() }

    /// `rawRepresentation`: the 32-byte scalar.
    init(rawRepresentation: Data) throws {
        guard let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: rawRepresentation) else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        self.key = key
    }

    var rawRepresentation: Data { key.rawRepresentation }

    /// Compressed point, 33 bytes.
    var publicPoint: Data { key.publicKey.compressedRepresentation }

    /// Raw ECDH x coordinate (32 bytes), the form every platform library returns.
    func agree(with point: Data) throws -> Data {
        guard point.count == 33, let other = try? P256.KeyAgreement.PublicKey(compressedRepresentation: point) else {
            throw PhoneSignerHandshakeFailure.malformed
        }
        guard let secret = try? key.sharedSecretFromKeyAgreement(with: other) else {
            throw PhoneSignerHandshakeFailure.authenticationFailed
        }
        return secret.withUnsafeBytes { Data($0) }
    }
    #else
    let rawRepresentation: Data
    let publicPoint: Data

    init() {
        var scalar = [UInt8](repeating: 0, count: 32), point = [UInt8](repeating: 0, count: 33)
        // Only a broken random source or a missing libcrypto can fail here; no key must come out of that.
        precondition(c_p256_generate(&scalar, &point) == 0, "P-256 key generation failed")
        rawRepresentation = Data(scalar)
        publicPoint = Data(point)
    }

    init(rawRepresentation: Data) throws {
        let scalar = [UInt8](rawRepresentation)
        var point = [UInt8](repeating: 0, count: 33)
        guard scalar.count == 32, c_p256_public(scalar, &point) == 0 else { throw PhoneSignerHandshakeFailure.malformed }
        self.rawRepresentation = Data(scalar)
        publicPoint = Data(point)
    }

    func agree(with point: Data) throws -> Data {
        let other = [UInt8](point)
        guard other.count == 33, c_p256_valid_point(other) == 0 else { throw PhoneSignerHandshakeFailure.malformed }
        var shared = [UInt8](repeating: 0, count: 32)
        guard c_p256_agree([UInt8](rawRepresentation), other, &shared) == 0 else {
            throw PhoneSignerHandshakeFailure.authenticationFailed
        }
        return Data(shared)
    }
    #endif
}

enum PhoneSignerPrimitives {
    /// True for a compressed point (33 bytes) on the curve.
    static func isPoint(_ compressed: Data) -> Bool {
        guard compressed.count == 33 else { return false }
        #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
        return (try? P256.KeyAgreement.PublicKey(compressedRepresentation: compressed)) != nil
        #else
        return c_p256_valid_point([UInt8](compressed)) == 0
        #endif
    }

    static func sha256(_ data: Data) -> Data {
        #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
        return Data(SHA256.hash(data: data))
        #else
        var digest = [UInt8](repeating: 0, count: 32)
        let bytes = [UInt8](data)
        c_sha256(bytes, bytes.count, &digest)
        return Data(digest)
        #endif
    }

    /// HKDF-SHA256 (RFC 5869), extract and expand.
    static func hkdf(_ material: Data, salt: Data, info: Data, count: Int) -> Data {
        #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: material), salt: salt, info: info,
                                      outputByteCount: count).withUnsafeBytes { Data($0) }
        #else
        var output = [UInt8](repeating: 0, count: count)
        let (key, saltBytes, infoBytes) = ([UInt8](material), [UInt8](salt), [UInt8](info))
        precondition(c_hkdf_sha256(key, key.count, saltBytes, saltBytes.count, infoBytes, infoBytes.count,
                                   &output, count) == 0, "HKDF failed")
        return Data(output)
        #endif
    }

    static func hmac(key: Data, _ data: Data) -> Data {
        #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
        return Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
        #else
        var output = [UInt8](repeating: 0, count: 32)
        let (keyBytes, bytes) = ([UInt8](key), [UInt8](data))
        precondition(c_hmac_sha256(keyBytes, keyBytes.count, bytes, bytes.count, &output) == 0, "HMAC failed")
        return Data(output)
        #endif
    }

    /// AES-256-GCM; returns ciphertext ‖ tag (16 bytes).
    static func seal(_ plaintext: Data, key: Data, nonce: Data, authenticating: Data) throws -> Data {
        guard key.count == 32, nonce.count == 12 else { throw PhoneSignerHandshakeFailure.malformed }
        #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
        let box = try CryptoKit.AES.GCM.seal(plaintext, using: SymmetricKey(data: key),
                                             nonce: try CryptoKit.AES.GCM.Nonce(data: nonce), authenticating: authenticating)
        return box.ciphertext + box.tag
        #else
        let (plain, aad) = ([UInt8](plaintext), [UInt8](authenticating))
        var output = [UInt8](repeating: 0, count: plain.count + 16)
        guard c_aes256_gcm_seal([UInt8](key), [UInt8](nonce), aad, aad.count, plain, plain.count, &output) == 0 else {
            throw PhoneSignerHandshakeFailure.authenticationFailed
        }
        return Data(output)
        #endif
    }

    /// Throws `authenticationFailed` when `sealed` (ciphertext ‖ tag) does not open.
    static func open(_ sealed: Data, key: Data, nonce: Data, authenticating: Data) throws -> Data {
        let bytes = Data(sealed)
        guard key.count == 32, nonce.count == 12, bytes.count >= 16 else {
            throw PhoneSignerHandshakeFailure.authenticationFailed
        }
        #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
        guard let gcmNonce = try? CryptoKit.AES.GCM.Nonce(data: nonce),
              let box = try? CryptoKit.AES.GCM.SealedBox(nonce: gcmNonce, ciphertext: bytes.dropLast(16), tag: bytes.suffix(16)),
              let plaintext = try? CryptoKit.AES.GCM.open(box, using: SymmetricKey(data: key),
                                                          authenticating: authenticating) else {
            throw PhoneSignerHandshakeFailure.authenticationFailed
        }
        return plaintext
        #else
        let (input, aad) = ([UInt8](bytes), [UInt8](authenticating))
        // One spare byte: an empty plaintext still needs a valid pointer.
        var output = [UInt8](repeating: 0, count: input.count - 16 + 1)
        guard c_aes256_gcm_open([UInt8](key), [UInt8](nonce), aad, aad.count, input, input.count, &output) == 0 else {
            throw PhoneSignerHandshakeFailure.authenticationFailed
        }
        return Data(output.prefix(input.count - 16))
        #endif
    }

    static func random(_ count: Int) -> Data {
        #if canImport(CryptoKit) && !MOLDSIGN_PORTABLE
        return SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) }
        #else
        var output = [UInt8](repeating: 0, count: count)
        precondition(c_random_bytes(&output, count) == 0, "No random bytes")
        return Data(output)
        #endif
    }
}
