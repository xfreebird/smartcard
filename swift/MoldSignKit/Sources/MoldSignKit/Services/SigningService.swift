import Foundation

/// App-facing facade over the card + formats (docs/09 §3.4).
///
/// Serializes every card operation behind one lock (MAC-11): two interleaved SM sessions desync the
/// SSC (`6988`). All methods block. Call them off the main thread.
public final class SigningService: @unchecked Sendable {
    public static let shared = SigningService()

    public enum Step: String, CaseIterable, Sendable {
        case connecting, authenticating, readingCertificate, verifyingPIN, signing, timestamping, writing, done
    }

    public struct CertificateSummary: Equatable, Sendable {
        public let der: Data
        public let country: CardCountry
        public let isEPass2003: Bool
        public let isIDPrime: Bool
        public let isSafeNetClient: Bool
        public let isCryptoMateClient: Bool
        /// Used only to compare desktop selections across sessions. Never included in bridge responses.
        private(set) var tokenBinding: Int?
        public var isUSBToken: Bool { isEPass2003 || isIDPrime || isSafeNetClient || isCryptoMateClient }

        /// A protected credential belongs to the complete certificate, native driver and PIN role.
        /// Existing eID accounts remain shared by reader and NFC. Installed clients use separate app-managed accounts.
        public var savedPINCredentialID: String? {
            guard !isSafeNetClient, !isCryptoMateClient,
                  !(isEPass2003 && isIDPrime), !usesSignaturePIN || isIDPrime else { return nil }
            // A CEI has two PINs. This is its signing certificate, so the account is the signing PIN's.
            if !isUSBToken { return sha1Hex.isEmpty ? nil : sha1Hex }
            guard !der.isEmpty else { return nil }
            if isEPass2003 { return "token-v1:epass2003:user:" + der.sha256().hexString.lowercased() }
            if isIDPrime {
                return "token-v1:idprime:" + (usesSignaturePIN ? "signature:" : "user:") + der.sha256().hexString.lowercased()
            }
            return nil
        }

        public var supportsSavedPIN: Bool { savedPINCredentialID != nil }
        public let usesSignaturePIN: Bool
        public let holder: String
        /// Subject O as issued. MDQSign appends the 13-digit IDNO of the company. nil on a personal certificate.
        public let organization: String?
        /// The company for display, without the IDNO.
        public var organizationName: String? {
            organization?.replacingOccurrences(of: #"\s+[0-9]{13}$"#, with: "", options: .regularExpression)
        }
        public let subjectDN: String
        public let issuer: String
        /// Issuer CN for display ("MDQSign").
        public let issuerName: String
        public let serialDecimal: String
        /// Compatibility identifier for existing eID PIN accounts and the browser protocol.
        /// USB signing must additionally match the full certificate or its SHA-256 fingerprint.
        public let sha1Hex: String
        public var sha256Hex: String { der.sha256().hexString }
        public let notAfter: Date?
        public var isCurrentlyValid: Bool { (try? X509Validity(der).isCurrent) == true }

        /// Check the operation before a host prompts, including requests from the browser.
        /// `idPrimeMPassSHA1` is the scoped exemption for the exact gated MPass login on a
        /// native md940 user-role identity; general SHA-1 and the signature-PIN role stay refused.
        func checkTokenSignature(sha256: Bool, documentCount: Int = 1, idPrimeMPassSHA1: Bool = false) throws {
            guard isIDPrime || isSafeNetClient || isCryptoMateClient else { return }
            let name = isCryptoMateClient ? TokenFamily.cryptoMate64.displayName : "SafeNet"
            let mpassExempt = idPrimeMPassSHA1 && isIDPrime && !usesSignaturePIN
            guard sha256 || mpassExempt else { throw CardError.signFailed("\(name) requires SHA-256") }
            if documentCount > 1 && (usesSignaturePIN || isSafeNetClient || isCryptoMateClient) {
                throw CardError.signFailed("\(name) requires a fresh PIN for each document")
            }
        }
        /// For the ID-card face: the subject's SN / GN, else `holder` split at the first space
        /// (Moldovan CNs are "Surname Given").
        public let surname: String
        public let givenNames: String

        /// The holder identifier in the subject, distinct from the certificate serial number.
        /// Never infer it from a rendered name (a comma in a CN can resemble another attribute).
        public var subjectSerialNumber: String? { Self.subjectSerialNumber(in: der) }

        fileprivate static func subjectSerialNumber(in der: Data) -> String? {
            guard let name = try? CertFields(der).subjectDER,
                  let root = try? DER.element(name, at: 0) else { return nil }
            // X509Name is a display decoder. Validate every nested range before decoding so it
            // cannot return a partial name that hides a second serialNumber.
            var offset = root.content.lowerBound
            while offset < root.content.upperBound {
                guard let set = try? DER.element(name, at: offset), set.tag == 0x31,
                      !set.content.isEmpty, set.range.upperBound <= root.content.upperBound else { return nil }
                var pos = set.content.lowerBound
                while pos < set.content.upperBound {
                    guard let pair = try? DER.element(name, at: pos), pair.tag == 0x30,
                          pair.range.upperBound <= set.content.upperBound,
                          let oid = try? DER.element(name, at: pair.content.lowerBound), oid.tag == 0x06,
                          !oid.content.isEmpty, oid.range.upperBound < pair.content.upperBound,
                          let value = try? DER.element(name, at: oid.range.upperBound),
                          value.range.upperBound == pair.content.upperBound else { return nil }
                    if name[oid.content].elementsEqual([0x55, 4, 5]),
                       ![0x0C, 0x13, 0x16, 0x1E, 0x1C].contains(value.tag) { return nil }
                    pos = pair.range.upperBound
                }
                offset = set.range.upperBound
            }
            let values = X509Name.attributes(name).filter { $0.type == "serialNumber" }
            guard values.count == 1, let value = values.first?.value, !value.isEmpty,
                  value.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
            return value
        }

        public init(der: Data, isEPass2003: Bool = false, isIDPrime: Bool = false,
                    isSafeNetClient: Bool = false, isCryptoMateClient: Bool = false, usesSignaturePIN: Bool = false,
                    country: CardCountry = .moldova) {
            self.country = country
            self.isEPass2003 = isEPass2003
            self.isIDPrime = isIDPrime
            self.isSafeNetClient = isSafeNetClient
            self.isCryptoMateClient = isCryptoMateClient
            self.usesSignaturePIN = usesSignaturePIN
            self.der = der
            holder = Validator.subjectCN(der) ?? "—"
            let subjectDER = try? XAdESSigner.nameDER(der, subject: true)
            organization = subjectDER.flatMap(X509Name.organization)
            subjectDN = subjectDER.map(X509Name.displayString) ?? ""
            let subject = subjectDER.map(X509Name.attributes) ?? []
            (surname, givenNames) = Self.nameParts(holder: holder,
                                                   surname: subject.last { $0.type == "SN" }?.value,
                                                   givenNames: subject.last { $0.type == "GN" }?.value)
            let name = try? XAdESSigner.parseIssuer(der)
            let issuerDER = try? XAdESSigner.nameDER(der, subject: false)
            issuer = issuerDER.map(X509Name.displayString) ?? ""
            issuerName = issuerDER.flatMap(X509Name.commonName) ?? issuer
            serialDecimal = name?.serialDecimal ?? ""
            sha1Hex = der.sha1().hexString.lowercased()
            notAfter = Self.notAfter(der)
        }

        /// An eID certificate kept from an earlier session. The key says which card issued it: the
        /// Romanian CEI signs with P-384, the Moldovan card with RSA.
        public init(eid der: Data) {
            self.init(der: der, country: RomanianCEIProfile.issued(der) ? .romania : .moldova)
        }

        init(der: Data, clientFamily: TokenFamily, tokenBinding: Int?) {
            self.init(der: der, isSafeNetClient: clientFamily == .safeNetJava, isCryptoMateClient: clientFamily == .cryptoMate64)
            self.tokenBinding = tokenBinding
        }

        /// Explicit values (SwiftUI previews, debug demo cards, tests).
        public init(der: Data, holder: String, subjectDN: String, issuer: String, issuerName: String,
                    serialDecimal: String, sha1Hex: String, notAfter: Date?,
                    surname: String? = nil, givenNames: String? = nil, organization: String? = nil, isEPass2003: Bool = false,
                    isIDPrime: Bool = false, isSafeNetClient: Bool = false,
                    isCryptoMateClient: Bool = false, usesSignaturePIN: Bool = false,
                    country: CardCountry = .moldova) {
            self.country = country
            self.isEPass2003 = isEPass2003
            self.isIDPrime = isIDPrime
            self.isSafeNetClient = isSafeNetClient
            self.isCryptoMateClient = isCryptoMateClient
            self.usesSignaturePIN = usesSignaturePIN
            self.der = der
            self.holder = holder
            self.organization = organization
            self.subjectDN = subjectDN
            self.issuer = issuer
            self.issuerName = issuerName
            self.serialDecimal = serialDecimal
            self.sha1Hex = sha1Hex
            self.notAfter = notAfter
            (self.surname, self.givenNames) = Self.nameParts(holder: holder, surname: surname, givenNames: givenNames)
        }

        static func nameParts(holder: String, surname: String?, givenNames: String?) -> (String, String) {
            if let surname, !surname.isEmpty { return (surname, givenNames ?? "") }
            let parts = holder.split(separator: " ", maxSplits: 1).map(String.init)
            return (parts.first ?? holder, parts.count > 1 ? parts[1] : "")
        }

        /// Validity.notAfter from the TBS (UTCTime or GeneralizedTime).
        static func notAfter(_ der: Data) -> Date? {
            guard let fields = try? X509Validity(Data(der)) else { return nil }
            return fields.notAfter
        }
    }

