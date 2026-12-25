#if os(Linux) || os(macOS)
import CPCSC
import Foundation
#if os(macOS)
import Security
#endif

#if os(Linux)
struct LinuxSafeNetClient: SafeNetClientProvider {
    private let client = UnixTokenClient(.safeNet)
    var tokenBinding: Int? { client.tokenBinding }

    func certificates(reader: String) throws -> [Data] {
        try client.certificates(reader: reader)
    }

    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data {
        try client.sign(digestInfo: digestInfo, certificate: certificate, pin: pin, reader: reader)
    }
}
#endif

struct ACSClient: SafeNetClientProvider {
    private let client = UnixTokenClient(.acs)
    var tokenBinding: Int? { client.tokenBinding }

    func certificates(reader: String) throws -> [Data] {
        try client.certificates(reader: reader)
    }

    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data {
        try client.sign(digestInfo: digestInfo, certificate: certificate, pin: pin, reader: reader)
    }
}

/// Both clients use Cryptoki. Each binds its own expected hardware, installed module
/// and PIN policy. The enclosing driver checks issuer trust and verifies the signature.
private final class UnixTokenClient {
    enum Kind { case safeNet, acs }
    private let kind: Kind
    private let lock = NSLock()
    private var binding = sac_binding()

    init(_ kind: Kind) { self.kind = kind }
    deinit { c_sac_clear_binding(&binding) }

    private var module: Int32 { kind == .acs ? SAC_CRYPTOMATE64 : SAC_ETOKEN }
    private var family: TokenFamily { kind == .acs ? .cryptoMate64 : .safeNetJava }
    private var name: String { kind == .acs ? "CryptoMate64" : "SafeNet" }

    // Only a process-local comparison value crosses into the certificate
    // selection. The actual serial lives inside this card transaction.
    var tokenBinding: Int? {
        lock.withLock {
            var hasher = Hasher()
            hasher.combine(module)
            return withUnsafeBytes(of: &binding) { bytes in
                guard bytes.contains(where: { $0 != 0 }) else { return nil }
                hasher.combine(bytes: bytes)
                return hasher.finalize()
            }
        }
    }

    private func checkHost(reader: String) throws {
        try Task.checkCancellation()
        guard !reader.isEmpty, !reader.utf8.contains(0) else { throw CardError.cardChanged }
        guard kind == .acs else { return }
        let unavailable = UnsupportedTokenError(family: .cryptoMate64)
        #if os(macOS)
        // SwiftPM targets do not necessarily inherit the app's APP_STORE flag.
        // Deny sandboxed hosts, including when the entitlement cannot be checked.
        guard let task = SecTaskCreateFromSelf(nil) else { throw unavailable }
        var error: Unmanaged<CFError>?
        let sandbox = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, &error)
        if let error {
            error.release()
            throw unavailable
        }
        guard sandbox == nil || (sandbox as? Bool) == false else { throw unavailable }
        #else
        guard !FileManager.default.fileExists(atPath: "/.flatpak-info"),
              ProcessInfo.processInfo.environment["SNAP"] == nil else { throw unavailable }
        #endif
    }

    private func check(_ result: Int32) throws {
        switch result {
        case SAC_OK: return
        case SAC_UNAVAILABLE: throw UnsupportedTokenError(family: family)
        case SAC_CHANGED: throw CardError.cardChanged
        case SAC_PIN_REJECTED: throw CardError.signFailed("\(name) PIN rejected")
        case SAC_PIN_BLOCKED: throw CardError.pinBlocked
        case SAC_PIN_UNKNOWN:
            throw CardError.signFailed("\(name) PIN outcome unknown. Stop and check the token before another attempt.")
        default: throw CardError.signFailed("\(family.displayName) operation failed")
        }
    }

    func certificates(reader: String) throws -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        try checkHost(reader: reader)
        var values = [Data]()
        let status = withUnsafeMutablePointer(to: &values) { target in
            c_sac_certificates(module, reader, &binding, target) { context, bytes, count in
                guard let context, let bytes else { return }
                context.assumingMemoryBound(to: [Data].self).pointee.append(Data(bytes: bytes, count: count))
            }
        }
        try check(status)
        guard Set(values).count == values.count else { throw CardError.cardChanged }
        return values
    }

    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data {
        lock.lock()
        defer {
            c_sac_clear_binding(&binding)
            lock.unlock()
        }
        try checkHost(reader: reader)
        guard !certificate.isEmpty else { throw CardError.cardChanged }
        guard family.acceptsPIN(pin) else {
            throw CardError.signFailed(kind == .acs ? "Unsupported CryptoMate64 PIN format" : "Unsupported SafeNet Token Password format")
        }
        guard PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha256 else {
            throw CardError.signFailed("\(family.displayName) requires SHA-256")
        }
        var length = 512
        var signature = Data(count: length)
        var temporaryPIN = Array(pin.utf8)
        let status = temporaryPIN.withUnsafeMutableBufferPointer { secret in
            signature.withUnsafeMutableBytes { output in
                certificate.withUnsafeBytes { der in
                    digestInfo.withUnsafeBytes { info in
                        c_sac_sign(module, reader, &binding, der.bindMemory(to: UInt8.self).baseAddress, der.count,
                                   secret.baseAddress, secret.count, info.bindMemory(to: UInt8.self).baseAddress,
                                   info.count, output.bindMemory(to: UInt8.self).baseAddress, &length)
                    }
                }
            }
        }
        try check(status)
        return signature.prefix(length)
    }
}
#endif
