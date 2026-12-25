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
        public let isEPass2003: Bool
        public let holder: String
        public let subjectDN: String
        public let issuer: String
        /// Issuer CN for display ("MDQSign").
        public let issuerName: String
        public let serialDecimal: String
        public let sha1Hex: String
        public let notAfter: Date?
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

        public init(der: Data, isEPass2003: Bool = false) {
            self.isEPass2003 = isEPass2003
            self.der = der
            holder = Validator.subjectCN(der) ?? "—"
            let subjectDER = try? XAdESSigner.nameDER(der, subject: true)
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

        /// Explicit values (SwiftUI previews, debug demo cards, tests).
        public init(der: Data, holder: String, subjectDN: String, issuer: String, issuerName: String,
                    serialDecimal: String, sha1Hex: String, notAfter: Date?,
                    surname: String? = nil, givenNames: String? = nil, isEPass2003: Bool = false) {
            self.isEPass2003 = isEPass2003
            self.der = der
            self.holder = holder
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

    /// Experimental USB token support (Phase TOK), off by default and switched from the apps' settings.
    /// Only discovery and signing accept the supported STISC ePass2003. Other recognized
    /// profiles never enter the eID authentication path while the switch is enabled.
    public var experimentalTokens: Bool {
        get { optionsLock.lock(); defer { optionsLock.unlock() }; return tokensEnabled }
        set { optionsLock.lock(); tokensEnabled = newValue; optionsLock.unlock() }
    }
    private var certificateByReader: [String: CertificateSummary] = [:]

    private let ePass2003Issuer: Data?
    public init() { ePass2003Issuer = nil }

    /// Internal fixture service, pinned to the test issuer. The shared service always uses MDQSign.
    init(ePass2003Issuer: Data) { self.ePass2003Issuer = ePass2003Issuer }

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

    /// For an explicit token choice, never fall back to the eID when a card is swapped.
    enum Route { case automatic, eid, ePass2003 }

    func withCredential<T>(reader: String?, route: Route = .automatic, progress: ((Step) -> Void)? = nil,
                           requireLocalReader: Bool = false, _ body: (SigningCredential) throws -> T) throws -> T {
        cardLock.lock()
        defer { cardLock.unlock() }
        progress?(.connecting)
        let log = DiagnosticLog.shared
        let started = Date()
        let enabled = experimentalTokens
        do {
            let transport = try transportFactory(reader)
            defer { transport.disconnect() }
            let atr = transport.atr
            if log.isEnabled {
                log.record("card.session", ["reader": .code(DiagnosticLog.readerCode(transport.readerName)),
                                            "atr": .hex(atr.map(TokenRecognizer.diagnosticATR) ?? Data())])
            }
            let result: T
            if enabled, route != .eid, atr == EPass2003Channel.atr {
                progress?(.authenticating)
                result = try body(.ePass2003(try trustedToken(on: transport)))
            } else {
                guard route != .ePass2003 else { throw CardError.cardChanged }
                if enabled || atr == EPass2003Channel.atr, let family = TokenRecognizer.family(atr: atr) {
                    throw UnsupportedTokenError(family: family)
                }
                let card = CosmoXCard(transport: transport)
                if requireLocalReader { try card.requireLocalReader(named: reader) }
                progress?(.authenticating)
                try card.authenticate()
                result = try body(.eid(card))
            }
            log.record("card.session.done", ["ms": .int(Int(Date().timeIntervalSince(started) * 1000))])
            return result
        } catch {
            log.record("card.session.failed", ["error": .code(DiagnosticLog.code(for: error)),
                                               "ms": .int(Int(Date().timeIntervalSince(started) * 1000))])
            throw error
        }
    }

    private func trustedToken(on transport: CardTransport) throws -> EPass2003Card {
        let token = try EPass2003Card(transport: transport) { self.experimentalTokens }
        let valid = ePass2003Issuer.map { Validator.verifiesIssuer(of: token.certificate, issuer: $0) }
            ?? Validator.verifiesOfflineChain(leafDER: token.certificate)
        guard valid else { throw CardError.signFailed("Expected an MDQSign ePass2003 certificate") }
        return token
    }

    #if os(macOS) || os(Linux)
    /// Explicit command-line operations reserve the named reader for the entire operation.
    private func withEPass2003<T>(reader: String, _ body: (EPass2003Card) throws -> T) throws -> T {
        guard experimentalTokens, !reader.isEmpty else { throw UnsupportedTokenError(family: .ePass2003) }
        cardLock.lock()
        defer { cardLock.unlock() }
        let transport = try PCSCTransport(readerName: reader, exclusive: true)
        defer { transport.disconnect() }
        guard transport.atr == EPass2003Channel.atr else { throw CardError.cardChanged }
        transport.unpowerOnDisconnect = true
        return try body(trustedToken(on: transport))
    }

    public func ePass2003Certificate(reader: String) throws -> Data {
        try withEPass2003(reader: reader) { $0.certificate }
    }

    public func withEPass2003Signature<T>(reader: String, expectedSHA256: String,
                                          askingPIN: () throws -> String,
                                          _ body: (Data, (Data) throws -> Data) throws -> T) throws -> T {
        try withEPass2003(reader: reader) { token in
            try SigningCredential.ePass2003(token).withSignature(expectedSHA256: expectedSHA256,
                                                                 askingPIN: askingPIN, body)
        }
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

    /// Certificate without a PIN (reader monitor greets the holder by name).
    public func readCertificate(reader: String? = nil) throws -> CertificateSummary {
        let summary = try withCredential(reader: reader) { credential in
            CertificateSummary(der: try credential.certificate(), isEPass2003: credential.isEPass2003)
        }
        if let reader { remember(summary, in: reader) }
        return summary
    }

    /// Every inserted card with its certificate (PIN-less reads; unreadable cards are skipped).
    public func listCards() -> [CardEntry] {
        let readers = readersWithCards()
        let entries = readers.compactMap { reader in
            (try? readCertificate(reader: reader)).map { CardEntry(reader: reader, certificate: $0) }
        }
        cacheLock.lock()
        certificateByReader = certificateByReader.filter { readers.contains($0.key) }
        cacheLock.unlock()
        return entries
    }

    /// Reader holding the card with this certificate: cache first, then a fresh scan (cards move between readers).
    public func reader(forCertificateSHA1 sha1: String) -> String? {
        func cached() -> String? {
            cacheLock.lock(); defer { cacheLock.unlock() }
            return certificateByReader.first { $0.value.sha1Hex == sha1.lowercased() }?.key
        }
        if let reader = cached(), readersWithCards().contains(reader) { return reader }
        return listCards().first { $0.certificate.sha1Hex == sha1.lowercased() }?.reader
    }

    /// Only identities discovered locally can request a USB token consent prompt.
    func tokenCertificate(for fingerprint: String) -> CertificateSummary? {
        guard experimentalTokens else { return nil }
        return cacheLock.withLock {
            certificateByReader.values.first { $0.isEPass2003 && $0.sha1Hex == fingerprint.lowercased() }
        }
    }

    private func remember(_ summary: CertificateSummary, in reader: String) {
        cacheLock.lock(); certificateByReader[reader] = summary; cacheLock.unlock()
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
        let route: Route = expectedCertificate?.isEPass2003 == true ? .ePass2003 : .eid
        return try withCredential(reader: reader, route: route, progress: progress) { credential in
            let signed = try credential.withSignature(expectedSHA1: expectedCertificateSHA1,
                                                       expectedSHA256: expectedCertificateSHA256,
                                                       expectedDER: expectedCertificate?.der,
                                                       askingPIN: askingPIN, progress: progress) { cert, sign in
                try PAdESSigner().signPDF(pdf, certDER: cert, appearance: appearance, reason: reason) { info in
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
        let route: Route = expectedCertificate?.isEPass2003 == true ? .ePass2003 : .eid
        return try withCredential(reader: reader, route: route, progress: progress) { credential in
            let xml = try credential.withSignature(expectedSHA1: expectedCertificateSHA1,
                                                    expectedDER: expectedCertificate?.der,
                                                    askingPIN: { pin }, progress: progress) { cert, sign in
                try XAdESSigner().sign(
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

    init(_ cert: Data) throws {
        var (h, _) = try DER.header(cert, at: 0)
        var pos = h
        (h, _) = try DER.header(cert, at: pos)
        pos += h
        func skip() throws { let (hh, len) = try DER.header(cert, at: pos); pos += hh + len }
        if cert[pos] == 0xA0 { try skip() }   // version
        try skip()                             // serial
        try skip()                             // signature
        try skip()                             // issuer
        let (vh, _) = try DER.header(cert, at: pos)
        pos += vh                              // into Validity
        func time() throws -> Date? {
            let tag = cert[pos]
            let (th, len) = try DER.header(cert, at: pos)
            let text = String(decoding: cert.subdata(in: (pos + th)..<(pos + th + len)), as: UTF8.self)
            pos += th + len
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = tag == 0x17 ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
            return f.date(from: text)
        }
        notBefore = try time()
        notAfter = try time()
    }
}