    /// A card and the reader it sits in (several eID cards can be connected at once).
    public struct CardEntry: Equatable, Sendable {
        public let reader: String
        public let certificate: CertificateSummary
    }

    /// Opens a reader by name (nil = the app's current choice, else the first reader with a card).
    /// Apps pin their selection here; tests inject simulated cards.
    public var transportFactory: (String?) throws -> CardTransport = { try CardTransports.connect(reader: $0) }
    /// An app can reserve the reader for the complete identity read, independently of signing.
    /// A failed reservation is final for this request. No second connection is opened.
    public var identityTransportFactory: ((String?) throws -> CardTransport)?
    /// Readers holding a card, for `listCards()`.
    public var readersWithCards: () -> [String] = { CardTransports.readersWithCards() }

    private let cardLock = NSLock()
    private let cacheLock = NSLock()
    private let optionsLock = NSLock()
    private var tokensEnabled = false
    private var nativeEnabled = true
    // Owner override (2026-12-30): MPass enabled for hardware validation; the owner accepts.
    private var mpassEnabled = true
    private var mpassRevision: UInt64 = 0
    // A provider cannot be swapped after the owner approves an operation.
    let idPrimeMPassProvider: IDPrimeMPassProvider?

    /// Explicit permission for the gated SafeNet MPass operation. Default on (owner override 2026-12-30). When on, an
    /// exact MPass SHA-1 login on a native md940 user-role identity uses the driver-free
    /// native SHA-1 path; the installed-client provider below is the alternative route.
    /// This never enables general SHA-1 signing or the original Java token driver.
    public var safeNetMPassEnabled: Bool {
        get { optionsLock.withLock { mpassEnabled } }
        set {
            optionsLock.withLock {
                if newValue != mpassEnabled { mpassRevision &+= 1 }
                mpassEnabled = newValue
            }
        }
    }

    /// Route the gated MPass login through the installed SafeNet client instead of the
    /// native driver-free SHA-1 path. Native is preferred; this preserves the installed
    /// route for hosts that have not accepted native SHA-1.
    var prefersInstalledIDPrimeMPass = false

    var idPrimeMPassRevision: UInt64? {
        optionsLock.withLock { nativeEnabled && mpassEnabled ? mpassRevision : nil }
    }
    private var clientEnabled = false
    private var cryptoMateEnabled = false
    /// Stable native USB support defaults on for API and CLI callers. Apps apply their saved choice.
    public var nativeTokensEnabled: Bool {
        get { optionsLock.withLock { nativeEnabled } }
        set {
            optionsLock.withLock {
                if newValue != nativeEnabled { mpassRevision &+= 1 }
                nativeEnabled = newValue
            }
        }
    }

    /// Opt-in for experimental profiles and installed clients, independent of the stable native setting.
    public var experimentalTokens: Bool {
        get { optionsLock.lock(); defer { optionsLock.unlock() }; return tokensEnabled }
        set { optionsLock.lock(); tokensEnabled = newValue; optionsLock.unlock() }
    }

    /// Separate consent to use the installed SafeNet client for eToken Java on desktops.
    /// This cannot enable token access by itself or select a provider for a native driver.
    public var safeNetClientEnabled: Bool {
        get { optionsLock.withLock { clientEnabled } }
        set {
            #if os(macOS) || os(Linux)
            optionsLock.withLock { clientEnabled = newValue }
            #endif
        }
    }

