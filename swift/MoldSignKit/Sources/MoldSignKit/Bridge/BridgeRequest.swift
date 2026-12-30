import Foundation

/// What a bridge caller asks for: shown in the consent UI (SEC-02).
public struct BridgeRequest: Sendable {
    /// Local only. A delayed result cannot complete a different prompt with the same certificate.
    public let approvalID = UUID()
    public internal(set) var signedCertificateDER: Data?
    public enum Operation: String, Sendable { case signData, signPDF, signFile }
    public let origin: String?
    public let operation: Operation
    public let documentName: String?
    /// Individual names are retained for the host consent sheet.  Older callers
    /// which only supplied `documentName` remain source-compatible.
    public let documentNames: [String]
    /// Exact request content size, when the bridge receives bytes or can inspect a
    /// local file.  The authorization UI must not claim a size it cannot establish.
    public let contentBytes: Int?
    /// Digest of the exact bytes submitted by a web page, for host consent.
    public internal(set) var contentSHA256: String?
    /// Native clients must show every file and its proposed destination before access.
    public internal(set) var inputPaths: [String]
    public internal(set) var outputPath: String?
    public let format: String?
    /// The caller included a PIN. A native prompt always takes precedence for USB tokens and NFC.
    public let pinIncluded: Bool
    /// An on-demand card requires a native PIN prompt; webpage PIN fields are ignored.
    public internal(set) var requiresNativePIN = false
    /// A native PIN prompt alone does not determine which transport the host selected.
    public internal(set) var contactlessCard = false
    /// Set from a locally discovered certificate. The website cannot opt itself into a token PIN.
    public internal(set) var isEPass2003 = false
    public internal(set) var isIDPrime = false
    /// The local host must name the installed client and require fresh, manual consent.
    /// Only an exact MPass login can set this. Never decoded from caller-supplied fields.
    public internal(set) var usesIDPrimeMPassProvider = false
    /// The gated driver-free native md940 SHA-1 MPass path. Only an exact MPass login can
    /// set this; never decoded from caller-supplied fields.
    public internal(set) var usesNativeIDPrimeMPass = false
    public internal(set) var isSafeNetClient = false
    public internal(set) var isCryptoMateClient = false
    public var isUSBToken: Bool { isEPass2003 || isIDPrime || isSafeNetClient || isCryptoMateClient }
    public internal(set) var usesSignaturePIN = false
    /// Only set for a local token after resolving the request to one exact live credential.
    public internal(set) var tokenCertificateDER: Data?
    public internal(set) var tokenReader: String?
    var requestedCertificateDER: Data?
    /// Requested digest ("SHA-1" / "SHA-256"); honoured for XAdES (R-11).
    public internal(set) var algorithm: String? = nil
    /// `use_pin_session` of a multi-document portal batch: the first document's session id (MAC-19).
    public internal(set) var batchSession: String? = nil
    /// The certificate the page picked from `/certificates` (several cards may be connected): SHA-1 + holder.
    /// Consent and PIN must be for this card; the server signs with the reader that holds it.
    public internal(set) var certificateSHA1: String? = nil
    public internal(set) var certificateHolder: String? = nil
    /// The card that signs is at another device (a paired phone, PS-08). Its PIN stays on the phone:
    /// a failure says nothing about a PIN saved here.
    public internal(set) var remoteCard = false

    public var documentCount: Int { max(1, documentNames.count) }

    public init(origin: String?, operation: Operation, documentName: String?,
                documentNames: [String] = [], contentBytes: Int? = nil,
                format: String?, pinIncluded: Bool, algorithm: String? = nil,
                batchSession: String? = nil, isEPass2003: Bool = false, isIDPrime: Bool = false,
                isSafeNetClient: Bool = false, isCryptoMateClient: Bool = false, usesSignaturePIN: Bool = false,
                inputPaths: [String] = [], outputPath: String? = nil) {
        self.origin = origin
        self.operation = operation
        self.documentName = documentName
        self.documentNames = documentNames
        self.contentBytes = contentBytes
        self.inputPaths = inputPaths
        self.outputPath = outputPath
        self.format = format
        self.pinIncluded = pinIncluded
        self.algorithm = algorithm
        self.batchSession = batchSession
        self.isEPass2003 = isEPass2003
        self.isIDPrime = isIDPrime
        self.isSafeNetClient = isSafeNetClient
        self.isCryptoMateClient = isCryptoMateClient
        self.usesSignaturePIN = usesSignaturePIN
        self.requiresNativePIN = isUSBToken
    }
}
