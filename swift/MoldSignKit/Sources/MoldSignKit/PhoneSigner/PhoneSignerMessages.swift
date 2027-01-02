import Foundation

/// Phone signer (spec/phone-signer.md, PS-01): a computer asks a paired phone for one card signature over
/// one DigestInfo. The PIN, the approval and the whole card conversation stay on the phone; the computer
/// builds the document, verifies the returned signature and adds a timestamp when required.
public enum PhoneSigner {
    public static let protocolVersion = 1
    /// Largest plaintext message either side accepts. A full batch of the longest names in four-byte
    /// characters and a signature with its certificate both fit.
    public static let maxMessageBytes = 15 * 1024
    /// The IDP v1 preview has room for a 256 KiB portrait plus 1 KiB of fields and framing.
    static let maxPreviewBytes = 257 * 1024
    /// 12 KiB of base64, with room for the envelope even for an all-slash encoding.
    static let previewChunkBytes = 9 * 1024
    /// Names shown on the phone's approval sheet: bounded so a request cannot grow without limit.
    public static let maxDocuments = 50
    /// Unicode scalars in one document name on the wire; longer names are shortened in the middle.
    public static let maxDocumentNameLength = 64
    /// Unicode scalars in a device name or an origin.
    public static let maxNameLength = 200
    /// One approval and one PIN entry cover a batch for this long without a new signature.
    public static let batchIdleLimit: TimeInterval = 300
    /// Digits of the code the computer shows when a phone connects for the first time.
    public static let pairingCodeLength = 6
    /// Wrong codes a computer accepts for one connection code before it must show a new one.
    public static let pairingCodeAttempts = 3

    /// A display name clipped to what the other side accepts, without control characters. Lengths are
    /// counted in Unicode scalars so every port agrees on them.
    public static func displayName(_ name: String) -> String {
        String(String.UnicodeScalarView(printable(name).prefix(maxNameLength)))
    }

    /// A document name for the approval sheet: the start and the end (with the extension) survive.
    public static func documentName(_ name: String) -> String {
        let scalars = printable(name)
        guard !scalars.isEmpty else { return "-" }
        guard scalars.count > maxDocumentNameLength else { return String(String.UnicodeScalarView(scalars)) }
        let tail = 23, head = maxDocumentNameLength - tail - 1
        // Built step by step: Swift 6.2 (the Linux CI image) cannot infer the mixed slice-and-array sum.
        var shortened = Array(scalars.prefix(head))
        shortened.append("\u{2026}")
        shortened.append(contentsOf: scalars.suffix(tail))
        return String(String.UnicodeScalarView(shortened))
    }

    private static func printable(_ text: String) -> [Unicode.Scalar] {
        text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
    }

    /// Device names are never empty on the wire.
    static func deviceName(_ name: String) -> String {
        let clipped = displayName(name).trimmingCharacters(in: .whitespacesAndNewlines)
        return clipped.isEmpty ? "-" : clipped
    }
}

/// Why a request ended without a signature. The computer maps these onto its existing error copy.
public enum PhoneSignerFailureCode: String, Sendable, CaseIterable {
    /// The owner refused the request on the phone.
    case declined
    /// The owner or the computer cancelled a request that was already approved.
    case cancelled
    /// The phone is in the middle of another card operation.
    case busy
    /// The phone has no card identity selected, or its reader holds no card.
    case noCard
    /// The presented card is not the one the request names. No PIN was sent.
    case cardChanged
    case wrongPIN
    case pinBlocked
    /// The card answered with an error other than the PIN ones.
    case cardError
    /// The card moved away from the phone (NFC) or the reader stopped answering. Never retried automatically.
    case connectionLost
    /// The request breaks the contract (digest form, batch bounds, unknown certificate).
    case invalidRequest
    /// The phone speaks an older protocol.
    case unsupported
    /// Pairing only: the code typed on the phone is not the one the computer shows.
    case wrongCode
}