    /// Independent permission to use the installed ACS client on desktops.
    public var cryptoMateClientEnabled: Bool {
        get { optionsLock.withLock { cryptoMateEnabled } }
        set {
            #if os(macOS) || os(Linux)
            optionsLock.withLock { cryptoMateEnabled = newValue }
            #endif
        }
    }

    private func tokenEnabled(_ family: TokenFamily) -> Bool {
        optionsLock.withLock {
            switch family {
            case .safeNetJava: return tokensEnabled && clientEnabled
            case .cryptoMate64: return tokensEnabled && cryptoMateEnabled
            case .ePass2003, .idPrime: return nativeEnabled
            }
        }
    }
    private var certificatesByReader: [String: [CertificateSummary]] = [:]

    private let tokenIssuers: [Data]?
    public init() {
        tokenIssuers = nil
        #if os(macOS)
        idPrimeMPassProvider = MacIDPrimeMPassProvider()
        #elseif os(Linux)
        idPrimeMPassProvider = LinuxIDPrimeMPassProvider()
        #else
        idPrimeMPassProvider = nil
        #endif
    }

    /// Fixture issuers are internal. The shared service always uses the pinned MDQSign chain.
    init(tokenIssuers: [Data], mpassProvider: IDPrimeMPassProvider? = nil) {
        self.tokenIssuers = tokenIssuers
        idPrimeMPassProvider = mpassProvider
    }

    #if os(macOS) || os(Linux)
    /// Keep synthetic client sessions off PC/SC and bind the fixture to its intended family.
    private var clientFixture: (family: TokenFamily, provider: SafeNetClientProvider, currentATR: (String) -> Data?)?

    convenience init(tokenIssuers: [Data], clientFamily: TokenFamily, provider: SafeNetClientProvider,
                     currentATR: @escaping (String) -> Data?) {
        self.init(tokenIssuers: tokenIssuers)
        clientFixture = (clientFamily, provider, currentATR)
    }
    #endif

    /// Runs `body` with a freshly authenticated card (secure channel up), serialized with every other card call.
    public func withCard<T>(reader: String? = nil, progress: ((Step) -> Void)? = nil,
                            _ body: (CosmoXCard) throws -> T) throws -> T {
        try withCard(reader: reader, progress: progress, requireLocalReader: false, body)
    }

    private func withCard<T>(reader: String?, progress: ((Step) -> Void)? = nil, requireLocalReader: Bool,
                             _ body: (CosmoXCard) throws -> T) throws -> T {
        try withCredential(reader: reader, route: .eid, progress: progress, requireLocalReader: requireLocalReader) { credential in
            guard case .eid(let card) = credential else { throw CardError.cardChanged }
            return try body(card)
        }
    }

    /// Only discovery uses automatic routing. Signing always binds the expected family.
    enum Route: Equatable {
        case automatic, eid, token(TokenFamily)

        init(ePass2003: Bool, idPrime: Bool, safeNetClient: Bool = false, cryptoMateClient: Bool = false) throws {
            guard [ePass2003, idPrime, safeNetClient, cryptoMateClient].filter({ $0 }).count <= 1 else { throw CardError.cardChanged }
            if ePass2003 { self = .token(.ePass2003) }
            else if idPrime { self = .token(.idPrime) }
            else if safeNetClient { self = .token(.safeNetJava) }
            else if cryptoMateClient { self = .token(.cryptoMate64) }
            else { self = .eid }
        }

        init(expected: CertificateSummary?) throws {
            try self.init(ePass2003: expected?.isEPass2003 == true, idPrime: expected?.isIDPrime == true,
                          safeNetClient: expected?.isSafeNetClient == true,
                          cryptoMateClient: expected?.isCryptoMateClient == true)
            if expected?.usesSignaturePIN == true && self != .token(.idPrime) { throw CardError.cardChanged }
        }
    }

    private static func supportedToken(atr: Data?) -> TokenFamily? {
        if EPass2003Channel.supports(atr: atr) { return .ePass2003 }
        if IDPrimeCard.matches(atr) { return .idPrime }
        if let family = TokenRecognizer.family(atr: atr), family.usesInstalledClient { return family }
        return nil
    }

    func withCredential<T>(reader: String?, route: Route = .automatic, progress: ((Step) -> Void)? = nil,
                           requireLocalReader: Bool = false,
                           _ body: (SigningCredential) throws -> T) throws -> T {
        cardLock.lock()
        defer { cardLock.unlock() }
        progress?(.connecting)
        let log = DiagnosticLog.shared
        let started = Date()
        do {
            let transport = try transportFactory(reader)
            defer { transport.disconnect() }
            let atr = transport.atr
            if log.isEnabled {
                log.record("card.session", ["reader": .code(DiagnosticLog.readerCode(transport.readerName)),
                                            "atr": .hex(atr.map(TokenRecognizer.diagnosticATR) ?? Data())])
            }
            let result: T
            if let family = Self.supportedToken(atr: atr) {
                guard tokenEnabled(family), route != .eid else { throw UnsupportedTokenError(family: family) }
                guard route == .automatic || route == .token(family) else { throw CardError.cardChanged }
                if family.usesInstalledClient, let reader, !reader.utf8.elementsEqual(transport.readerName.utf8) {
                    throw CardError.cardChanged
                }
                progress?(.authenticating)
                result = try body(trustedToken(family, on: transport))
            } else {
                if case .token = route { throw CardError.cardChanged }
                if let family = TokenRecognizer.family(atr: atr) {
                    throw UnsupportedTokenError(family: family)
                }
                // The card says which eID it is; no setting does. A Romanian CEI never reaches the
                // Moldovan mutual authentication, and a Moldovan card is not asked CEI questions.
                if let session = transport as? RomanianCEISession {
                    progress?(.authenticating)
                    result = try body(.cei(RomanianCEICard.resume(session)))
                } else if !RomanianCEIProfile.isMoldovan(atr: atr), let cei = try RomanianCEICard.probe(on: transport) {
                    if let reader, reader != transport.readerName { throw CardError.cardChanged }
                    log.record("card.profile", ["profile": .code("ro-cei")])
                    progress?(.authenticating)
                    result = try body(.cei(cei))
                } else if RomanianCEIProfile.isRomanian(atr: atr) {
                    // It says it is a CEI and its signing certificate cannot be read. Not a Moldovan card either.
                    throw RomanianCEIError.unavailable
                } else {
                    let card = CosmoXCard(transport: transport)
                    if requireLocalReader { try card.requireLocalReader(named: reader) }
                    progress?(.authenticating)
                    try card.authenticate()
                    result = try body(.eid(card))
                }
            }
            log.record("card.session.done", ["ms": .int(Int(Date().timeIntervalSince(started) * 1000))])
            return result
        } catch {
            log.record("card.session.failed", ["error": .code(DiagnosticLog.code(for: error)),
                                               "ms": .int(Int(Date().timeIntervalSince(started) * 1000))])
            throw error
        }
    }

