import Foundation

/// Keep the post-dispatch failures distinct from generic, retryable UI errors.
public enum IDPrimeMPassError: Error, LocalizedError {
    case unavailable, outcomeUnknown, invalidSignature
    #if os(Linux)
    case pinCountLow
    #endif
    #if os(macOS)
    case authenticationFailed
    #endif
    #if os(iOS)
    case mobileUnsupported
    #endif

    public var errorDescription: String? {
        switch self {
        #if os(macOS)
        case .authenticationFailed:
            return "SafeNet authentication failed. A PIN attempt may have been used. Stop and check the token in SafeNet Authentication Client."
        #endif
        case .unavailable:
            return "SafeNet login requires a compatible SafeNet Authentication Client and the MPass option under USB tokens."
        case .outcomeUnknown:
            return "The token may have received the PIN. Stop and check the token before another attempt."
        case .invalidSignature:
            return "The SafeNet signature could not be verified. Sign-in stopped. Check the token before another attempt."
        #if os(Linux)
        case .pinCountLow:
            return "SafeNet Authentication Client reports that few PIN attempts remain. No PIN was sent. Stop and check with your issuer before another attempt."
        #endif
        #if os(iOS)
        case .mobileUnsupported:
            return "MPass requests a signing method this SafeNet token cannot use in the mobile app. No PIN was sent. Choose another MPass login method."
        #endif
        }
    }
}

/// Internal adapter for an installed, independently authorized desktop provider.
/// A binding identifies the provider's exact reader/token/key, and must never leave the process.
protocol IDPrimeMPassProvider {
    func binding(reader: String, certificate: Data) throws -> Data
    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String, binding: Data,
              stillAuthorized: () -> Bool) throws -> Data
}

/// The MPass compatibility operation is narrower than general XAdES signing. Match original
/// fields before the general bridge applies its defaults. Never turn this into a digest fallback.
enum IDPrimeMPassRequest {
    static func matches(_ request: BridgeRequest, contentType: String, requestedFormat: String?,
                        signatureType: String?, hasBatch: Bool) -> Bool {
        request.operation == .signData && request.origin == "https://mpass.gov.md" &&
        request.algorithm == "SHA-1" && contentType == "Text" && requestedFormat == "XAdES-T" &&
        signatureType == "Embedded" && !hasBatch && !request.pinIncluded &&
        !request.remoteCard && !request.contactlessCard && request.inputPaths.isEmpty &&
        request.outputPath == nil && request.documentCount == 1 && (request.contentBytes ?? 0) > 0 &&
        request.requestedCertificateDER?.isEmpty == false
    }
}

/// Single-use approval. The provider never receives caller-supplied bytes or a caller-supplied
/// algorithm. Only the local XAdES writer supplies the digest of its canonical SignedInfo.
final class IDPrimeMPassSelection {
    let reader: String
    let identity: IDPrimeIdentity
    let revision: UInt64
    let binding: Data
    private let lock = NSLock()
    private var used = false

    fileprivate init(reader: String, identity: IDPrimeIdentity, revision: UInt64, binding: Data) {
        self.reader = reader
        self.identity = identity
        self.revision = revision
        self.binding = binding
    }

    fileprivate func consume() throws {
        try lock.withLock {
            guard !used else { throw CardError.cardChanged }
            used = true
        }
    }
}

extension SigningService {
    /// Establish the public binding before consent while holding the service's serial card lock.
    func prepareIDPrimeMPass(reader: String, certificate: Data) throws -> IDPrimeMPassSelection {
        guard let revision = idPrimeMPassRevision, let provider = idPrimeMPassProvider else {
            throw IDPrimeMPassError.unavailable
        }
        return try withCredential(reader: reader, route: .token(.idPrime)) { credential in
            guard case .idPrime(let token) = credential else { throw CardError.cardChanged }
            let identity = try token.releaseForMPass(reader: reader, certificate: certificate)
            guard idPrimeMPassRevision == revision else { throw CardError.cardChanged }
            let binding = try provider.binding(reader: reader, certificate: certificate)
            guard !binding.isEmpty, binding.count <= 4096, idPrimeMPassRevision == revision else {
                throw CardError.cardChanged
            }
            try Task.checkCancellation()
            return IDPrimeMPassSelection(reader: reader, identity: identity, revision: revision, binding: binding)
        }
    }

    func signIDPrimeMPass(_ digestInfo: Data, selection: IDPrimeMPassSelection, pin: String,
                          stillApproved: () -> Bool) throws -> Data {
        try selection.consume()
        let certificate = selection.identity.certificate
        func authorized() -> Bool {
            !Task.isCancelled && idPrimeMPassRevision == selection.revision && stillApproved()
        }
        guard authorized(), let provider = idPrimeMPassProvider, ExperimentalTokens.acceptsSafeNetPIN(pin),
              PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha1,
              PhoneSignerDigestPolicy.digest(of: digestInfo)?.count == 20 else { throw CardError.cardChanged }

        return try withCredential(reader: selection.reader, route: .token(.idPrime)) { credential in
            guard case .idPrime(let token) = credential else { throw CardError.cardChanged }
            let current = try token.releaseForMPass(reader: selection.reader, certificate: certificate)
            guard current == selection.identity, authorized(),
                  try provider.binding(reader: selection.reader, certificate: certificate) == selection.binding,
                  authorized() else { throw CardError.cardChanged }
            let signature = try provider.sign(digestInfo: digestInfo, certificate: certificate, pin: pin,
                                              reader: selection.reader, binding: selection.binding,
                                              stillAuthorized: authorized)
            guard signature.count == current.keyBytes,
                  PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: digestInfo,
                                                 certificateDER: certificate) else {
                throw IDPrimeMPassError.invalidSignature
            }
            guard authorized() else { throw CancellationError() }
            return signature
        }
    }
}