public struct PhoneSignerFailure: Error, Equatable, Sendable {
    public let code: PhoneSignerFailureCode
    /// Remaining PIN attempts reported by the card (`63Cx`) with `.wrongPIN`; remaining tries of the
    /// connection code with `.wrongCode`.
    public let attemptsLeft: Int?

    public init(_ code: PhoneSignerFailureCode, attemptsLeft: Int? = nil) {
        self.code = code
        self.attemptsLeft = attemptsLeft
    }

    /// The same taxonomy the local card flows raise, so hosts reuse their copy and PIN handling.
    public init(cardError: Error) {
        switch cardError {
        case let failure as PhoneSignerFailure: self = failure
        case is CancellationError: self.init(.cancelled)
        case CardError.wrongPIN(let remaining): self.init(.wrongPIN, attemptsLeft: remaining)
        case CardError.pinBlocked: self.init(.pinBlocked)
        case CardError.cardChanged: self.init(.cardChanged)
        case CardError.noReader, CardError.noCard: self.init(.noCard)
        case CardError.cardNotResponding: self.init(.connectionLost)
        default: self.init(.cardError)
        }
    }

    /// What the computer raises locally for a failure reported by the phone.
    public var cardError: Error {
        switch code {
        case .wrongPIN: return CardError.wrongPIN(remaining: attemptsLeft)
        case .pinBlocked: return CardError.pinBlocked
        case .cardChanged: return CardError.cardChanged
        case .cancelled, .declined: return CancellationError()
        default: return self
        }
    }
}

/// Where the phone is with an approved request; the computer mirrors it as one status line.
public enum PhoneSignerStage: String, Sendable, CaseIterable {
    /// The request is on the phone's screen, waiting for the owner.
    case waitingForApproval
    /// Approved and the PIN is known; the phone now asks for the card.
    case waitingForCard
    /// The card is answering.
    case signing
}

public enum PhoneSignerMessage: Equatable, Sendable {
    /// Computer → phone, first message of every session. Proves the computer's key and names it.
    case hello(name: String, version: Int, ceiSigning: Int? = nil)
    /// Phone → computer: the public certificate this phone signs with, or nil when none is chosen. `token`
    /// names the USB token that holds it; nil is an identity card, or a phone too old to say.
    case identity(certificate: Data?, name: String, supportsPreview: Bool = false, token: TokenFamily? = nil, supportsHUB: Bool = false)
    case hubLogin(id: String)
    case hubRedirect(id: String, destination: String)
    /// A separate, owner-approved card preview. Neither signing nor pairing requests one.
    case previewRequest(id: String, certificateSHA256: String)
    case previewChunk(id: String, certificateSHA256: String, offset: Int, total: Int, bytes: Data)
    /// Computer → phone, pairing only: the computer now shows the connection code; ask the owner for it.
    case pair(name: String)
    /// Phone → computer, pairing only: the code the owner typed.
    case pairingCode(String)
    /// Pairing only. Computer → phone with `nonce`: the code was right, and the nonce proves the computer
    /// fixed it before the phone answered. Phone → computer without: the phone stored the computer.
    case paired(nonce: Data?)
    case sign(PhoneSignerSignRequest)
    case progress(id: String, stage: PhoneSignerStage)
    case signature(id: String, signature: Data, certificate: Data)
    case failure(id: String, failure: PhoneSignerFailure)
    /// Computer → phone: stop the named request (the owner cancelled on the computer).
    case cancel(id: String)
}

public struct PhoneSignerSignRequest: Equatable, Sendable {
    /// Unique per signature; the answer carries it back.
    public let id: String
    /// Requests of one user action share a batch: one approval and one PIN entry, one card presentation each.
    public let batch: String
    /// Position of this request in `documents`.
    public let index: Int
    /// Display names of every document of the batch, identical in each of its requests.
    public let documents: [String]
    /// Web origin when a portal asked through the browser bridge; nil for the owner's own documents.
    public let origin: String?
    /// Lowercase hex SHA-256 of the certificate the computer built the signature for.
    public let certificateSHA256: String
    /// DigestInfo identifying the algorithm and exact digest. Only the forms `PhoneSignerDigestPolicy` accepts.
    public let digestInfo: Data