    private func trustedToken(_ family: TokenFamily, on transport: CardTransport) throws -> SigningCredential {
        func eligible(_ der: Data) throws -> Bool {
            if let issuers = tokenIssuers {
                return issuers.contains { Validator.verifiesIssuer(of: der, issuer: $0) }
            }
            let fields = try CertFields(der)
            guard fields.issuerDER == (try CertFields(ChainCerts.mdQSign)).subjectDER else { return false }
            guard Validator.verifiesOfflineChain(leafDER: der) else { throw CardError.cardChanged }
            return true
        }
        let enabled = { self.tokenEnabled(family) }
        switch family {
        case .ePass2003:
            return .ePass2003(try EPass2003Card(transport: transport, eligible: eligible, signingEnabled: enabled))
        case .idPrime:
            return .idPrime(try IDPrimeCard(transport: transport, eligible: eligible, signingEnabled: enabled))
        case .safeNetJava, .cryptoMate64:
            #if os(macOS) || os(Linux)
            if let clientFixture, clientFixture.family != family { throw CardError.cardChanged }
            return .installedClient(try SafeNetClientCard(transport: transport, family: family,
                eligible: eligible, signingEnabled: enabled, provider: clientFixture?.provider,
                currentATR: clientFixture?.currentATR ?? PCSCTransport.atr(reader:)))
            #else
            throw UnsupportedTokenError(family: family)
            #endif
        }
    }

    #if os(macOS) || os(Linux)
    /// Native drivers reserve the exact reader. Installed clients take over after ATR identification.
    private func withUSBToken<T>(reader: String, family: TokenFamily,
                                 _ body: (SigningCredential) throws -> T) throws -> T {
        guard tokenEnabled(family), !reader.isEmpty else { throw UnsupportedTokenError(family: family) }
        cardLock.lock()
        defer { cardLock.unlock() }
        // GNOME's monitor and the macOS SAC extension keep shared handles to IDPrime.
        // Choose the mode up front. A shared native session requires the transaction
        // checked by prepareForTokenSigning below, including before discovery.
        #if os(Linux)
        let exclusive = false
        #else
        let exclusive = !family.usesInstalledClient && family != .idPrime
        #endif
        let transport = try PCSCTransport(readerName: reader, exclusive: exclusive)
        defer { transport.disconnect() }
        guard Self.supportedToken(atr: transport.atr) == family else {
            // Same product, another generation: nothing changed in the reader, the driver does not support it.
            if TokenRecognizer.family(atr: transport.atr) == family { throw UnsupportedTokenError(family: family) }
            throw CardError.cardChanged
        }
        transport.unpowerOnDisconnect = !family.usesInstalledClient
        if !family.usesInstalledClient { try transport.prepareForTokenSigning() }
        return try body(trustedToken(family, on: transport))
    }

    public func usbTokenCertificates(reader: String, family: TokenFamily) throws -> [CertificateSummary] {
        try withUSBToken(reader: reader, family: family) { try $0.certificates() }
    }

    /// The live certificate selects the PIN prompt. A true value means the dedicated signature PIN.
    public func withUSBTokenSignature<T>(reader: String, family: TokenFamily, expectedSHA256: String,
                                         askingPIN: (Bool) throws -> String,
                                         _ body: (Data, (Data) throws -> Data) throws -> T) throws -> T {
        try withUSBToken(reader: reader, family: family) { token in
            try token.withSignature(expectedSHA256: expectedSHA256, expectedTokenBinding: token.tokenBinding,
                                    expectedSignaturePIN: nil,
                                    askingPIN: askingPIN, body)
        }
    }

    public func ePass2003Certificate(reader: String) throws -> Data {
        let certificates = try ePass2003Certificates(reader: reader)
        guard certificates.count == 1 else { throw CardError.cardChanged }
        return certificates[0]
    }

    public func ePass2003Certificates(reader: String) throws -> [Data] {
        try usbTokenCertificates(reader: reader, family: .ePass2003).map(\.der)
    }

    public func withEPass2003Signature<T>(reader: String, expectedSHA256: String,
                                          askingPIN: () throws -> String,
                                          _ body: (Data, (Data) throws -> Data) throws -> T) throws -> T {
        try withUSBTokenSignature(reader: reader, family: .ePass2003, expectedSHA256: expectedSHA256,
                                  askingPIN: { _ in try askingPIN() }, body)
    }

    public func signEPass2003PDF(_ pdf: Data, reader: String, expectedSHA256: String,
                                 appearance: PDFStampPlacement?, reason: PDFSignatureReason,
                                 askingPIN: () throws -> String) throws -> Data {
        try withEPass2003Signature(reader: reader, expectedSHA256: expectedSHA256, askingPIN: askingPIN) { cert, sign in
            try PAdESSigner().signPDF(pdf, certDER: cert, appearance: appearance, reason: reason, signBlock: sign)
        }
    }
    #endif

    /// The read-only report about the device in `reader` (spec/diagnostics.md §2), serialized with every
    /// other card call. No authentication and no PIN: only what `DeviceProbe.allows` knows is sent.
    public func probeDevice(reader: String? = nil) throws -> String {
        cardLock.lock()
        defer { cardLock.unlock() }
        let transport = try transportFactory(reader)
        defer { transport.disconnect() }
        return "reader " + DiagnosticLog.readerCode(transport.readerName) + "\n" + DeviceProbe.run(transport: transport)
    }

    /// Read the portrait and details for the selected certificate. One connection, one BAC attempt,
    /// no signing-channel authentication or PIN. As with signing, call away from the main thread.
    public func readIdentityDocument(reader: String, expectedCertificateDER: Data, documentNumber: String,
                                     birthDate: String, expiryDate: String) throws -> IdentityDocument {
        typealias Failure = TravelDocumentReader.Failure
        try Task.checkCancellation()
        guard !reader.isEmpty, !expectedCertificateDER.isEmpty,
              TravelDocumentReader.validInput(documentNumber: documentNumber, birthDate: birthDate,
                                               expiryDate: expiryDate) else { throw Failure.invalidInput }
        return try withIdentityConnection(reader: reader, connect: identityTransportFactory ?? transportFactory) { transport in
            // Discard stale secure messaging on PC/SC, then read the public EF0001 on this same
            // handle. A cached certificate cannot tell us if the card in the reader changed.
            let resettable = transport as? TravelDocumentResetting
            try resettable?.reset()
            let connection = IdentityConnection(transport)
            let aid = CosmoXCard.iasAID
            let select = Data([0, 0xA4, 4, 0, UInt8(aid.count)]) + aid + Data([0])
            guard try connection.transmit(select).suffix(2) == Data([0x90, 0]) else {
                throw Failure.applicationUnavailable
            }
            let certificate = try ContactlessCertificateReader.read(using: connection)
            guard certificate == expectedCertificateDER else { throw Failure.wrongCard }

            try Task.checkCancellation()
            try resettable?.reset()
            let document = try TravelDocumentReader.read(transport: connection, documentNumber: documentNumber,
                                                         birthDate: birthDate, expiryDate: expiryDate)
            try Task.checkCancellation()
            try Self.checkIdentityHolder(issuingState: document.issuingState, personalNumber: document.personalNumber,
                                         certificate: certificate)
            return document
        }
    }

