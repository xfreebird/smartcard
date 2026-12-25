#if os(Linux)
import CPCSC
import Foundation

/// The installed SAC module owns the Java eToken session. The cross-platform
/// driver applies issuer policy and verifies the signature before returning it.
struct LinuxSafeNetClient: SafeNetClientProvider {
    private static func check(_ result: Int32) throws {
        switch result {
        case SAC_OK: return
        case SAC_UNAVAILABLE: throw UnsupportedTokenError(family: .safeNetJava)
        case SAC_CHANGED: throw CardError.cardChanged
        case SAC_PIN_REJECTED: throw CardError.signFailed("SafeNet PIN rejected")
        case SAC_PIN_BLOCKED: throw CardError.pinBlocked
        case SAC_PIN_UNKNOWN:
            throw CardError.signFailed("SafeNet PIN outcome unknown. Stop and check the token before another attempt.")
        default: throw CardError.signFailed("SafeNet eToken operation failed")
        }
    }

    func certificates(reader: String) throws -> [Data] {
        try Task.checkCancellation()
        guard !reader.isEmpty, !reader.utf8.contains(0) else { throw CardError.cardChanged }
        var values = [Data]()
        let status = withUnsafeMutablePointer(to: &values) { target in
            c_sac_certificates(reader, target) { context, bytes, count in
                guard let context, let bytes else { return }
                context.assumingMemoryBound(to: [Data].self).pointee.append(Data(bytes: bytes, count: count))
            }
        }
        try Self.check(status)
        guard Set(values).count == values.count else { throw CardError.cardChanged }
        return values
    }

    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data {
        try Task.checkCancellation()
        guard !reader.isEmpty, !reader.utf8.contains(0), !certificate.isEmpty else { throw CardError.cardChanged }
        guard ExperimentalTokens.acceptsSafeNetClientPIN(pin) else {
            throw CardError.signFailed("Unsupported SafeNet Token Password format")
        }
        guard PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha256 else {
            throw CardError.signFailed("SafeNet eToken requires SHA-256")
        }
        var length = 512
        var signature = Data(count: length)
        var temporaryPIN = Array(pin.utf8)
        let status = temporaryPIN.withUnsafeMutableBufferPointer { secret in
            signature.withUnsafeMutableBytes { output in
                certificate.withUnsafeBytes { der in
                    digestInfo.withUnsafeBytes { info in
                        c_sac_sign(reader, der.bindMemory(to: UInt8.self).baseAddress, der.count,
                                   secret.baseAddress, secret.count, info.bindMemory(to: UInt8.self).baseAddress,
                                   info.count, output.bindMemory(to: UInt8.self).baseAddress, &length)
                    }
                }
            }
        }
        try Self.check(status)
        return signature.prefix(length)
    }
}
#endif