    public init(id: String = UUID().uuidString, batch: String, index: Int, documents: [String], origin: String? = nil,
                certificateSHA256: String, digestInfo: Data) {
        self.id = id
        self.batch = batch
        self.index = index
        self.documents = documents.prefix(PhoneSigner.maxDocuments).map(PhoneSigner.documentName)
        self.origin = origin.map(PhoneSigner.displayName)
        self.certificateSHA256 = certificateSHA256.lowercased()
        self.digestInfo = digestInfo
    }

    /// The MPass login: one document with SHA-1, for exactly that site. It is the only SHA-1 request
    /// a SafeNet token in the phone answers.
    public var isMPassLogin: Bool {
        origin == "https://mpass.gov.md" && documents.count == 1 && PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha1
    }

    /// Structural rules every phone enforces before showing anything.
    public var isWellFormed: Bool {
        !id.isEmpty && id.utf8.count <= 64 && !batch.isEmpty && batch.utf8.count <= 64
            && !documents.isEmpty && documents.count <= PhoneSigner.maxDocuments
            && documents.indices.contains(index)
            && documents.allSatisfy { !$0.isEmpty && $0.unicodeScalars.count <= PhoneSigner.maxDocumentNameLength }
            && (origin?.unicodeScalars.count ?? 0) <= PhoneSigner.maxNameLength
            && certificateSHA256.count == 64 && certificateSHA256.allSatisfy(\.isHexDigit)
            && (PhoneSignerDigestPolicy.algorithm(of: digestInfo) != nil
                || (origin == nil && PhoneSignerDigestPolicy.ceiDigest(digestInfo) != nil))
    }

    /// A CEI may only sign a local document. Never route SHA-384 to the RSA/token path.
    func matchesProfile(_ certificate: Data) -> Bool {
        RomanianCEIProfile.issued(certificate) == (PhoneSignerDigestPolicy.ceiDigest(digestInfo) != nil)
    }
}

// MARK: - JSON (UTF-8, one object per record)

extension PhoneSignerMessage {
    /// Flat object: every port reads the fields its `type` needs and ignores the rest.
    private struct Wire: Codable {
        var type: String
        var version: Int?
        var ceiSigning: Int?
        var name: String?
        var certificate: String?
        var supportsPreview: Bool?
        var supportsHUB: Bool?
        var destination: String?
        var token: String?
        var offset: Int?
        var total: Int?
        var chunk: String?
        var id: String?
        var batch: String?
        var index: Int?
        var documents: [String]?
        var origin: String?
        var certificateSHA256: String?
        var digestInfo: String?
        var stage: String?
        var signature: String?
        var code: String?
        var attemptsLeft: Int?
        var nonce: String?
    }

    public enum CodingFailure: Error { case malformed, tooLarge }