    /// A sensitive CryptoTokenKit session starts with a reset, but cannot reset between
    /// applications. Open the travel app first and bind its signed DG11 to the selected
    /// reader holder. This session never opens a signing application or handles a PIN.
    public func readMobileIdentityDocument(reader: String, expectedCertificateDER: Data, scannedHolderID: String?,
                                           documentNumber: String, birthDate: String, expiryDate: String) throws -> IdentityDocument {
        try withMobileDocument(reader: reader, expectedCertificateDER: expectedCertificateDER,
                               scannedHolderID: scannedHolderID, documentNumber: documentNumber,
                               birthDate: birthDate, expiryDate: expiryDate) { document, _ in document }
    }

    #if canImport(Security)
    /// The dongle must start in the travel application. Once the document is complete,
    /// try to confirm the selected certificate on that same card without a signing PIN.
    public func readMobileCard(reader: String, expectedCertificateDER: Data, scannedHolderID: String?,
                               documentNumber: String, birthDate: String, expiryDate: String)
        throws -> (document: IdentityDocument, certificateDER: Data?) {
        try withMobileDocument(reader: reader, expectedCertificateDER: expectedCertificateDER,
                               scannedHolderID: scannedHolderID, documentNumber: documentNumber,
                               birthDate: birthDate, expiryDate: expiryDate) { document, connection in
            let der = try ContactlessCertificateReader.readMatching(document, using: connection,
                                                                     expectedCertificateDER: expectedCertificateDER)
            return (document, der)
        }
    }
    #endif

    private func withMobileDocument<T>(reader: String, expectedCertificateDER: Data, scannedHolderID: String?,
                                       documentNumber: String, birthDate: String, expiryDate: String,
                                       finish: (IdentityDocument, CardTransport) throws -> T) throws -> T {
        typealias Failure = TravelDocumentReader.Failure
        try Task.checkCancellation()
        guard !reader.isEmpty, TravelDocumentReader.validInput(documentNumber: documentNumber, birthDate: birthDate,
                                                               expiryDate: expiryDate) else { throw Failure.invalidInput }
        guard let holder = CertificateSummary.subjectSerialNumber(in: expectedCertificateDER),
              TravelDocumentReader.validHolderID(holder),
              scannedHolderID == nil || scannedHolderID == holder else { throw Failure.wrongCard }
        guard let connect = identityTransportFactory else { throw Failure.connectionLost }
        return try withIdentityConnection(reader: reader, connect: connect) { transport in
            let connection = IdentityConnection(transport)
            let document = try TravelDocumentReader.readMobile(
                transport: connection, documentNumber: documentNumber, birthDate: birthDate,
                expiryDate: expiryDate, travelApplicationSelected: false, expectedHolderID: holder)
            return try finish(document, connection)
        }
    }

