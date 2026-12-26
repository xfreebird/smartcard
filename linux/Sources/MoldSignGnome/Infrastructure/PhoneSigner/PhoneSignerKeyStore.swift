import CLibSecret
import Foundation
import MoldSignKit

/// This computer's phone-signer identity and the phones it is paired with (spec/phone-signer.md, PS-12).
///
/// The private key authenticates the computer to its phones; it never signs documents and gives no access
/// to a card or a PIN. It is kept by the Secret Service (GNOME Keyring, KWallet), like the saved PINs.
/// Paired phones are public material (key, name, last announced certificate) in a JSON file.
///
/// The Secret Service is asked over D-Bus and may show an unlock prompt: `prepare` does that off the main
/// thread, and `identity()` only answers from memory. Call `prepare` before Bluetooth or a connection code
/// needs the key.
final class PhoneSignerKeyStore: PhoneSignerPeerStoring, PhoneSignerKeyPreparing, @unchecked Sendable {
    static let schemaName = "md.moldsign.phone-signer"

    private enum Stored { case found(Data), missing, unavailable }

    private let schema: UnsafeMutablePointer<SecretSchema>
    private let peersURL: URL
    private let queue = DispatchQueue(label: "md.moldsign.phone-signer-key")
    private let lock = NSLock()
    private var cached: PhoneSignerIdentityKey?

    init(peersURL: URL = URL(fileURLWithPath: userDataDir).appendingPathComponent("moldsign/phone-signer.json")) {
        self.peersURL = peersURL
        let types = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, nil)
        g_hash_table_insert(types, g_strdup("kind"), nil)   // SECRET_SCHEMA_ATTRIBUTE_STRING
        schema = secret_schema_newv(Self.schemaName, SECRET_SCHEMA_NONE, types)
        g_hash_table_unref(types)
    }

    deinit { secret_schema_unref(schema) }

    /// Loads the key, creating it on first use, off the main thread; `completion` runs on the main thread.
    /// Without a key (the Secret Service refuses to keep one, or holds one it will not hand over right now)
    /// pairing is unavailable. A key that exists is never replaced because it could not be read; that would
    /// silently undo every pairing.
    func prepare(_ completion: @escaping () -> Void) {
        queue.async { [self] in
            if lock.withLock({ cached }) == nil {
                var key: PhoneSignerIdentityKey?
                switch load() {
                case .found(let stored): key = try? PhoneSignerIdentityKey(rawRepresentation: stored)
                case .unavailable: break
                case .missing:
                    let created = PhoneSignerIdentityKey()
                    if save(created.rawRepresentation) { key = created }
                }
                lock.withLock { cached = key }
            }
            onMain(completion)
        }
    }

    func identity() -> PhoneSignerIdentityKey? { lock.withLock { cached } }

    var peers: [PhoneSignerPeer] {
        guard let data = try? Data(contentsOf: peersURL) else { return [] }
        return (try? JSONDecoder().decode([PhoneSignerPeer].self, from: data)) ?? []
    }

    func save(_ peers: [PhoneSignerPeer]) {
        guard let data = try? JSONEncoder().encode(peers) else { return }
        try? FileManager.default.createDirectory(at: peersURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: peersURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: peersURL.path)
    }

    /// Forgetting the last phone also drops the key, so a later pairing starts from a fresh one.
    func reset() {
        lock.withLock { cached = nil }
        try? FileManager.default.removeItem(at: peersURL)
        queue.async { [self] in
            var error: UnsafeMutablePointer<GError>?
            _ = withAttributes { secret_password_clearv_sync(schema, $0, nil, &error) }
            if let error { g_error_free(error) }
        }
    }

    private func load() -> Stored {
        var error: UnsafeMutablePointer<GError>?
        let secret = withAttributes { secret_password_lookupv_nonpageable_sync(schema, $0, nil, &error) }
        if let error {
            g_error_free(error)
            return .unavailable
        }
        guard let secret else { return .missing }
        defer { secret_password_free(secret) }
        guard let key = Data(base64Encoded: String(cString: secret)) else { return .missing }
        return .found(key)
    }

    private func save(_ key: Data) -> Bool {
        var error: UnsafeMutablePointer<GError>?
        let stored = withAttributes {
            secret_password_storev_sync(schema, $0, nil, "eSemnBun — phone signer key", key.base64EncodedString(), nil, &error)
        }
        if let error { g_error_free(error) }
        return stored != 0
    }

    private func withAttributes<T>(_ body: (OpaquePointer?) -> T) -> T {
        let attributes = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free)
        g_hash_table_insert(attributes, g_strdup("kind"), g_strdup("computer-key"))
        defer { g_hash_table_unref(attributes) }
        return body(attributes)
    }
}

/// Builds the document on the computer and asks the connected phone for the card signature. The phone's
/// owner approves, types the PIN and holds the card there: `pin` and `reader` are not used here.
struct PhoneSignatureProducer: SignatureProducing {
    let service: SigningService
    let session: PhoneSignerComputerSession
    let certificate: Data
    let batch: PhoneSignerBatch
    /// The owner pressed Cancel here: no further document is sent to the phone.
    let cancelled: @Sendable () -> Bool
    let stage: @Sendable (PhoneSignerStage?) -> Void

    func signature(for item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
                   progress: @escaping (SigningService.Step) -> Void) throws -> Data {
        let remote: (Data) throws -> Data = { digestInfo in
            if cancelled() { throw CancellationError() }
            do {
                return try session.signature(for: digestInfo, certificateDER: certificate, batch: batch, stage: stage)
            } catch let failure as PhoneSignerFailure {
                throw failure.cardError
            }
        }
        if let xades = item.format.xades {
            return try service.signXAdES(files: [item.url], format: xades, type: .detached, certificateDER: certificate,
                                         progress: progress, remoteSignature: remote)
        }
        return try service.signPDF(try Data(contentsOf: item.url), certificateDER: certificate, appearance: item.stamp,
                                   reason: item.reason, progress: progress, remoteSignature: remote)
    }
}

/// A key store whose key must be fetched before it is used (the keyring answers over D-Bus).
protocol PhoneSignerKeyPreparing: AnyObject {
    func prepare(_ completion: @escaping () -> Void)
}

/// Set from the main thread, read by the signing queue.
final class PhoneSigningCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isSet: Bool { lock.withLock { cancelled } }
    func set() { lock.withLock { cancelled = true } }
}

/// The phone asked for the PIN: nothing is saved on, or deleted from, this computer.
final class NoPINStore: PINStoring {
    func save(_ pin: String, certID: String, holder: String) throws {}
    func load(certID: String) -> PINLookup { .missing }
    func hasPIN(certID: String) -> Bool { false }
    @discardableResult func delete(certID: String) -> Bool { false }
    func deleteAll() -> Bool { false }
    func availabilityProblem() -> String? { nil }
}

/// The demo's phone list: empty, in memory, without a key (so no connection code can be made).
final class DemoPhoneStore: PhoneSignerPeerStoring {
    private(set) var peers: [PhoneSignerPeer] = []
    func save(_ peers: [PhoneSignerPeer]) { self.peers = peers }
    func identity() -> PhoneSignerIdentityKey? { nil }
    func reset() { peers = [] }
}