    public func encoded() throws -> Data {
        var wire: Wire
        switch self {
        case .hello(let name, let version, let ceiSigning):
            wire = Wire(type: "hello"); wire.name = PhoneSigner.deviceName(name); wire.version = version
            wire.ceiSigning = ceiSigning
        case .identity(let certificate, let name, let supportsPreview, let token, let hub):
            wire = Wire(type: "identity"); wire.certificate = certificate?.base64EncodedString()
            wire.token = certificate == nil ? nil : token?.rawValue
            wire.name = PhoneSigner.deviceName(name)
            wire.supportsPreview = supportsPreview ? true : nil
            wire.supportsHUB = hub ? true : nil
        case .hubLogin(let id):
            wire = Wire(type: "hubLogin"); wire.id = id
        case .hubRedirect(let id, let destination):
            guard RomanianHUB.phoneDestination(destination) != nil else { throw CodingFailure.malformed }
            wire = Wire(type: "hubRedirect"); wire.id = id; wire.destination = destination
        case .previewRequest(let id, let hash):
            wire = Wire(type: "previewRequest", id: id, certificateSHA256: hash)
        case .previewChunk(let id, let hash, let offset, let total, let bytes):
            wire = Wire(type: "previewChunk", offset: offset, total: total, chunk: bytes.base64EncodedString(),
                        id: id, certificateSHA256: hash)
        case .pair(let name):
            wire = Wire(type: "pair"); wire.name = PhoneSigner.deviceName(name)
        case .pairingCode(let code):
            wire = Wire(type: "pairCode"); wire.code = code
        case .paired(let nonce):
            wire = Wire(type: "paired"); wire.nonce = nonce?.base64EncodedString()
        case .sign(let request):
            wire = Wire(type: "sign"); wire.id = request.id; wire.batch = request.batch; wire.index = request.index
            wire.documents = request.documents; wire.origin = request.origin
            wire.certificateSHA256 = request.certificateSHA256
            wire.digestInfo = request.digestInfo.base64EncodedString()
        case .progress(let id, let stage):
            wire = Wire(type: "progress"); wire.id = id; wire.stage = stage.rawValue
        case .signature(let id, let signature, let certificate):
            wire = Wire(type: "signature"); wire.id = id; wire.signature = signature.base64EncodedString()
            wire.certificate = certificate.base64EncodedString()
        case .failure(let id, let failure):
            wire = Wire(type: "failure"); wire.id = id; wire.code = failure.code.rawValue
            wire.attemptsLeft = failure.attemptsLeft
        case .cancel(let id):
            wire = Wire(type: "cancel"); wire.id = id
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if case .previewChunk = self { encoder.outputFormatting.insert(.withoutEscapingSlashes) }
        let data = try encoder.encode(wire)
        guard data.count <= PhoneSigner.maxMessageBytes else { throw CodingFailure.tooLarge }
        return data
    }

    public init(encoded data: Data) throws {
        guard data.count <= PhoneSigner.maxMessageBytes else { throw CodingFailure.tooLarge }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw CodingFailure.malformed }
        func bytes(_ value: String?) throws -> Data {
            guard let value, let data = Data(base64Encoded: value) else { throw CodingFailure.malformed }
            return data
        }
        func text(_ value: String?) throws -> String {
            guard let value, !value.isEmpty, value.unicodeScalars.count <= PhoneSigner.maxNameLength else {
                throw CodingFailure.malformed
            }
            return value
        }
        switch wire.type {
        case "hello":
            guard let version = wire.version else { throw CodingFailure.malformed }
            self = .hello(name: try text(wire.name), version: version, ceiSigning: wire.ceiSigning)
        case "identity":
            let certificate = try wire.certificate.map { try bytes($0) }
            // A family this version does not know reads like none: the certificate still signs.
            self = .identity(certificate: certificate, name: try text(wire.name), supportsPreview: wire.supportsPreview == true,
                             token: certificate == nil ? nil : wire.token.flatMap(TokenFamily.init(rawValue:)), supportsHUB: wire.supportsHUB == true)
        case "hubLogin", "hubRedirect":
            let id = try text(wire.id)
            guard UUID(uuidString: id) != nil else { throw CodingFailure.malformed }
            if wire.type == "hubLogin" {
                self = .hubLogin(id: id)
            } else {
                guard let destination = wire.destination, RomanianHUB.phoneDestination(destination) != nil else { throw CodingFailure.malformed }
                self = .hubRedirect(id: id, destination: destination)
            }
        case "previewRequest", "previewChunk":
            let id = try text(wire.id)
            guard id.utf8.count <= 64, let hash = wire.certificateSHA256, hash.utf8.count == 64,
                  hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw CodingFailure.malformed
            }
            if wire.type == "previewRequest" {
                self = .previewRequest(id: id, certificateSHA256: hash)
            } else {
                guard let offset = wire.offset, let total = wire.total else { throw CodingFailure.malformed }
                self = .previewChunk(id: id, certificateSHA256: hash, offset: offset, total: total,
                                     bytes: try bytes(wire.chunk))
            }
        case "pair":
            self = .pair(name: try text(wire.name))
        case "pairCode":
            guard let code = wire.code, code.utf8.count == PhoneSigner.pairingCodeLength,
                  code.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { throw CodingFailure.malformed }
            self = .pairingCode(code)
        case "paired":
            let nonce = try wire.nonce.map { try bytes($0) }
            guard nonce.map({ $0.count == 16 }) ?? true else { throw CodingFailure.malformed }
            self = .paired(nonce: nonce)
        case "sign":
            guard let index = wire.index, let documents = wire.documents, let hash = wire.certificateSHA256 else {
                throw CodingFailure.malformed
            }
            let request = PhoneSignerSignRequest(id: try text(wire.id), batch: try text(wire.batch), index: index,
                                                 documents: documents, origin: wire.origin, certificateSHA256: hash,
                                                 digestInfo: try bytes(wire.digestInfo))
            // Clipping must not turn an oversized request into an acceptable one.
            guard request.documents == documents, request.origin == wire.origin else { throw CodingFailure.malformed }
            self = .sign(request)
        case "progress":
            guard let stage = wire.stage.flatMap(PhoneSignerStage.init(rawValue:)) else { throw CodingFailure.malformed }
            self = .progress(id: try text(wire.id), stage: stage)
        case "signature":
            self = .signature(id: try text(wire.id), signature: try bytes(wire.signature),
                              certificate: try bytes(wire.certificate))
        case "failure":
            // An unknown code from a newer peer still ends the request; it reads as a card error.
            let code = wire.code.flatMap(PhoneSignerFailureCode.init(rawValue:)) ?? .cardError
            self = .failure(id: try text(wire.id), failure: PhoneSignerFailure(code, attemptsLeft: wire.attemptsLeft))
        case "cancel":
            self = .cancel(id: try text(wire.id))
        default:
            throw CodingFailure.malformed
        }
    }
}