    private func withIdentityConnection<T>(reader: String, connect: (String?) throws -> CardTransport,
                                           read: (CardTransport) throws -> T) throws -> T {
        typealias Failure = TravelDocumentReader.Failure
        cardLock.lock()
        defer { cardLock.unlock() }
        try Task.checkCancellation()
        do {
            let transport = try connect(reader)
            try ExperimentalTokens.refuseRecognizedToken(on: transport, enabled: experimentalTokens)
            defer { transport.disconnect() }
            try Task.checkCancellation()
            guard transport.readerName == reader else { throw Failure.wrongCard }
            return try read(transport)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as Failure {
            throw error
        } catch is UnsupportedTokenError {
            throw Failure.wrongCard
        } catch {
            try Task.checkCancellation()
            #if os(macOS) || os(Linux)
            if case PCSCTransport.ConnectionError.readerBusy = error { throw Failure.readerBusy }
            #endif
            throw Failure.connectionLost
        }
    }

    // Check the issuing state recorded in DG1. This is a consistency check,
    // independent of whether the document signer chains to a trusted country certificate.
    static func checkIdentityHolder(issuingState: String, personalNumber: String?, certificate: Data) throws {
        guard issuingState == "MDA" else { throw TravelDocumentReader.Failure.invalidDocument }
        if let personalNumber, CertificateSummary.subjectSerialNumber(in: certificate) != personalNumber {
            throw TravelDocumentReader.Failure.wrongCard
        }
    }

    /// Borrow one transport for both applications. Check cancellation between every certificate
    /// fragment as well as the protected reads, even if the caller cancels during a transfer.
    private final class IdentityConnection: CardTransport {
        private let transport: CardTransport
        init(_ transport: CardTransport) { self.transport = transport }
        var readerName: String { transport.readerName }
        func transmit(_ apdu: Data) throws -> Data {
            try Task.checkCancellation()
            let response = try transport.transmit(apdu)
            try Task.checkCancellation()
            return response
        }
        func disconnect() {} // The service owns the connection.
    }

    /// A single-certificate caller must never pick the first container implicitly.
    public func readCertificate(reader: String? = nil) throws -> CertificateSummary {
        let summaries = try readCertificates(reader: reader)
        guard summaries.count == 1 else { throw CardError.cardChanged }
        return summaries[0]
    }

    /// RO contact sessions bypass the MD authentication route and all installed token clients.
    private func withRomanianCard<T>(reader: String, _ body: (RomanianCEICard) throws -> T) throws -> T {
        try cardLock.withLock {
            guard !reader.isEmpty else { throw CardError.noReader }
            let transport = try transportFactory(reader)
            defer { transport.disconnect() }
            guard transport.readerName == reader, transport.isLocalReader,
                  transport.atr.flatMap(TokenRecognizer.family(atr:)) == nil else { throw CardError.cardChanged }
            return try body(RomanianCEICard.open(transport: transport, access: .contact))
        }
    }

    public func readRomanianImages(reader: String, expectedCertificate: Data, can: String, forPhone: Bool = false) throws -> RomanianCEIImages {
        try cardLock.withLock {
            guard !reader.isEmpty, !expectedCertificate.isEmpty,
                  let connect = identityTransportFactory else { throw RomanianCEIError.unavailable }
            let transport = try connect(reader)
            defer { transport.disconnect() }
            guard transport.readerName == reader, transport.isLocalReader else { throw RomanianCEIError.identityMismatch }
            return try RomanianCEIImages.read(on: transport, access: .contact, can: can, expectedCertificate: expectedCertificate, forPhone: forPhone)
        }
    }

    public func readHUBIdentity(reader: String) throws -> CertificateSummary {
        return try withRomanianCard(reader: reader) { card in
            let der = try card.readCertificate(.authentication)
            try RomanianHUB.validateClient(der)
            return CertificateSummary(der: der, country: .romania)
        }
    }

    public func loginToHUB(reader: String, expectedCertificate: Data, pin: String) throws -> URL {
        guard RomanianCEIProfile.PINRole.authentication.accepts(pin) else {
            throw RomanianCEIError.unavailable
        }
        return try withRomanianCard(reader: reader) { card in
            guard try card.readCertificate(.authentication) == expectedCertificate else {
                throw RomanianCEIError.identityMismatch
            }
            return try RomanianHUB.login(card: card, certificate: expectedCertificate, pin: pin)
        }
    }

    /// Enumerate all eligible identities in one reader session without logging in.
    public func readCertificates(reader: String? = nil) throws -> [CertificateSummary] {
        do {
            return try withCredential(reader: reader) { credential in
                let summaries = try credential.certificates()
                if let reader { cacheLock.withLock { certificatesByReader[reader] = summaries } }
                return summaries
            }
        } catch {
            if let reader { cacheLock.withLock { certificatesByReader[reader] = nil } }
            throw error
        }
    }

    public func listCards() -> [CardEntry] {
        let readers = readersWithCards()
        let entries = readers.flatMap { reader in
            ((try? readCertificates(reader: reader)) ?? []).map { CardEntry(reader: reader, certificate: $0) }
        }
        cacheLock.withLock { certificatesByReader = certificatesByReader.filter { readers.contains($0.key) } }
        return entries
    }

    /// Reader holding the requested certificate. A legacy fingerprint must identify
    /// exactly one entry. Rescan on a cache miss because cards move between readers.
    public func reader(forCertificateSHA1 sha1: String) -> String? {
        let id = sha1.lowercased()
        let cached = cachedCards(for: id)
        if cached.count == 1, readersWithCards().contains(cached[0].reader) { return cached[0].reader }
        let matches = listCards().filter { $0.certificate.sha1Hex == id }
        return matches.count == 1 ? matches[0].reader : nil
    }

    private func cachedCards(for id: String) -> [CardEntry] {
        cacheLock.withLock {
            certificatesByReader.flatMap { reader, certificates in
                certificates.filter { $0.sha1Hex == id }.map { CardEntry(reader: reader, certificate: $0) }
            }
        }
    }

    /// A website cannot introduce an identity or redirect a PIN to another reader.
    func tokenEntry(for fingerprint: String, requestedDER: Data?) throws -> CardEntry? {
        let candidates = cachedCards(for: fingerprint.lowercased())
        guard candidates.contains(where: { $0.certificate.isUSBToken }) else { return nil }
        guard candidates.count == 1, let entry = candidates.first,
              case .token(let family) = try Route(expected: entry.certificate), tokenEnabled(family),
              entry.certificate.der == requestedDER, entry.certificate.isCurrentlyValid,
              readersWithCards().contains(entry.reader) else { throw CardError.cardChanged }
        return entry
    }

    /// PAdES-T, same card sequence as `CosmoXCard.signPDF` (the CLI-proven path).
    /// `expectedCertificateSHA1`: the card the PIN belongs to; a different card fails with `.cardChanged`
    /// before VERIFY.
    public func signPDF(_ pdf: Data, pin: String, reader: String? = nil, expectedCertificateSHA1: String? = nil,
                        expectedCertificate: CertificateSummary? = nil, appearance: PDFStampPlacement? = nil,
                        expectedCertificateSHA256: String? = nil,
                        reason: PDFSignatureReason = .standard, progress: ((Step) -> Void)? = nil) throws -> Data {
        try signPDF(pdf, askingPIN: { pin }, reader: reader, expectedCertificateSHA1: expectedCertificateSHA1,
                    expectedCertificate: expectedCertificate, appearance: appearance,
                    expectedCertificateSHA256: expectedCertificateSHA256, reason: reason,
                    progress: progress)
    }

    /// The same for a caller that asks a person for the PIN when it is needed (the CLI). `askingPIN` runs once,
    /// after the card has authenticated, its certificate was compared and the document was prepared: a missing
    /// card, a card that refuses or a file that cannot be signed never costs a typed PIN. When it throws, no
    /// VERIFY is sent. The card authenticates once and the PIN goes to it once.
    public func signPDF(_ pdf: Data, askingPIN: () throws -> String, reader: String? = nil,
                        expectedCertificateSHA1: String? = nil, expectedCertificate: CertificateSummary? = nil,
                        appearance: PDFStampPlacement? = nil, expectedCertificateSHA256: String? = nil,
                        reason: PDFSignatureReason = .standard, progress: ((Step) -> Void)? = nil) throws -> Data {
        let route = try Route(expected: expectedCertificate)
        return try withCredential(reader: reader, route: route, progress: progress) { credential in
            var romanian = false
            if case .cei = credential { romanian = true }
            // A Moldovan identity was approved and another country's card answers, or the reverse: stop before a PIN.
            if let expectedCertificate, (expectedCertificate.country == .romania) != romanian { throw CardError.cardChanged }
            let signed = try credential.withSignature(expectedSHA1: expectedCertificateSHA1,
                                                       expectedSHA256: expectedCertificateSHA256,
                                                       expectedDER: expectedCertificate?.der,
                                                       expectedTokenBinding: expectedCertificate?.tokenBinding,
                                                       expectedSignaturePIN: expectedCertificate?.usesSignaturePIN ?? false,
                                                       askingPIN: { _ in try askingPIN() }, progress: progress) { cert, sign in
                if romanian {
                    // No timestamp: the timestamp service is the Moldovan authority's, and no program for this
                    // card adds one. The signature says the time of this computer (docs/18).
                    return try PAdESSigner().signRomanianPDF(pdf, certificate: cert, appearance: appearance, reason: reason,
                                                            signDigestSHA384: sign)
                }
                return try PAdESSigner().signPDF(pdf, certDER: cert, appearance: appearance, reason: reason) { info in
                    let signature = try sign(info)
                    progress?(.timestamping)
                    return signature
                }
            }
            progress?(.done)
            return signed
        }
    }

    /// XAdES BES/T/C, same card sequence as the CLI `xades` mode.
    public func signXAdES(files: [URL], format: XAdESSigner.Format, type: XAdESSigner.SigType = .detached,
                          digest: XAdESSigner.DigestAlgorithm = .sha256,
                          pin: String, reader: String? = nil, expectedCertificateSHA1: String? = nil,
                          expectedCertificate: CertificateSummary? = nil,
                          progress: ((Step) -> Void)? = nil) throws -> Data {
        let route = try Route(expected: expectedCertificate)
        try expectedCertificate?.checkTokenSignature(sha256: digest == .sha256, documentCount: files.count)
        return try withCredential(reader: reader, route: route, progress: progress) { credential in
            var romanian = false
            if case .cei = credential { romanian = true }
            if let expectedCertificate, (expectedCertificate.country == .romania) != romanian { throw CardError.cardChanged }
            // The timestamp service and the references to the issuers' revocation lists are the Moldovan
            // authorities': a Romanian card signs the plain form only, and no service is asked.
            if romanian, format.needsTimestamp { throw RomanianCEIError.unavailable }
            let xml = try credential.withSignature(expectedSHA1: expectedCertificateSHA1,
                                                    expectedDER: expectedCertificate?.der,
                                                    expectedTokenBinding: expectedCertificate?.tokenBinding,
                                                    expectedSignaturePIN: expectedCertificate?.usesSignaturePIN ?? false,
                                                    askingPIN: { _ in pin }, progress: progress) { cert, sign in
                if romanian {
                    // The card's key decides the algorithm: ECDSA over SHA-384, r and s side by side.
                    let digest = XAdESSigner.DigestAlgorithm.sha384
                    return try XAdESSigner().sign(
                        files: files, format: format, type: type, digest: digest, certDER: cert, chainDER: [],
                        signBlock: { bytes in try CEISignature.raw(fromDER: sign(digest.digestInfo(of: bytes))) },
                        tsaBlock: { _ in throw RomanianCEIError.unavailable })
                }
                return try XAdESSigner().sign(
                    files: files, format: format, type: type, digest: digest, certDER: cert, chainDER: [ChainCerts.mdQSign],
                    signBlock: { bytes in try sign(digest.digestInfo(of: bytes)) },
                    tsaBlock: { data in
                        progress?(.timestamping)
                        return try PAdESSigner.fetchTimestampToken(data: data)
                    },
                    ocspDerBlock: { issuer, c in try XAdESSigner.fetchOCSPResponse(issuerDER: issuer, certDER: c) })
            }
            progress?(.done)
            return xml
        }
    }

    /// Tries left on the card's PIN and unblocking code. No PIN is sent and no try is spent.
    /// When the caller has selected a card, require its exact certificate before reading the counters.
    public func pinStatus(reader: String? = nil, expectedCertificateDER: Data? = nil) throws -> CardPINStatus {
        try withCard(reader: reader, requireLocalReader: true) { card in
            if let expectedCertificateDER {
                try card.selectMF()
                try card.selectGenericADF()
                guard try card.readCertificate() == expectedCertificateDER else { throw CardError.cardChanged }
            }
            return try card.readPINStatus()
        }
    }

    /// Changes the holder's PIN on the card (`CosmoXCard.changePIN`): all three PIN objects, vendor order,
    /// nothing retried. Failures after the first change are `PINChangeError`s that say how far it got.
    @discardableResult
    public func changePIN(current: String, new: String, reader: String? = nil, expectedCertificateDER: Data? = nil,
                          progress: ((PINChangeStep) -> Void)? = nil) throws -> CardPINStatus? {
        try CardPINRules.validateChange(current: current, new: new)
        return try withCard(reader: reader, requireLocalReader: true) { card in
            try card.changePIN(current: current, new: new, expectedCertificateDER: expectedCertificateDER, progress: progress)
        }
    }

    /// Evidence-gated availability of the native SafeNet md940 user-PIN change on this
    /// platform. Unavailable until the issuer policy is confirmed and the owner has
    /// physically accepted the native change here (spec/token-pin-change.md).
    public func safeNetPINChangeCapability() -> TokenPINChangeCapability {
        let accepted = TokenPINChangeAcceptance.acceptedPlatforms.contains(TokenPINChangeAcceptance.currentPlatform)
        if TokenPINChangeAcceptance.ownerValidating && accepted {
            return TokenPINChangeCapability(issues: [], platformAccepted: true)
        }
        return TokenPINChangeCapability(
            issues: TokenPINChangeEvidenceRegistry.md940UserGateIssues, platformAccepted: accepted)
    }

    /// Local proposal check against the md940 user-role envelope, before a reader is opened.
    public func validateSafeNetPINChange(current: String, new: String, confirmation: String) -> TokenPINInputIssue? {
        TokenPINChangeContract.validate(current: current, new: new, confirmation: confirmation,
                                        policy: TokenPINChangeEvidenceRegistry.md940UserPolicy)
    }

    /// Non-consuming public user-PIN status of the native SafeNet IDPrime md940 profile.
    /// No PIN is sent and no attempt is spent. The exact selected certificate must be live.
    public func safeNetUserPINStatus(reader: String, expectedCertificate: Data) throws -> TokenPINRetries {
        try withSafeNetToken(reader: reader) { card in
            guard card.identities.contains(where: { $0.certificate == expectedCertificate && !$0.usesSignaturePIN }) else {
                throw CardError.cardChanged
            }
            return try card.userPINStatus()
        }
    }

    /// One authenticated holder change of the SafeNet md940 user PIN, behind the full
    /// evidence gate. Local reader only; never part of the bridge, MCP, phone link,
    /// Shortcuts or the unattended service. Stops categorically on any refusal or loss.
    public func changeSafeNetUserPIN(current: String, new: String, confirmation: String, reader: String,
                                     expectedCertificate: Data, insertion: String, holderConsent: Bool,
                                     progress: ((TokenPINChangeStep) throws -> Void)? = nil) throws -> TokenPINChangeOutcome {
        let outcome = try withSafeNetToken(reader: reader) { card in
            try card.changeUserPIN(current: current, new: new, confirmation: confirmation, reader: reader,
                                   insertion: insertion, expectedCertificate: expectedCertificate,
                                   holderConsent: holderConsent, progress: progress)
        }
        let log = DiagnosticLog.shared
        if log.isEnabled {
            log.record("token.pin.change", ["result": .code(outcome.result.kind.rawValue),
                                            "remaining": .int(outcome.result.remaining ?? -1)])
        }
        return outcome
    }

    /// Explicit local operation only. Never part of reader enumeration, signing or the bridge.
    func ePass2003UserPINLimit(reader: String, expectedCertificate: Data) throws -> TokenPINRetries {
        try withEPassToken(reader: reader) { card in
            try card.readUserPINLimit(reader: reader, certificate: expectedCertificate)
        }
    }

    /// Public configured user-PIN maximum of the native ePass2003 profile. The remaining
    /// count is not disclosed by this read; no PIN is sent and no attempt is spent.
    public func ePassUserPINLimit(reader: String, expectedCertificate: Data) throws -> TokenPINRetries {
        try ePass2003UserPINLimit(reader: reader, expectedCertificate: expectedCertificate)
    }

    /// Evidence-gated availability of the native ePass2003 user-PIN change (COS 40 08 18 and 40 30 18).
    /// Unavailable until the issuer policy and the non-consuming status probe are
    /// evidenced and the owner has physically accepted the native change on this platform.
    public func ePassPINChangeCapability() -> TokenPINChangeCapability {
        let accepted = TokenPINChangeAcceptance.acceptedPlatforms.contains(TokenPINChangeAcceptance.currentPlatform)
        if TokenPINChangeAcceptance.ownerValidating && accepted {
            return TokenPINChangeCapability(issues: [], platformAccepted: true)
        }
        return TokenPINChangeCapability(
            issues: TokenPINChangeEvidenceRegistry.ePass2003UserGateIssues, platformAccepted: accepted)
    }

    /// Local proposal check against the ePass2003 user-role envelope, before a reader is opened.
    public func validateEPassPINChange(current: String, new: String, confirmation: String) -> TokenPINInputIssue? {
        TokenPINChangeContract.validate(current: current, new: new, confirmation: confirmation,
                                        policy: TokenPINChangeEvidenceRegistry.ePass2003UserPolicy)
    }

    /// One authenticated holder change of the ePass2003 user PIN, behind the full evidence
    /// gate. Local reader only; never part of the bridge, MCP, phone link, Shortcuts or the
    /// unattended service. Stops categorically on any refusal or loss.
    public func changeEPassUserPIN(current: String, new: String, confirmation: String, reader: String,
                                   expectedCertificate: Data, insertion: String, holderConsent: Bool,
                                   progress: ((TokenPINChangeStep) throws -> Void)? = nil) throws -> TokenPINChangeOutcome {
        let outcome = try withEPassToken(reader: reader) { card in
            try card.changeUserPIN(current: current, new: new, confirmation: confirmation, reader: reader,
                                          insertion: insertion, expectedCertificate: expectedCertificate,
                                          holderConsent: holderConsent, progress: progress)
        }
        let log = DiagnosticLog.shared
        if log.isEnabled {
            log.record("token.pin.change", ["result": .code(outcome.result.kind.rawValue),
                                            "remaining": .int(outcome.result.remaining ?? -1)])
        }
        return outcome
    }

    private func withSafeNetToken<T>(reader: String, _ body: (IDPrimeCard) throws -> T) throws -> T {
        try withLocalToken(reader: reader, family: .idPrime) { credential in
            guard case let .idPrime(card) = credential else { throw CardError.cardChanged }
            return try body(card)
        }
    }

    private func withEPassToken<T>(reader: String, _ body: (EPass2003Card) throws -> T) throws -> T {
        try withLocalToken(reader: reader, family: .ePass2003) { credential in
            guard case let .ePass2003(card) = credential else { throw CardError.cardChanged }
            return try body(card)
        }
    }

    /// PIN status and PIN change: a token in a local reader only, on every platform.
    private func withLocalToken<T>(reader: String, family: TokenFamily, _ body: (SigningCredential) throws -> T) throws -> T {
        #if os(macOS) || os(Linux)
        return try withUSBToken(reader: reader, family: family, body)
        #else
        return try withCredential(reader: reader, route: .token(family), requireLocalReader: true, body)
        #endif
    }

    /// Offline validation of a PDF or an XAdES document (detached files keyed by basename).
    public func verify(_ data: Data, isPDF: Bool, detached: [String: Data] = [:]) -> [Validator.Report] {
        isPDF ? Validator.validatePDF(data) : Validator.validateXAdES(data, referencedFiles: detached)
    }

    /// `<name>-semnat.<ext>` next to the input; never overwrites (D-06): appends ` 2`, ` 3`…
    public static func outputURL(for input: URL, pathExtension: String? = nil) -> URL {
        let dir = input.deletingLastPathComponent()
        let base = input.deletingPathExtension().lastPathComponent + "-semnat"
        let ext = pathExtension ?? input.pathExtension
        var candidate = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }
}

/// notBefore / notAfter of an X.509 certificate.
struct X509Validity {
    let notBefore: Date?
    let notAfter: Date?
    var isCurrent: Bool {
        guard let notBefore, let notAfter else { return false }
        let now = Date()
        return notBefore <= now && now <= notAfter
    }

