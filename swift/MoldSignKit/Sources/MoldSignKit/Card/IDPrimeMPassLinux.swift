#if os(Linux)
import CPCSC
import Foundation

/// Only the service's strict MD940/user selection may reach this installed-client adapter.
/// Construction has no side effects. The loader retains its closed system-path/ownership policy.
final class LinuxIDPrimeMPassProvider: IDPrimeMPassProvider {
    private let lock = NSLock()

    private final class Approval {
        let current: () -> Bool
        init(_ current: @escaping () -> Bool) { self.current = current }
    }

    private func checkHost(reader: String, certificate: Data) throws {
        try Task.checkCancellation()
        guard !FileManager.default.fileExists(atPath: "/.flatpak-info"),
              ProcessInfo.processInfo.environment["FLATPAK_ID"] == nil,
              ProcessInfo.processInfo.environment["SNAP"] == nil else { throw IDPrimeMPassError.unavailable }
        guard !reader.isEmpty, !reader.utf8.contains(0), (1...8192).contains(certificate.count),
              try IDPrimeIdentity.signingKeyBytes(certificate) != nil,
              try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
    }

    static func checkResult(_ status: Int32) throws {
        switch status {
        case SAC_OK: return
        case SAC_CHANGED: throw CardError.cardChanged
        case SAC_PIN_REJECTED: throw CardError.signFailed("SafeNet PIN rejected")
        case SAC_PIN_BLOCKED: throw CardError.pinBlocked
        case SAC_PIN_UNKNOWN: throw IDPrimeMPassError.outcomeUnknown
        case SAC_PIN_COUNT_LOW: throw IDPrimeMPassError.pinCountLow
        case SAC_CANCELLED: throw CancellationError()
        default: throw IDPrimeMPassError.unavailable
        }
    }

    static func checkBindingResult(_ status: Int32) throws {
        if status == SAC_PIN_COUNT_LOW { throw IDPrimeMPassError.pinCountLow }
        guard status == SAC_OK else { throw IDPrimeMPassError.unavailable }
    }

    func binding(reader: String, certificate: Data) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        try checkHost(reader: reader, certificate: certificate)
        var selected = sac_mpass_binding()
        defer { c_sac_clear_mpass_binding(&selected) }
        let status = reader.withCString { reader in
            certificate.withUnsafeBytes { der in
                c_sac_idprime_mpass_bind(reader, der.bindMemory(to: UInt8.self).baseAddress, der.count, &selected)
            }
        }
        // Public binding has not sent a PIN; every provider preflight refusal stays pre-PIN.
        try Self.checkBindingResult(status)
        guard selected.key_id_length > 0, selected.key_id_length <= 256 else { throw CardError.cardChanged }
        return withUnsafeBytes(of: &selected) { Data($0) }
    }

    private static func rsaParameters(_ certificate: Data) throws -> (modulus: Data, exponent: Data) {
        guard let size = try IDPrimeIdentity.signingKeyBytes(certificate) else { throw CardError.cardChanged }
        let outer = try ProtectionASN1.parse(certificate).require(0x30, count: 3)
        let tbs = try outer[0].require(0x30)
        guard tbs.count >= 7 else { throw CardError.cardChanged }
        let spki = try tbs[6].require(0x30, count: 2)
        guard spki[1].tag == 3, spki[1].content.first == 0 else { throw CardError.cardChanged }
        let key = try ProtectionASN1.parse(Data(spki[1].content.dropFirst())).require(0x30, count: 2)
        guard key[0].tag == 2, key[0].content.count == size + 1, key[0].content.first == 0,
              key[1].tag == 2, key[1].content == Data([1, 0, 1]) else { throw CardError.cardChanged }
        return (Data(key[0].content.dropFirst()), key[1].content)
    }

    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String, binding: Data,
              stillAuthorized: () -> Bool) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        try checkHost(reader: reader, certificate: certificate)
        guard stillAuthorized() else { throw CancellationError() }
        guard ExperimentalTokens.acceptsSafeNetPIN(pin),
              binding.count == MemoryLayout<sac_mpass_binding>.size,
              PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha1,
              PhoneSignerDigestPolicy.digest(of: digestInfo)?.count == 20 else { throw CardError.cardChanged }
        var selected = sac_mpass_binding()
        _ = withUnsafeMutableBytes(of: &selected) { binding.copyBytes(to: $0) }
        defer { c_sac_clear_mpass_binding(&selected) }
        guard selected.key_id_length > 0, selected.key_id_length <= 256 else { throw CardError.cardChanged }
        let key = try Self.rsaParameters(certificate)
        var temporaryPIN = Array(pin.utf8)
        defer { for index in temporaryPIN.indices { temporaryPIN[index] = 0 } }
        var signature = Data(count: key.modulus.count)
        var length = signature.count
        let status = withoutActuallyEscaping(stillAuthorized) { current in
            let approval = Approval(current)
            return withExtendedLifetime(approval) {
                reader.withCString { reader in
                    certificate.withUnsafeBytes { der in
                        key.modulus.withUnsafeBytes { modulus in
                            key.exponent.withUnsafeBytes { exponent in
                                temporaryPIN.withUnsafeMutableBufferPointer { secret in
                                    digestInfo.withUnsafeBytes { info in
                                        signature.withUnsafeMutableBytes { output in
                                            c_sac_idprime_mpass_sign(reader, &selected,
                                                der.bindMemory(to: UInt8.self).baseAddress, der.count,
                                                modulus.bindMemory(to: UInt8.self).baseAddress, modulus.count,
                                                exponent.bindMemory(to: UInt8.self).baseAddress, exponent.count,
                                                secret.baseAddress, secret.count, info.bindMemory(to: UInt8.self).baseAddress, info.count,
                                                output.bindMemory(to: UInt8.self).baseAddress, &length,
                                                Unmanaged.passUnretained(approval).toOpaque()) { context in
                                                    guard let context else { return 0 }
                                                    return Unmanaged<Approval>.fromOpaque(context).takeUnretainedValue().current() ? 1 : 0
                                                }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        try Self.checkResult(status)
        guard stillAuthorized() else { throw CancellationError() }
        guard length == signature.count else { throw IDPrimeMPassError.invalidSignature }
        // The service independently verifies the RSA signature against the exact selected certificate.
        return signature
    }
}
#endif