/// Complete DigestInfo envelopes on the paired link. RSA tokens and CEI have separate allow-lists.
public enum PhoneSignerDigestPolicy {
    // SHA-384 DigestInfo only on the paired link. The CEI receives just the digest.
    private static let ceiPrefix = Data(hex: "3041300D060960864801650304020205000430")

    static func ceiDigest(_ info: Data) -> Data? {
        guard info.count == ceiPrefix.count + 48, info.starts(with: ceiPrefix) else { return nil }
        return Data(info.suffix(48))
    }

    static func ceiRequest(_ digest: Data) throws -> Data {
        guard digest.count == 48 else { throw PhoneSignerFailure(.invalidRequest) }
        return ceiPrefix + digest
    }

    static let sha256Prefix = Data([0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04,
                                    0x02, 0x01, 0x05, 0x00, 0x04, 0x20])
    static let sha1Prefix = Data([0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00,
                                  0x04, 0x14])

    public static func algorithm(of digestInfo: Data) -> XAdESSigner.DigestAlgorithm? {
        let bytes = Data(digestInfo)
        if bytes.count == sha256Prefix.count + 32, bytes.prefix(sha256Prefix.count) == sha256Prefix { return .sha256 }
        if bytes.count == sha1Prefix.count + 20, bytes.prefix(sha1Prefix.count) == sha1Prefix { return .sha1 }
        return nil
    }

    /// The bare hash inside an accepted DigestInfo.
    public static func digest(of digestInfo: Data) -> Data? {
        guard let algorithm = algorithm(of: digestInfo) else { return nil }
        return Data(Data(digestInfo).suffix(algorithm == .sha1 ? 20 : 32))
    }

    /// Verify the CEI DER signature or the original RSA signature against the requested digest.
    public static func verify(signature: Data, digestInfo: Data, certificateDER: Data) -> Bool {
        if let digest = ceiDigest(digestInfo) {
            return CEISignature.verify(signatureDER: signature, digest: digest, certificate: certificateDER)
        }
        guard let algorithm = algorithm(of: digestInfo), let digest = digest(of: digestInfo) else { return false }
        return RSAVerifier.verify(certDER: certificateDER, digest: digest, signature: signature, algorithm: algorithm)
    }
}