    init(_ cert: Data) throws {
        let der = Data(cert)
        let outer = try DER.element(der, at: 0)
        let tbs = try DER.element(der, at: outer.content.lowerBound)
        guard outer.tag == 0x30, tbs.tag == 0x30, tbs.range.upperBound <= outer.content.upperBound else {
            throw CardError.signFailed("Invalid certificate validity")
        }
        var pos = tbs.content.lowerBound
        func take(_ tag: UInt8, through upper: Int) throws -> Range<Int> {
            let field = try DER.element(der, at: pos)
            guard field.tag == tag, field.range.upperBound <= upper else {
                throw CardError.signFailed("Invalid certificate validity")
            }
            pos = field.range.upperBound
            return field.content
        }
        let end = tbs.content.upperBound
        if pos < end, der[pos] == 0xA0 { _ = try take(0xA0, through: end) }
        _ = try take(0x02, through: end)
        _ = try take(0x30, through: end)
        _ = try take(0x30, through: end)
        let validity = try take(0x30, through: end)
        pos = validity.lowerBound
        func time() throws -> Date? {
            guard pos < validity.upperBound, der[pos] == 0x17 || der[pos] == 0x18 else { return nil }
            let tag = der[pos]
            let bytes = try take(tag, through: validity.upperBound)
            let text = String(decoding: der[bytes], as: UTF8.self)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = tag == 0x17 ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
            return f.date(from: text)
        }
        notBefore = try time()
        notAfter = try time()
        guard pos == validity.upperBound else { throw CardError.signFailed("Invalid certificate validity") }
    }
}
