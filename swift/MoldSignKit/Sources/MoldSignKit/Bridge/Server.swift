import Foundation
#if canImport(Network) && !MOLDSIGN_PORTABLE
import Network
#else
import CPCSC
#endif

/// Hosts may present an RF failure before closing the native session.
public protocol ContactlessBridgeTransport: CardTransport {
    func finish(error: Error?)
}

/// Drop-in replica of the MoldSign Server (127.0.0.1:18480) protocol so the
/// msign.gov.md browser "Sign with MoldSign" flow works without the Java suite.
///
/// Embeddable (F-07): `start()`/`stop()` from an app, `run()` from the CLI. Hosts plug in
/// `authorize` (consent + PIN) and `onEvent` (activity log). Card work runs on its own queue; result polls
/// are long-polls held until the session finishes, exactly like the vendor's `Future.get()`.
public final class MoldSignServer {
    public enum TLSIdentityError: Error {
        case missing
        case invalid
    }

    struct Session {
        let origin: String
        var ready = false
        var payload = ""       // JSON body for the poll response
        var contentType = "application/json"
        /// Failure → HTTP 400 + `error: <message>` header, as the vendor answers (the portal reads that header).
        var error: String?
    }

    public static let defaultHTTPPort: UInt16 = 18480
    public static let defaultHTTPSPort: UInt16 = 18443
    static let maxRequestBytes = 64 << 20

    /// Consent hook, called on a background queue. Without a host decision local signing is denied.
    public var authorize: ((BridgeRequest) -> BridgeDecision)?
    /// Set before starting the server to require a host PIN on every request, including website batches.
    public var requiresFreshHostPIN = false
    private var unattended: UnattendedBridge?

    /// Linux service entry point. Configure once before starting a dedicated, byte-only listener.
    public func configureUnattended(clients: Data, pin: Data, certificate: Data) throws {
        guard !isRunning, !allowsFileSystemRoutes, !allowsLegacyDesktopClient,
              previewCertificates == nil, unattended == nil, authorize == nil, remoteCard == nil else {
            throw UnattendedBridge.InvalidCredentials()
        }
        unattended = try UnattendedBridge(clients: clients, pin: pin, certificate: certificate)
        requiresFreshHostPIN = true
    }

    /// Public identities available on demand. Listing must never start an RF session.
    var bridgeSigningService: SigningService = .shared
    public var readerCertificatesEnabled: () -> Bool = { true }
    public var contactlessCertificates: (() -> [SigningService.CertificateSummary])?
    /// Called on the card worker after consent/PIN. The host owns foreground presentation.
    public var openContactlessCard: ((Data) throws -> CardTransport)?

    /// A card that is not in this computer: a paired phone holds it and signs on request
    /// (spec/phone-signer.md §5, PS-08). Native file requests first require host consent. The owner enters the PIN on
    /// that device, which is told the page's origin. While it is chosen it is the only card: pages see no
    /// reader's card and none is ever asked in its place.
    public struct RemoteCard: @unchecked Sendable {
        public let certificate: SigningService.CertificateSummary
        /// One card signature for `request`. `batch` is the same for the documents of one portal batch.
        /// Blocks until the other device answered.
        public let sign: (_ digestInfo: Data, _ request: BridgeRequest, _ batch: String) throws -> Data

        public init(certificate: SigningService.CertificateSummary,
                    sign: @escaping (_ digestInfo: Data, _ request: BridgeRequest, _ batch: String) throws -> Data) {
            self.certificate = certificate
            self.sign = sign
        }
    }
    /// The owner signs with a card on another device. Nil result: the readers sign. Throws when that
    /// device is chosen but cannot be asked right now: pages then see no card, and a request is told why.
    public var remoteCard: (() throws -> RemoteCard?)?

    /// Optional host preview, before PIN authorization. Reused only within the same origin/card/batch for five minutes.
    public var previewPDFEnabled: (() -> Bool)?
    public var previewPDF: ((BridgeRequest, Data) -> PDFStampDecision)?
    // Forgetting a card may run on the UI thread while the serial card worker
    // awaits consent. Never hold this lock through a host callback or card I/O.
    private let batchLock = NSLock()
    private struct ActiveWork {
        var forgotten = Set<String>()
        var stampBatch: String?
    }
    private var activeWork: ActiveWork?
    private struct StampSession {
        let origin: String?
        let requestedCard: String?
        var signingCard: String?
        let placement: PDFStampPlacement?
        var lastUse: Date
    }
    private var stampEpoch = 0
    private var stampSessions: [String: StampSession] = [:]
    func stampPlacement(_ request: BridgeRequest, _ data: Data, batch: String) throws -> PDFStampPlacement? {
        guard let previewPDF else { return nil }
        let epoch = batchLock.withLock { stampEpoch }
        guard previewPDFEnabled?() ?? true else {
            batchLock.withLock { stampSessions[batch] = nil }
            return nil
        }
        let now = Date()
        let requestedCard = request.certificateSHA1?.lowercased()
        let cached = batchLock.withLock { () -> StampSession? in
            activeWork?.stampBatch = batch
            stampSessions = stampSessions.filter { now.timeIntervalSince($0.value.lastUse) < Self.pinSessionTTL }
            guard let entry = stampSessions[batch], entry.origin == request.origin,
                  entry.requestedCard == requestedCard else { return nil }
            stampSessions[batch]?.lastUse = now
            return entry
        }
        if let cached {
            // What the person chose is kept as it was given. Each document gets a copy that fits its pages
            // (all pages), or the editor again when it lacks a chosen page.
            let reused = cached.placement.flatMap { StampPDF.reusable($0, for: data) }
            if cached.placement == nil || reused != nil { return reused?.bound(to: data) }
        }
        guard case let .proceed(placement) = previewPDF(request, data) else { throw Denied() }
        try batchLock.withLock {
            guard stampEpoch == epoch else { throw Denied() }
            if let id = requestedCard ?? cached?.signingCard, activeWork?.forgotten.contains(id) == true { throw Denied() }
            stampSessions[batch] = StampSession(origin: request.origin, requestedCard: requestedCard,
                                                signingCard: cached?.signingCard, placement: placement, lastUse: now)
        }
        return placement?.bound(to: data)
    }
    /// Every answered request, for the activity log.
    public var onEvent: ((BridgeEvent) -> Void)?
    /// Outcome of each signing request (nil = signed), on the work queue. Hosts use it to drop a stored PIN
    /// the card rejected (`CardError.wrongPIN` / `.pinBlocked`) and to show remaining attempts (MAC-05, LNX-11).
    public var errorMessage: ((Error) -> String)?
    public var onSignResult: ((BridgeRequest, Error?) -> Void)?
    /// Host only, on the work queue. The local reader or NFC card's public
    /// certificate after a successful signature, including any output write.
    public var onLocalCardSigned: ((_ certificateDER: Data) -> Void)?
    /// A listener failed, typically EADDRINUSE because the vendor Java server holds the port (MAC-08).
    /// See `isAddressInUse(_:)`.
    public var onListenerError: ((_ port: UInt16, _ error: Error) -> Void)?
    public private(set) var isRunning = false

    private let previewCertificates: [SigningService.CertificateSummary]?
    private let policy: BridgeOriginPolicy
    private let allowsFileSystemRoutes: Bool
    private let allowsLegacyDesktopClient: Bool
    private let tlsP12: Data?
    private let httpPort: UInt16
    private let httpsPort: UInt16
    private var sessions: [String: Session] = [:]
    /// Polls waiting for a pending session (long-poll), keyed by session id. Touched only on `queue`.
    private var waiters: [String: [(Session) -> Void]] = [:]
    private var stopListeners: [() -> Void] = []
    private let queue = DispatchQueue(label: "msign-server")
    private let workQueue = DispatchQueue(label: "msign-server-work")
    private static let p12Password = "u9mUvI9BNb1U9jSbpBKf36YWINVK5XX5KAzql3bILNnjscVfLn"

    public init(policy: BridgeOriginPolicy = .vendorDefault,
                tlsP12: Data? = MoldSignServer.defaultTLSP12(),
                httpPort: UInt16 = MoldSignServer.defaultHTTPPort,
                httpsPort: UInt16 = MoldSignServer.defaultHTTPSPort,
                allowsFileSystemRoutes: Bool = true,
                allowsLegacyDesktopClient: Bool = false,
                previewCertificates: [SigningService.CertificateSummary]? = nil) {
        self.previewCertificates = previewCertificates
        self.allowsFileSystemRoutes = allowsFileSystemRoutes
        self.allowsLegacyDesktopClient = allowsLegacyDesktopClient
        self.policy = policy
        self.tlsP12 = tlsP12
        self.httpPort = httpPort
        self.httpsPort = httpsPort
    }

    /// The localhost.cts.md identity (exported from the MoldSign suite keystore, docs/06).
    /// Order: `MSIGN_TLS_P12` env, installed vendor suite, app bundle, dev checkout (SEC-07, D-03).
    public static func defaultTLSP12() -> Data? {
        var paths: [String] = []
        if let env = ProcessInfo.processInfo.environment["MSIGN_TLS_P12"] { paths.append(env) }
        paths.append("/Applications/STISC/MoldSign/MoldSignData/Server/localhost.p12")
        if let bundled = Bundle.main.url(forResource: "localhost", withExtension: "p12") { paths.append(bundled.path) }
        #if os(Linux) || MOLDSIGN_PORTABLE
        // XDG data dir, Flatpak (/app), distro packages (LNX-13)
        let dataHome = ProcessInfo.processInfo.environment["XDG_DATA_HOME"] ?? NSHomeDirectory() + "/.local/share"
        // Relocatable distributions: executable + share/ or prefix/bin + prefix/share/.
        // Resolve symlinks so a launcher outside the installation still finds its identity.
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let directory = executable.deletingLastPathComponent()
        paths.append(dataHome + "/moldsign/localhost.p12")
        for base in [directory, directory.deletingLastPathComponent()] {
            paths.append(base.appendingPathComponent("share/moldsign/localhost.p12").path)
            paths.append(base.appendingPathComponent("share/moldsign-cli/localhost.p12").path)
        }
        paths += ["/app/share/moldsign/localhost.p12",
                  "/usr/local/share/moldsign/localhost.p12", "/usr/share/moldsign/localhost.p12",
                  "/usr/local/share/moldsign-cli/localhost.p12", "/usr/share/moldsign-cli/localhost.p12"]
        #endif
        paths.append(NSHomeDirectory() + "/Projects/smartcard/swift/MoldSignKit/Resources/localhost.p12")
        for path in paths {
            if let data = FileManager.default.contents(atPath: path) { return data }
        }
        return nil
    }

    /// True for "address already in use" from either listener implementation.
    public static func isAddressInUse(_ error: Error) -> Bool {
        #if canImport(Network) && !MOLDSIGN_PORTABLE
        if let nw = error as? NWError, case .posix(.EADDRINUSE) = nw { return true }
        #endif
        return (error as? POSIXError)?.code == .EADDRINUSE
    }

    #if canImport(Network) && !MOLDSIGN_PORTABLE
    private static func tlsIdentity(from data: Data) -> sec_identity_t? {
        #if os(macOS)
        // Before macOS 15 the system can only import into a keychain, and macOS 14 refuses this file (MAC-28).
        guard #available(macOS 15, *) else { return ownTLSIdentity(from: data) }
        #endif
        return systemTLSIdentity(from: data) ?? ownTLSIdentity(from: data)
    }

    /// The identity read by this program (`PKCS12Identity`), for systems whose importer does not know the file's form.
    static func ownTLSIdentity(from data: Data) -> sec_identity_t? {
        guard let contents = PKCS12Identity.read(data, password: p12Password) else { return nil }
        let issuers = contents.issuers.filter {
            SecCertificateCopyNormalizedIssuerSequence($0) as Data? != SecCertificateCopyNormalizedSubjectSequence($0) as Data?
        }
        return issuers.isEmpty ? sec_identity_create(contents.identity)
            : sec_identity_create_with_certificates(contents.identity, issuers as CFArray)
    }

    private static func systemTLSIdentity(from data: Data) -> sec_identity_t? {
        var items: CFArray?
        var options: [CFString: Any] = [kSecImportExportPassphrase: Self.p12Password]
        // Otherwise macOS stores the key in the login keychain with an ACL for the importing binary: any other build
        // then blocks the TLS handshake on a "wants to sign using key" prompt and the portal hangs.
        if #available(macOS 15, iOS 18, *) { options[kSecImportToMemoryOnly] = true }
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let arr = items as? [[String: Any]], let first = arr.first,
              let identity = first[kSecImportItemIdentity as String] else { return nil }
        // A fresh client may have no cached issuer. Send the intermediate certificates
        // imported with the identity, without duplicating the leaf or sending the root.
        if let chain = first[kSecImportItemCertChain as String] as? [SecCertificate] {
            let issuers = chain.dropFirst().filter {
                SecCertificateCopyNormalizedIssuerSequence($0) as Data? != SecCertificateCopyNormalizedSubjectSequence($0) as Data?
            }
            if !issuers.isEmpty {
                return sec_identity_create_with_certificates(identity as! SecIdentity, issuers as CFArray)
            }
        }
        return sec_identity_create(identity as! SecIdentity)
    }
    #endif

    /// Checks an imported vendor identity before replacing the installed copy.
    public static func validateTLSP12(_ data: Data) throws {
        #if canImport(Network) && !MOLDSIGN_PORTABLE
        guard tlsIdentity(from: data) != nil else { throw TLSIdentityError.invalid }
        #else
        let ctx = data.withUnsafeBytes {
            c_tls_server_new($0.bindMemory(to: UInt8.self).baseAddress, data.count, p12Password)
        }
        guard let ctx else { throw TLSIdentityError.invalid }
        c_tls_server_free(ctx)
        #endif
    }

    // MARK: - Lifecycle

    /// Starts the http (and, with a TLS identity, https) listeners bound to 127.0.0.1 only (SEC-03).
    public func start(requireHTTPS: Bool = false) throws {
        guard !isRunning else { return }
        if requireHTTPS {
            guard let tlsP12 else { throw TLSIdentityError.missing }
            try Self.validateTLSP12(tlsP12)
        }
        #if canImport(Network) && !MOLDSIGN_PORTABLE
        let plain = NWParameters.tcp
        try listen(plain, port: httpPort, isTLS: false)
        MSLog.info("MoldSign server replica (http) on http://127.0.0.1:\(httpPort)")

        // HTTPS with the localhost.cts.md identity (same cert the Java suite uses)
        if let data = tlsP12, let identity = Self.tlsIdentity(from: data) {
            let tlsOpts = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(tlsOpts.securityProtocolOptions, .TLSv12)
            sec_protocol_options_set_local_identity(tlsOpts.securityProtocolOptions, identity)
            do {
                try listen(NWParameters(tls: tlsOpts), port: httpsPort, isTLS: true)
                MSLog.info("MoldSign server replica (https) on https://localhost.cts.md:\(httpsPort)")
            } catch {
                MSLog.info("WARNING: https listener failed: \(error)")
                if requireHTTPS { stop(); throw error }
            }
        } else {
            MSLog.info("WARNING: localhost.p12 not found — https listener disabled")
            if requireHTTPS { stop(); throw TLSIdentityError.invalid }
        }
        #else
        do {
            try startPOSIX(requireHTTPS: requireHTTPS)
        } catch {
            stop()
            throw error
        }
        #endif
        isRunning = true
    }

    public func stop() {
        stopListeners.forEach { $0() }
        stopListeners.removeAll()
        batchLock.withLock {
            pinSessions.removeAll()
            activeWork = nil
            stampEpoch += 1
            stampSessions.removeAll()
        }
        isRunning = false
    }

    /// CLI entry point: start and park the main thread.
    public func run() throws -> Never {
        try start()
        MSLog.info("Ctrl+C to stop. Card operations will be performed on demand.")
        dispatchMain()
    }

    #if canImport(Network) && !MOLDSIGN_PORTABLE
    private func listen(_ params: NWParameters, port: UInt16, isTLS: Bool) throws {
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] conn in self?.handle(conn, isTLS: isTLS) }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                MSLog.info("[ERR] listener :\(port) failed: \(error)")
                self?.onListenerError?(port, error)
            }
        }
        listener.start(queue: queue)
        stopListeners.append { listener.cancel() }
    }

    // MARK: - Connection handling

    private func handle(_ conn: NWConnection, isTLS: Bool) {
        conn.start(queue: queue)
        receiveFull(conn, into: Data()) { [weak self] (req: Data?) in
            guard let self = self, let req = req else { conn.cancel(); return }
            self.route(req, isTLS: isTLS) { resp in
                conn.send(content: resp, completion: .contentProcessed { _ in conn.cancel() })
            }
        }
    }

    private func receiveFull(_ conn: NWConnection, into acc: Data, done: @escaping (Data?) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 22) { data, _, isComplete, err in
            var acc = acc
            if let data = data { acc.append(data) }
            if acc.count > Self.maxRequestBytes {
                done(nil)
            } else if Self.httpComplete(acc) || isComplete || err != nil {
                done(err == nil && !acc.isEmpty ? acc : nil)
            } else {
                self.receiveFull(conn, into: acc, done: done)
            }
        }
    }

    #endif

    #if !(canImport(Network) && !MOLDSIGN_PORTABLE)
    /// Linux / portable: POSIX sockets on 127.0.0.1, TLS via OpenSSL with the same p12 (LNX-05).
    private func startPOSIX(requireHTTPS: Bool) throws {
        func handler(isTLS: Bool) -> (Data, @escaping (Data) -> Void) -> Void {
            { [weak self] raw, reply in
                guard let self else { return }
                self.queue.async { self.route(raw, isTLS: isTLS, reply: reply) }
            }
        }
        do {
            let http = try POSIXHTTPListener(port: httpPort, tls: nil, maxRequestBytes: Self.maxRequestBytes, handler: handler(isTLS: false))
            stopListeners.append { http.stop() }
            MSLog.info("MoldSign server replica (http) on http://127.0.0.1:\(httpPort)")
        } catch {
            MSLog.info("[ERR] listener :\(httpPort) failed: \(error)")
            onListenerError?(httpPort, error)
            throw error
        }
        guard let p12 = tlsP12 else {
            MSLog.info("WARNING: localhost.p12 not found — https listener disabled")
            return
        }
        let ctx = p12.withUnsafeBytes { c_tls_server_new($0.bindMemory(to: UInt8.self).baseAddress, p12.count, Self.p12Password) }
        guard let ctx else {
            MSLog.info("WARNING: could not load the TLS identity — https listener disabled")
            if requireHTTPS { throw TLSIdentityError.invalid }
            return
        }
        do {
            let https = try POSIXHTTPListener(port: httpsPort, tls: ctx, maxRequestBytes: Self.maxRequestBytes, handler: handler(isTLS: true))
            stopListeners.append { https.stop() }
            MSLog.info("MoldSign server replica (https) on https://localhost.cts.md:\(httpsPort)")
        } catch {
            MSLog.info("[ERR] listener :\(httpsPort) failed: \(error)")
            onListenerError?(httpsPort, error)
            if requireHTTPS { throw error }
        }
    }
    #endif

    static func httpComplete(_ data: Data) -> Bool { BridgeWireFormat.httpComplete(data) }
    static func queryItems(_ path: String) -> [String: String] { BridgeWireFormat.queryItems(path) }

    // MARK: - Routing

    private func route(_ raw: Data, isTLS: Bool, reply: @escaping (Data) -> Void) {
        guard let headEnd = raw.range(of: Data("\r\n\r\n".utf8)) else {
            reply(BridgeWireFormat.respond(400, "", contentType: "text/plain", origin: nil)); return
        }
        let head = String(decoding: raw[raw.startIndex..<headEnd.lowerBound], as: UTF8.self)
        let body = raw.subdata(in: headEnd.upperBound..<raw.endIndex)
        guard BridgeWireFormat.contentLength(head) == body.count else {
            reply(BridgeWireFormat.respond(400, "", contentType: "text/plain", origin: nil)); return
        }
        let lines = head.split(separator: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { reply(BridgeWireFormat.respond(400, "", contentType: "text/plain", origin: nil)); return }
        let method = String(parts[0])
        let fullPath = String(parts[1])
        MSLog.info("[REQ] body=\(body.count)B")
        // Request bodies may carry PINs or document content; never emit them to diagnostics.
        let path = fullPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0].description
        guard path.hasPrefix("/") else {
            reply(BridgeWireFormat.respond(400, "", contentType: "text/plain", origin: nil)); return
        }
        if DiagnosticLog.shared.isEnabled {
            // The first two parts of the path name the operation; what follows can be an identifier.
            let route = path.split(separator: "/").prefix(2).joined(separator: ".")
            DiagnosticLog.shared.record("bridge.request", ["method": .code(method), "route": .code(route.isEmpty ? "root" : route),
                                                          "body": .int(body.count)])
        }
        let query = Self.queryItems(fullPath)
        guard let source = BridgeRequestSource(headers: lines.dropFirst(), port: isTLS ? httpsPort : httpPort) else {
            reply(BridgeWireFormat.respondJSON(403, #"{"error":"invalid request source"}"#, origin: nil))
            return
        }
        if let service = unattended {
            guard source.origin == nil, !source.hasFetchMetadata,
                  let client = service.client(headers: lines.dropFirst()) else {
                reply(BridgeWireFormat.respondJSON(403, #"{"error":"access denied"}"#, origin: nil))
                return
            }
            routeAutomation(method, fullPath, body, client: client, isTLS: isTLS, reply: reply)
            return
        }
        let caller = source.origin
        // Never reflect a caller-controlled authority into the async result Location.
        let host = isTLS ? "https://localhost.cts.md:\(httpsPort)" : "http://localhost.cts.md:\(httpPort)"
        let reply: (Data) -> Void = { [weak self] resp in
            let status = Int(String(decoding: resp.prefix(12).dropFirst(9), as: UTF8.self)) ?? 0
            self?.onEvent?(BridgeEvent(origin: caller, method: method, path: path, status: status))
            reply(resp)
        }

        // Only the Java signing certificate chooser sends the vendor header.
        // The host's explicit desktop setting permits this one listing request.
        let legacyChooser = method == "GET" && fullPath == "/certificates?private_only=true"
            && source.moldSignHeader == "DesktopSuiteClient"
        let legacyDesktop = allowsLegacyDesktopClient && allowsFileSystemRoutes && authorize != nil
            && caller == nil && !source.hasFetchMetadata
            && (legacyChooser || Self.isLegacyDesktopRoute(method: method, path: path))
        guard policy.allows(origin: caller) || legacyDesktop else {
            MSLog.info("[DENY] unapproved bridge source")
            reply(BridgeWireFormat.respondJSON(403, #"{"error":"origin not allowed"}"#, origin: nil))
            return
        }
        let origin = caller ?? "*"

        if method == "OPTIONS" {
            reply(BridgeWireFormat.respond(200, "", contentType: "text/plain", origin: origin,
                          extra: ["Access-Control-Allow-Methods: GET, POST, OPTIONS",
                                  "Access-Control-Allow-Private-Network: true"]))
            return
        }

        // Explicit certificate previews are enumeration-only and never touch a card or sign data.
        if previewCertificates != nil && !((method == "GET" && ["/hello", "/certificates", "/certificates/"].contains(path))
            || (method == "POST" && path == "/certificates/refresh")) {
            reply(BridgeWireFormat.respondJSON(403, #"{"error":"Demo identities: signing is disabled"}"#, origin: origin))
            return
        }

        // Sandboxed hosts accept document bytes, never filesystem paths supplied by a website.
        // Check before parsing payloads, creating sessions, or reaching consent/card operations.
        if previewCertificates == nil && !allowsFileSystemRoutes && !(path == "/certificates" || path == "/certificates/"
            || path == "/sign/data" || path.hasPrefix("/sign/data/PKCS11/")) {
            reply(BridgeWireFormat.respondJSON(403, #"{"error":"filesystem routes disabled"}"#, origin: origin))
            return
        }

        // Path-based document access is native-only, even for allowlisted browser origins.
        // Fetch metadata also identifies browsers that omit Origin (e.g. same-origin GET).
        let isFileSystemRoute = path == "/sign/pdf" || path.hasPrefix("/sign/pdf/")
            || path == "/sign/file" || path.hasPrefix("/sign/file/")
            || path == "/verify/pdf" || path.hasPrefix("/verify/pdf/")
        if isFileSystemRoute && (caller != nil || source.hasFetchMetadata) {
            reply(BridgeWireFormat.respondJSON(403, #"{"error":"filesystem routes require a native client"}"#, origin: origin))
            return
        }

        switch (method, path) {
        case ("GET", "/hello"):
            reply(BridgeWireFormat.respond(200, "Hello world", contentType: "text/plain", origin: origin))
        case ("POST", "/certificates/refresh"):
            // listCards reads inserted certificates on every request; there is no stale provider cache.
            reply(BridgeWireFormat.respond(200, "", contentType: "application/json", origin: origin))
        case ("GET", "/certificates"), ("GET", "/certificates/"):
            workQueue.async { [weak self] in
                guard let self else { return }
                reply(BridgeWireFormat.respondJSON(200, self.certificatesJSON(), origin: caller))
            }
        case ("POST", "/sign/data"):
            let accept = BridgeWireFormat.headerValue(head, "Accept") ?? "application/json"
            reply(startSignData(body: body, accept: accept, caller: caller, origin: origin, host: host,
                                usePinSession: query["use_pin_session"]))
        case ("GET", _) where path.hasPrefix("/sign/data/PKCS11/"):
            poll(path: path, origin: origin, keepPinSession: query["keep_pin_session"] == "1", reply: reply)
        case ("POST", "/sign/pdf"):
            reply(startSignPDF(body: body, caller: caller, origin: origin, host: host))
        case ("GET", _) where path.hasPrefix("/sign/pdf/PKCS11/"):
            poll(path: path, origin: origin, keepPinSession: query["keep_pin_session"] == "1", reply: reply)
        case ("POST", "/sign/file"):
            reply(startSignFile(body: body, caller: caller, origin: origin, host: host))
        case ("GET", _) where path.hasPrefix("/sign/file/PKCS11/"):
            poll(path: path, origin: origin, keepPinSession: query["keep_pin_session"] == "1", reply: reply)
        default:
            reply(BridgeWireFormat.respondJSON(404, #"{"error":"not found"}"#, origin: origin))
        }
    }

    /// A separate protocol surface. No browser fallback, file routes, PIN sessions or CORS.
    private func routeAutomation(_ method: String, _ target: String, _ body: Data,
                                 client: String, isTLS: Bool,
                                 reply: @escaping (Data) -> Void) {
        let denied = BridgeWireFormat.respondJSON(403, #"{"error":"access denied"}"#, origin: nil)
        switch (method, target) {
        case ("GET", "/certificates"), ("GET", "/certificates?private_only=true"):
            workQueue.async { [weak self] in
                guard let self else { return }
                reply(BridgeWireFormat.respondJSON(200, self.certificatesJSON(), origin: nil))
            }
        case ("POST", "/sign/data"):
            let host = isTLS ? "https://localhost.cts.md:\(httpsPort)" : "http://127.0.0.1:\(httpPort)"
            reply(startSignData(body: body, accept: "application/json", caller: nil, origin: client, host: host))
        default:
            let parts = target.split(separator: "/", omittingEmptySubsequences: false)
            guard method == "GET", parts.count == 6, target.hasPrefix("/sign/data/PKCS11/"),
                  parts[4].utf8.count == 24, parts[4].allSatisfy(\.isHexDigit), parts[5] == "Any" else {
                reply(denied)
                return
            }
            poll(path: target, origin: client, keepPinSession: false, reply: reply)
        }
    }

    /// The legacy Java desktop client omits the bridge header for these routes. Support is
    /// opt-in, unavailable to sandboxed hosts and CLI servers without a consent callback.
    /// A browser Origin (including null) never qualifies for native access.
    static func isLegacyDesktopRoute(method: String, path: String) -> Bool {
        if method == "GET" {
            if path == "/hello" { return true }
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            return components.count == 5 && components[0].isEmpty && components[1] == "sign"
                && ["pdf", "file"].contains(components[2]) && components[3] == "PKCS11"
                && components[4].count == 24 && components[4].allSatisfy { $0.isHexDigit }
        }
        return method == "POST" && ["/certificates/refresh", "/sign/pdf", "/sign/file"].contains(path)
    }

    // MARK: - Responses

    /// `origin` nil → no CORS headers (denied callers get nothing a browser could read).

    /// `201 Created` exactly like the vendor's Jersey `Response.created(uri).header("sessionId", id)`: no body.
    /// mpass's jQuery login code continues only from `.fail`, i.e. when the empty body doesn't parse as JSON;
    /// a JSON body sends it to `.done`, where it does nothing (stuck on "Introduceți PIN-ul semnăturii").

    // MARK: - /certificates

    /// Every inserted card (several eID cards can be connected), like the vendor's GlobalCertificateProvider.
    /// Built with JSONSerialization: any holder name (diacritics, quotes, control bytes) stays valid JSON;
    /// the portal shows "no available signatures" for an empty list OR for a body it can't parse.
    private func certificatesJSON() -> String {
        var seen = Set<String>()
        // nil: the readers are the source. Empty: the phone is chosen but cannot be asked now.
        let remote: [SigningService.CertificateSummary]?
        do { remote = try remoteCard?().map { [$0.certificate] } } catch { remote = [] }
        let certificates = previewCertificates ?? remote ?? ((contactlessCertificates?() ?? []) + (readerCertificatesEnabled() ? bridgeSigningService.listCards().map(\.certificate) : []))
            .filter { seen.insert($0.sha1Hex).inserted }
        // The portals behind this bridge know the Moldovan authorities only. A card of another
        // country in a reader is not offered to them, so no page can ask it for a signature.
        let national = certificates.filter { $0.country == .moldova }
        let exposed = unattended.map { service in national.filter { $0.der == service.card.der } } ?? national
        let models: [[String: Any]] = exposed.enumerated().map { index, entry in
            let cert = entry.der
            // A renewed certificate can have the same subject as its predecessor.
            // Display a stable distinction while preserving the portal's exact DER selector.
            let cn: String
            if entry.isUSBToken {
                let expiry = entry.notAfter.map { ISO8601DateFormatter().string(from: $0).prefix(10) } ?? "—"
                cn = "\(entry.holder) · \(expiry) · SHA-256 \(cert.sha256().hexString.prefix(16))"
            } else {
                cn = entry.holder
            }
            return [
                "certificateId": entry.sha1Hex,
                "label": entry.isUSBToken ? cn : cn + UUID().uuidString.prefix(4).lowercased(),
                "providerId": "libbit4xpki.dylib-\(index)",
                "policy": "1.2.498.3.32.1.1",
                // The vendor prints the subject's O here, and Java's "null" when a personal certificate has none.
                "certificateName": "\(cn) (\(entry.organization ?? "null")) (1.2.498.3.32.1.1)",
                // decoded names (Java's X500Principal gives Unicode too), not the XAdES \XX escapes
                "subjectDN": entry.subjectDN,
                "issuerDN": entry.issuer,
                "authority": false, "trusted": true, "verified": 0, "privateKeyPresent": true,
                "certificateBase64": cert.base64EncodedString(),
            ]
        }
        let body = try? JSONSerialization.data(withJSONObject: ["certificateModel": models], options: [.withoutEscapingSlashes])
        return body.map { String(decoding: $0, as: UTF8.self) } ?? #"{"certificateModel":[]}"#
    }

    // MARK: - Small helpers

    // MARK: - Signing sessions

    /// Registers a pending session (called on `queue` from `route`) and runs `work` on the card queue.
    private func newSession(origin: String, _ work: @escaping (_ id: String, _ session: inout Session) -> Void) -> String {
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))
        sessions[id] = Session(origin: origin)
        workQueue.async { [weak self] in
            guard let self else { return }
            var s = Session(origin: origin)
            self.batchLock.withLock { self.activeWork = ActiveWork() }
            work(id, &s)
            self.batchLock.withLock { self.activeWork = nil }
            s.ready = true
            self.queue.async { [weak self] in self?.complete(id, s) }
        }
        return id
    }

    private func complete(_ id: String, _ session: Session) {
        if let pending = waiters.removeValue(forKey: id), !pending.isEmpty {
            sessions.removeValue(forKey: id)
            pending.forEach { $0(session) }
        } else {
            sessions[id] = session
        }
    }

    /// Long-poll, like the vendor (`Scheduler.getResult` → `Future.get()`): the GET is answered only when
    /// the session has finished. Never 303: browsers follow at most 20 redirects, and consent + PIN entry
    /// take longer than that (the 0.5 s/303 variant made browser signing fail).
    private func poll(path: String, origin: String, keepPinSession: Bool, reply: @escaping (Data) -> Void) {
        let id = path.split(separator: "/").dropFirst(3).first.map(String.init) ?? ""
        guard let session = sessions[id], session.origin == origin else {
            reply(BridgeWireFormat.respondJSON(404, #"{"error":"unknown session"}"#, origin: unattended == nil ? origin : nil, extra: ["error: unknown session"]))
            return
        }
        let answer: (Session) -> Void = { [weak self] s in
            guard let self else { return }
            // A POST alone never authorizes the next document. Decide only after the long-poll completes.
            self.batchLock.withLock {
                if keepPinSession && s.error == nil { self.pinSessions[id]?.kept = true }
                else { self.pinSessions[id] = nil }
            }
            reply(self.sessionResponse(s, origin: self.unattended == nil ? origin : nil))
        }
        if session.ready {
            sessions.removeValue(forKey: id)
            answer(session)
        } else {
            waiters[id, default: []].append(answer)
        }
    }

    private func sessionResponse(_ s: Session, origin: String?) -> Data {
        guard let error = s.error else { return BridgeWireFormat.respond(200, s.payload, contentType: s.contentType, origin: origin) }
        // header values must stay on one line and ASCII
        let headerSafe = String(error.unicodeScalars.map { $0.isASCII && $0.value >= 0x20 ? Character($0) : " " })
        return BridgeWireFormat.respond(400, s.payload, contentType: s.contentType, origin: origin, extra: ["error: \(headerSafe)"])
    }

    struct Denied: Error, CustomStringConvertible {
        var description: String { "user denied the signing request" }
    }

    // MARK: - PIN sessions (multi-document portal batches, MAC-19)

    /// A portal can send the first or a later retained ID as `use_pin_session`. Each ID needs
    /// its own successful `keep_pin_session=1` poll. They all share the original approval and deadline.
    private struct PinSession {
        let originalID: String
        let origin: String
        let certificate: SigningService.CertificateSummary
        let deadline: ContinuousClock.Instant
        /// A paired phone handles its own PIN. Only the batch identifier is sent back to it.
        let pin: String?
        let contactless: Bool
    }
    private var pinSessions: [String: (approval: PinSession, kept: Bool)] = [:]
    static let pinSessionTTL: TimeInterval = 300
    var batchNow: () -> ContinuousClock.Instant = { ContinuousClock.now }

    /// End only this card's browser batches. Signed results and pending polls
    /// are independent of these short-lived credentials and stay available.
    public func forgetCard(certificateSHA1: String) {
        let id = certificateSHA1.lowercased()
        guard !id.isEmpty else { return }
        batchLock.withLock {
            activeWork?.forgotten.insert(id)
            pinSessions = pinSessions.filter { $0.value.approval.certificate.sha1Hex != id }
            stampSessions = stampSessions.filter { $0.value.requestedCard != id && $0.value.signingCard != id }
        }
    }

    /// Caller holds batchLock. The page can omit the certificate, so associate
    /// its preview with the actual signer once known. A request already running
    /// when the card was forgotten must not restore any of its cached state.
    private func retainBatch(for id: String) -> Bool {
        let keep = activeWork?.forgotten.contains(id) == false
        if let batch = activeWork?.stampBatch {
            if keep { stampSessions[batch]?.signingCard = id }
            else { stampSessions[batch] = nil }
        }
        return keep
    }

    /// Caller holds batchLock. An alias is valid only for the original origin, card and deadline.
    private func retainedBatch(_ session: String, origin: String, remote: RemoteCard? = nil) -> PinSession? {
        guard let record = pinSessions[session], record.kept, record.approval.origin == origin else { return nil }
        let entry = record.approval
        guard batchNow() < entry.deadline else {
            expireBatch(entry.originalID)
            return nil
        }
        if let remote {
            guard entry.pin == nil, entry.certificate.der == remote.certificate.der else { return nil }
        } else if entry.pin == nil { return nil }
        return entry
    }

    /// Caller holds batchLock. Remove the approval and all retained or pending aliases together.
    private func expireBatch(_ originalID: String) {
        pinSessions = pinSessions.filter { $0.value.approval.originalID != originalID }
    }

    /// Caller holds batchLock. Expire unused and uncollected credentials even if the page goes away.
    private func rememberBatch(_ session: String, _ entry: PinSession) {
        let deadline = entry.deadline
        guard batchNow() < deadline else { return }
        pinSessions[session] = (entry, false)
        guard session == entry.originalID else { return }
        // Capture only the deadline and identifier, never the PIN.
        Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self else { return }
            self.batchLock.withLock { self.expireBatch(session) }
        }
    }

    // MARK: - A card on another device (PS-08)

    /// The remote card that signs `request`, or nil when a reader does.
    private func remoteTarget(_ request: BridgeRequest) throws -> RemoteCard? {
        guard let remote = try remoteCard?() else { return nil }
        // The page names a card it was shown earlier, from a reader: that card is not asked behind the owner's choice.
        if let requested = request.requestedCertificateDER, requested != remote.certificate.der {
            throw CardError.cardChanged
        }
        if let wanted = request.certificateSHA1, wanted.lowercased() != remote.certificate.sha1Hex {
            throw CardError.cardChanged
        }
        return remote
    }

    /// The batch `session` belongs to: the one `usePinSession` started, if it is still this origin's and
    /// this card's; otherwise its own.
    private func remoteBatch(session: String, usePinSession: String?, origin: String?, remote: RemoteCard) throws -> String {
        batchLock.lock(); defer { batchLock.unlock() }
        guard retainBatch(for: remote.certificate.sha1Hex) else { throw Denied() }
        guard let origin, !requiresFreshHostPIN else { return session }
        if let usePinSession, let approval = retainedBatch(usePinSession, origin: origin, remote: remote) {
            rememberBatch(session, approval)
            return approval.originalID
        }
        rememberBatch(session, PinSession(originalID: session, origin: origin, certificate: remote.certificate,
                                          deadline: batchNow() + .seconds(Self.pinSessionTTL),
                                          pin: nil, contactless: false))
        return session
    }

    /// One signature from the remote card, accepted only if it is that card's signature of this digest.
    private func remoteSignature(_ remote: RemoteCard, _ digestInfo: Data, _ request: BridgeRequest, batch: String) throws -> Data {
        let signature = try remote.sign(digestInfo, request, batch)
        guard PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: digestInfo,
                                             certificateDER: remote.certificate.der) else {
            throw CardError.signFailed("The signature does not belong to the chosen card")
        }
        return signature
    }

    private func signPDFRemotely(_ pdf: Data, remote: RemoteCard, request: BridgeRequest, batch: String,
                                 appearance: PDFStampPlacement?) throws -> Data {
        try appearance?.validate(document: pdf)
        if let appearance, !StampPDF.canApply(appearance, to: pdf) { throw StampPDF.fail() }
        return try PAdESSigner().signPDF(pdf, certDER: remote.certificate.der, appearance: appearance) { digestInfo in
            try self.remoteSignature(remote, digestInfo, request, batch: batch)
        }
    }

    private func signXAdESRemotely(documents: [(URL, Data?)], format: XAdESSigner.Format, type: XAdESSigner.SigType,
                                   digest: XAdESSigner.DigestAlgorithm, remote: RemoteCard, request: BridgeRequest,
                                   batch: String) throws -> Data {
        try XAdESSigner().sign(documents: documents, format: format, type: type, digest: digest,
                               certDER: remote.certificate.der, chainDER: [ChainCerts.mdQSign],
                               signBlock: { bytes in
                                   try self.remoteSignature(remote, digest.digestInfo(of: bytes), request, batch: batch)
                               },
                               tsaBlock: { data in try PAdESSigner.fetchTimestampToken(data: data) },
                               ocspDerBlock: { issuer, c in try XAdESSigner.fetchOCSPResponse(issuerDER: issuer, certDER: c) })
    }

    /// What the browser sees in the `error` header / body.
    static func message(for error: Error) -> String {
        if let denied = error as? Denied { return denied.description }
        // Refused or left unanswered on the phone: the page hears what a refusal on this computer says.
        if error is CancellationError { return Denied().description }
        if let failure = error as? PhoneSignerFailure {
            switch failure.code {
            case .declined, .cancelled: return Denied().description
            case .connectionLost: return "The phone that holds the card is not connected"
            case .busy: return "The phone is busy with another card operation"
            case .noCard: return "No card is chosen on the phone"
            case .unsupported, .invalidRequest: return "The app on the phone cannot sign this request"
            default: return "Signing on the phone failed"
            }
        }
        if error is PhoneSignerLinkFailure || error is PhoneSignerHandshakeFailure {
            return "The phone that holds the card is not connected"
        }
        return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }

    /// The host must approve every local signature or its bounded portal batch.
    struct Authorization {
        let pin: String
        /// The approved card, if the host or a previous document in the batch selected one.
        let certificateSHA1: String?
        var contactless: Bool = false
        var approvedDER: Data?
        /// Only a new host decision sets a deadline. Reused requests retain the original approval.
        var batchDeadline: ContinuousClock.Instant?
        var tokenFamily: TokenFamily?
        var tokenBinding: Int?
        var usesSignaturePIN = false
        var idPrimeMPass: IDPrimeMPassSelection?
        /// The gated driver-free native md940 SHA-1 MPass path (no installed client).
        var nativeIDPrimeMPass = false

        // The legacy card ID routes requests. Match the actual certificate before reusing a PIN.
        func expectedDER(requested: Data?) throws -> Data? {
            let supplied = requested?.isEmpty == true ? nil : requested
            if let approvedDER, let supplied, approvedDER != supplied { throw CardError.cardChanged }
            return approvedDER ?? supplied
        }
    }

    /// Keep the approved card with this request through completion, even when the
    /// website omitted it or a later document reuses the same batch decision.
    private func authorization(for request: inout BridgeRequest, session: String?, requestPIN: String?,
                               xadesAlgorithm: String? = nil, mpassLogin: Bool = false) throws -> Authorization {
        if let service = unattended {
            guard request.operation == .signData, requestPIN == nil, request.origin == nil else { throw Denied() }
            return try service.authorization()
        }
        guard let authorize else { throw Denied() }
        // Only a previously discovered USB certificate can opt in. Neither a website
        // PIN, an eID batch session nor MSIGN_PIN can authorize this request.
        if let target = request.certificateSHA1, readerCertificatesEnabled(),
           let entry = try bridgeSigningService.tokenEntry(for: target, requestedDER: request.requestedCertificateDER) {
            let token = entry.certificate
            guard case .token(let family) = try SigningService.Route(expected: token) else { throw CardError.cardChanged }
            request.tokenReader = entry.reader
            request.tokenCertificateDER = token.der
            request.isEPass2003 = token.isEPass2003
            request.isIDPrime = token.isIDPrime
            request.isSafeNetClient = token.isSafeNetClient
            request.isCryptoMateClient = token.isCryptoMateClient
            request.usesSignaturePIN = token.usesSignaturePIN
            request.requiresNativePIN = true
            request.batchSession = nil
            request.certificateHolder = token.holder
            let sha256 = xadesAlgorithm.map { ["SHA-256", "SHA256"].contains($0.uppercased()) } ?? true
            let selection: IDPrimeMPassSelection?
            var nativeIDPrimeMPass = false
            if mpassLogin, family == .idPrime, !token.usesSignaturePIN {
                #if os(iOS)
                // iOS has the native USB reader only. Never suggest installing a desktop client.
                guard bridgeSigningService.safeNetMPassEnabled else { throw IDPrimeMPassError.mobileUnsupported }
                #else
                guard bridgeSigningService.safeNetMPassEnabled else { throw IDPrimeMPassError.unavailable }
                #endif
                if bridgeSigningService.prefersInstalledIDPrimeMPass, bridgeSigningService.idPrimeMPassProvider != nil {
                    selection = try bridgeSigningService.prepareIDPrimeMPass(reader: entry.reader, certificate: token.der)
                    request.usesIDPrimeMPassProvider = true
                } else {
                    // Driver-free native md940 SHA-1, scoped to the exact gated MPass login.
                    try token.checkTokenSignature(sha256: sha256, documentCount: request.documentCount,
                                                  idPrimeMPassSHA1: true)
                    request.usesNativeIDPrimeMPass = true
                    nativeIDPrimeMPass = true
                    selection = nil
                }
            } else {
                try token.checkTokenSignature(sha256: sha256, documentCount: request.documentCount)
                selection = nil
            }
            guard case .allow(let pin?, let selected, nil) = authorize(request),
                  selected?.lowercased() == token.sha1Hex, family.acceptsPIN(pin)
            else { throw Denied() }
            return Authorization(pin: pin, certificateSHA1: token.sha1Hex, approvedDER: token.der,
                                 tokenFamily: family, tokenBinding: token.tokenBinding,
                                 usesSignaturePIN: token.usesSignaturePIN, idPrimeMPass: selection,
                                 nativeIDPrimeMPass: nativeIDPrimeMPass)
        }
        let auth: Authorization
        if !requiresFreshHostPIN, let origin = request.origin, let session,
           let entry = batchLock.withLock({ retainedBatch(session, origin: origin) }), let pin = entry.pin {
            request.batchSession = entry.originalID
            auth = Authorization(pin: pin, certificateSHA1: entry.certificate.sha1Hex,
                                 contactless: entry.contactless, approvedDER: entry.certificate.der)
        } else {
            request.batchSession = nil
            auth = try authorizedPIN(request, requestPIN: requestPIN, authorize: authorize)
        }
        if request.certificateSHA1 == nil { request.certificateSHA1 = auth.certificateSHA1 }
        return auth
    }

    private func authorizedPIN(_ request: BridgeRequest, requestPIN: String?,
                               authorize: (BridgeRequest) -> BridgeDecision) throws -> Authorization {
        // Freeze the selected transport before showing consent/PIN. A withdrawn NFC
        // identity must fail, never silently route the same PIN to a USB reader.
        let selected = openContactlessCard == nil ? nil : contactlessCertificates?().first {
            request.certificateSHA1 == nil || $0.sha1Hex == request.certificateSHA1?.lowercased()
        }
        var authorizationRequest = request
        authorizationRequest.requiresNativePIN = requiresFreshHostPIN || request.origin == nil || selected != nil
        if let selected {
            authorizationRequest.contactlessCard = true
            authorizationRequest.certificateSHA1 = selected.sha1Hex
            authorizationRequest.certificateHolder = selected.holder
        }
        guard case let .allow(hostPIN, hostCert, trustDeadline) = authorize(authorizationRequest) else { throw Denied() }
        let now = batchNow()
        if let trustDeadline, trustDeadline <= now { throw Denied() }
        // A new batch near the end of site trust cannot renew that permission.
        let batchLimit = now + .seconds(Self.pinSessionTTL)
        let deadline = request.origin != nil && !requiresFreshHostPIN ? min(batchLimit, trustDeadline ?? batchLimit) : nil
        if let selected {
            guard let hostPIN, !hostPIN.isEmpty,
                  hostCert == nil || hostCert == selected.sha1Hex else { throw Denied() }
            return Authorization(pin: hostPIN, certificateSHA1: selected.sha1Hex, contactless: true,
                                 approvedDER: selected.der, batchDeadline: deadline)
        }
        if !authorizationRequest.requiresNativePIN, let pin = requestPIN, !pin.isEmpty {
            return Authorization(pin: pin, certificateSHA1: hostCert, batchDeadline: deadline)
        }
        guard let hostPIN, !hostPIN.isEmpty else { throw Denied() }
        return Authorization(pin: hostPIN, certificateSHA1: hostCert, batchDeadline: deadline)
    }

    private func startSignData(body: Data, accept: String, caller: String?, origin: String, host: String,
                               usePinSession: String? = nil) -> Data {
        let m = BridgeWireFormat.parseJSON(body)
        let responseOrigin = unattended == nil ? origin : nil
        if let service = unattended, !service.accepts(m) {
            return BridgeWireFormat.respondJSON(403, #"{"error":"access denied"}"#, origin: nil)
        }
        let certDER: Data?
        do { certDER = try BridgeWireFormat.signingCertificate(json: m) }
        catch { return BridgeWireFormat.respondJSON(400, #"{"error":"invalid certificate"}"#, origin: responseOrigin) }
        guard let dataB64 = m["data"] as? String, let raw = Data(base64Encoded: dataB64) else {
            return BridgeWireFormat.respondJSON(400, #"{"error":"missing data"}"#, origin: responseOrigin)
        }
        let contentType = (m["contentType"] as? String) ?? ""
        let requestedFormat = m["signFormat"] as? String
        let signFormat = requestedFormat == "XAdES-BES" ? "XAdES-BES" : requestedFormat == "XAdES-C" ? "XAdES-C" : "XAdES-T"
        let algorithm = m["algorithm"] as? String
        let documentName = contentType.lowercased() == "pdf" ? "document.pdf" : nil
        let request = withCertificate(BridgeRequest(origin: caller, operation: .signData,
                                                    documentName: documentName, documentNames: documentName.map { [$0] } ?? [], contentBytes: raw.count,
                                                    format: contentType.lowercased() == "pdf" ? "PAdES-T" : signFormat,
                                                    pinIncluded: !((m["pin"] as? String) ?? "").isEmpty,
                                                    algorithm: algorithm, batchSession: usePinSession),
                                      certDER)
        let sessionId = newSession(origin: origin) { [weak self] id, s in
            guard let self = self else { return }
            var request = request
            request.contentSHA256 = raw.sha256().hexString
            do {
                let placement = contentType.lowercased() == "pdf" ? try self.stampPlacement(request, raw, batch: request.batchSession ?? id) : nil
                if self.unattended == nil, let remote = try self.remoteTarget(request) {
                    request.remoteCard = true
                    // The card is on a paired phone: it approves, asks for the PIN and signs; nothing is asked here.
                    let batch = try self.remoteBatch(session: id, usePinSession: usePinSession, origin: caller, remote: remote)
                    request.batchSession = batch == id ? nil : batch
                    let signed: Data
                    if contentType.lowercased() == "pdf" {
                        signed = try self.signPDFRemotely(raw, remote: remote, request: request, batch: batch, appearance: placement)
                    } else {
                        let format: XAdESSigner.Format = signFormat == "XAdES-BES" ? .bes : signFormat == "XAdES-C" ? .c : .t
                        signed = try self.signXAdESRemotely(documents: [(Self.webXMLName, raw)], format: format,
                                                            type: (m["signatureType"] as? String) != "Detached" ? .enveloping : .detached,
                                                            digest: XAdESSigner.DigestAlgorithm(requested: algorithm),
                                                            remote: remote, request: request, batch: batch)
                    }
                    s.payload = #"{"base64File":""# + signed.base64EncodedString() + "\"}"
                    self.onSignResult?(request, nil)
                    return
                }
                let mpassLogin = m["pin"] == nil && IDPrimeMPassRequest.matches(request, contentType: contentType,
                    requestedFormat: requestedFormat, signatureType: m["signatureType"] as? String,
                    hasBatch: usePinSession != nil)
                let auth = try self.authorization(for: &request, session: usePinSession, requestPIN: m["pin"] as? String,
                                                  xadesAlgorithm: contentType.lowercased() == "pdf" ? nil : algorithm,
                                                  mpassLogin: mpassLogin)
                let out: SignedOutput
                if contentType.lowercased() == "pdf" {
                    out = try self.signPDFData(raw, certJSON: certDER, auth: auth,
                                               reader: try self.reader(for: auth, request), appearance: placement)
                } else {
                    let format: XAdESSigner.Format
                    switch signFormat {
                    case "XAdES-BES": format = .bes
                    case "XAdES-C": format = .c
                    default: format = .t
                    }
                    out = try self.signXAdESData([(Self.webXMLName, raw)], format: format,
                                                 type: (m["signatureType"] as? String) != "Detached" ? .enveloping : .detached,
                                                 digest: XAdESSigner.DigestAlgorithm(requested: algorithm),
                                                 certJSON: certDER, auth: auth,
                                                 reader: try self.reader(for: auth, request))
                }
                s.payload = #"{"base64File":""# + out.data.base64EncodedString() + "\"}"
                self.completeLocalSignature(out, auth: auth, session: id, request: request)
            } catch {
                MSLog.info("[ERR] \(error)")
                s.error = self.errorMessage?(error) ?? Self.message(for: error)
                s.payload = #"{"error":""# + BridgeWireFormat.jsonEsc(s.error!) + "\"}"
                self.onSignResult?(request, error)
            }
        }
        return BridgeWireFormat.respondCreated(sessionId: sessionId, origin: responseOrigin,
                           location: "\(host)/sign/data/PKCS11/\(sessionId)/Any")
    }

    private func startSignPDF(body: Data, caller: String?, origin: String, host: String) -> Data {
        var m = BridgeWireFormat.parseJSON(body)
        let certDER: Data?
        do { certDER = try BridgeWireFormat.signingCertificate(json: m, xml: m.isEmpty ? body : nil) }
        catch { return BridgeWireFormat.respondJSON(400, #"{"error":"invalid certificate"}"#, origin: origin) }
        if m.isEmpty, body.contains("originalFile".data(using: .utf8)!) {
            m = ["originalFile": BridgeWireFormat.xmlField(body, "originalFile") ?? "",
                 "signedFile": BridgeWireFormat.xmlField(body, "signedFile") ?? ""]
        }
        guard let origPath = m["originalFile"] as? String, !origPath.isEmpty else {
            return BridgeWireFormat.respondJSON(400, #"{"error":"missing originalFile"}"#, origin: origin)
        }
        let output = (m["signedFile"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (origPath as NSString).deletingPathExtension + "-signed.pdf"
        return startNativeSign(inputs: [origPath], output: output, format: .pdf,
                               certificate: certDER,
                               json: true, caller: caller, origin: origin, host: host)
    }

    private func startSignFile(body: Data, caller: String?, origin: String, host: String) -> Data {
        let json = BridgeWireFormat.parseJSON(body)
        let wantsJSON = !json.isEmpty
        let files = json["filesToSign"] as? [String] ?? BridgeWireFormat.xmlFields(body, "filesToSign")
        guard !files.isEmpty else { return BridgeWireFormat.respondJSON(400, #"{"error":"missing filesToSign"}"#, origin: origin) }
        let signFormat = json["signFormat"] as? String ?? BridgeWireFormat.xmlField(body, "signFormat") ?? "XAdES-T"
        let sigType = (json["type"] as? String ?? BridgeWireFormat.xmlField(body, "type") ?? "Detached").lowercased() == "embedded" ? XAdESSigner.SigType.enveloping : .detached
        let certDER: Data?
        do { certDER = try BridgeWireFormat.signingCertificate(json: json, xml: wantsJSON ? nil : body) }
        catch { return BridgeWireFormat.respondJSON(400, #"{"error":"invalid certificate"}"#, origin: origin) }
        let dest = json["destinationFile"] as? String ?? BridgeWireFormat.xmlField(body, "destinationFile") ?? ""
        let signAlgorithm = json["signAlgorithm"] as? String ?? BridgeWireFormat.xmlField(body, "signAlgorithm")
        let format: XAdESSigner.Format
        switch signFormat {
        case "XAdES-BES": format = .bes
        case "XAdES-C": format = .c
        case "XAdES-T": format = .t
        default: return BridgeWireFormat.respondJSON(400, #"{"error":"unsupported format"}"#, origin: origin)
        }
        return startNativeSign(inputs: files, output: dest.isEmpty ? files[0] + ".xades" : dest,
                               format: .xml(format, sigType, .init(requested: signAlgorithm)),
                               certificate: certDER, json: wantsJSON, caller: caller, origin: origin, host: host,
                               xadesAlgorithm: signAlgorithm)
    }

    private enum NativeFormat {
        case pdf
        case xml(XAdESSigner.Format, XAdESSigner.SigType, XAdESSigner.DigestAlgorithm)
    }

    /// The optional desktop client names local files. It has no authenticated web origin,
    /// so every operation needs separate approval on this computer, including phone requests.
    private func startNativeSign(inputs: [String], output: String, format: NativeFormat, certificate: Data?,
                                 json: Bool, caller: String?, origin: String, host: String,
                                 xadesAlgorithm: String? = nil) -> Data {
        guard caller == nil, allowsLegacyDesktopClient, allowsFileSystemRoutes, authorize != nil,
              (1...PhoneSigner.maxDocuments).contains(inputs.count),
              (inputs + [output]).allSatisfy({ path in
                  path.hasPrefix("/") && path.utf8.count <= 4096 &&
                  !path.unicodeScalars.contains { $0.properties.isDefaultIgnorableCodePoint ||
                      CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
              }) else {
            return BridgeWireFormat.respondJSON(403, #"{"error":"native request denied"}"#, origin: nil)
        }
        let pdf: Bool, label: String, algorithm: String?
        switch format {
        case .pdf: pdf = true; label = "PAdES-T"; algorithm = nil
        case .xml(let profile, _, let digest):
            pdf = false
            label = profile == .bes ? "XAdES-BES" : profile == .c ? "XAdES-C" : "XAdES-T"
            algorithm = digest.rawValue
        }
        let names = inputs.map { ($0 as NSString).lastPathComponent }
        let initial = withCertificate(BridgeRequest(origin: nil, operation: pdf ? .signPDF : .signFile,
            documentName: names.joined(separator: ", "), documentNames: names,
            format: label, pinIncluded: false, algorithm: algorithm, inputPaths: inputs, outputPath: output), certificate)
        let sessionID = newSession(origin: origin) { [weak self] id, s in
            guard let self else { return }
            var request = initial
            s.contentType = json ? "application/json" : "application/xml"
            do {
                let remote = try self.remoteTarget(request)
                let auth: Authorization?
                if let remote {
                    request.remoteCard = true
                    request.certificateSHA1 = remote.certificate.sha1Hex
                    request.certificateHolder = remote.certificate.holder
                    guard certificate == nil || certificate == remote.certificate.der,
                          ("Local app → " + output).unicodeScalars.count <= PhoneSigner.maxNameLength,
                          let authorize = self.authorize,
                          case .allow(nil, let selected, nil) = authorize(request),
                          selected?.lowercased() == remote.certificate.sha1Hex else { throw Denied() }
                    auth = nil
                } else {
                    auth = try self.authorization(for: &request, session: nil, requestPIN: nil,
                                                  xadesAlgorithm: xadesAlgorithm)
                }

                // Even file size and existence are private until the user confirms the paths.
                let access = try BridgeFiles(inputs: inputs, output: output, pdf: pdf)
                let bytes = try access.read()
                let documents: [(URL, Data?)] = zip(inputs, bytes).map { (URL(fileURLWithPath: $0.0, isDirectory: false), $0.1) }
                let signed: SignedOutput
                switch format {
                case .pdf:
                    guard let data = bytes.first else { throw Denied() }
                    let placement = try self.stampPlacement(request, data, batch: id)
                    if let remote {
                        let result = try self.signPDFRemotely(data, remote: remote, request: request, batch: id, appearance: placement)
                        signed = SignedOutput(data: result, certificateDER: remote.certificate.der)
                    } else if let auth {
                        signed = try self.signPDFData(data, certJSON: certificate, auth: auth,
                                                     reader: self.reader(for: auth, request), appearance: placement)
                    } else { throw Denied() }
                case .xml(let profile, let type, let digest):
                    if let remote {
                        let result = try self.signXAdESRemotely(documents: documents, format: profile, type: type,
                                                               digest: digest, remote: remote, request: request, batch: id)
                        signed = SignedOutput(data: result, certificateDER: remote.certificate.der)
                    } else if let auth {
                        signed = try self.signXAdESData(documents, format: profile, type: type, digest: digest,
                                                        certJSON: certificate, auth: auth, reader: self.reader(for: auth, request))
                    } else { throw Denied() }
                }
                try access.write(signed.data)
                if pdf {
                    s.payload = #"{"path":""# + BridgeWireFormat.jsonEsc(output) + "\"}"
                } else if json {
                    s.payload = "{\"fileLocation\":\"\(BridgeWireFormat.jsonEsc(output))\",\"signatures\":[]}"
                } else {
                    s.payload = "<XadesSignatureModelContainer><fileLocation>\(BridgeWireFormat.xmlEsc(output))</fileLocation><signatures/></XadesSignatureModelContainer>"
                }
                if let auth { self.completeLocalSignature(signed, auth: auth, session: id, request: request) }
                else { self.onSignResult?(request, nil) }
            } catch {
                s.error = self.errorMessage?(error) ?? Self.message(for: error)
                s.payload = json ? "{\"error\":\"\(BridgeWireFormat.jsonEsc(s.error!))\"}" : "<error>\(BridgeWireFormat.xmlEsc(s.error!))</error>"
                self.onSignResult?(request, error)
            }
        }
        let route = pdf ? "pdf" : "file"
        return BridgeWireFormat.respondCreated(sessionId: sessionID, origin: origin,
                                               location: "\(host)/sign/\(route)/PKCS11/\(sessionID)")
    }

    // MARK: - Signing drivers

    /// The page's chosen certificate (from the request JSON/XML) as request fields.
    private func withCertificate(_ request: BridgeRequest, _ certDER: Data?) -> BridgeRequest {
        guard let certDER else { return request }
        var r = request
        r.requestedCertificateDER = certDER
        r.certificateSHA1 = certDER.sha1().hexString.lowercased()
        r.certificateHolder = Validator.subjectCN(certDER)
        return r
    }

    /// Reader holding the card the PIN/selection is for; nil → the host's default reader.
    /// A requested card that is in no reader fails here, before any PIN is sent.
    private func reader(for auth: Authorization, _ request: BridgeRequest) throws -> String? {
        if let credentialCard = auth.certificateSHA1, let requestedCard = request.certificateSHA1,
           credentialCard.caseInsensitiveCompare(requestedCard) != .orderedSame {
            throw CardError.cardChanged
        }
        guard let target = auth.certificateSHA1 ?? request.certificateSHA1 else {
            guard readerCertificatesEnabled() else { throw CardError.noCard }
            return nil
        }
        if batchLock.withLock({ activeWork?.forgotten.contains(target.lowercased()) == true }) { throw Denied() }
        if auth.contactless {
            guard openContactlessCard != nil,
                  contactlessCertificates?().contains(where: { $0.sha1Hex == target.lowercased() }) == true else { throw CardError.noCard }
            return "nfc:" + target.lowercased()
        }
        guard readerCertificatesEnabled() else { throw CardError.noCard }
        if auth.tokenFamily != nil {
            guard let reader = request.tokenReader, bridgeSigningService.readersWithCards().contains(reader),
                  request.tokenCertificateDER == auth.approvedDER else { throw CardError.cardChanged }
            return reader
        }
        guard let reader = bridgeSigningService.reader(forCertificateSHA1: target) else { throw CardError.noCard }
        return reader
    }

    /// Bind public DER before authentication or VERIFY; never fall back to a reader.
    private func withBridgeCard<T>(reader: String?, expectedDER: Data?, _ body: (CosmoXCard) throws -> T) throws -> T {
        guard let reader, reader.hasPrefix("nfc:") else {
            return try bridgeSigningService.withCard(reader: reader, body)
        }
        let fingerprint = String(reader.dropFirst(4))
        guard let selected = contactlessCertificates?().first(where: { $0.sha1Hex == fingerprint }),
              let openContactlessCard else { throw CardError.noCard }
        if let expectedDER, expectedDER != selected.der { throw CardError.cardChanged }
        let transport = try openContactlessCard(selected.der)
        defer { transport.disconnect() }
        do {
            guard try ContactlessCertificateReader.read(using: transport) == selected.der else { throw CardError.cardChanged }
            // Authenticate here so failure reaches the native sheet before transport cleanup.
            let card = CosmoXCard(transport: transport)
            try card.authenticate()
            return try body(card)
        } catch {
            (transport as? ContactlessBridgeTransport)?.finish(error: error)
            throw error
        }
    }

    /// Bind the actual reader to the approved transport. The eID and NFC flows keep
    /// their existing selection order. A token never falls back to either of them.
    private func withBridgeSignature(
        reader: String?, auth: Authorization, expectedDER: Data?,
        _ body: (Data, (Data) throws -> Data) throws -> SignedOutput
    ) throws -> SignedOutput {
        if let family = auth.tokenFamily {
            guard let reader, let expectedDER, !auth.contactless else { throw CardError.cardChanged }
            if let selection = auth.idPrimeMPass {
                guard family == .idPrime, !auth.usesSignaturePIN,
                      reader.utf8.elementsEqual(selection.reader.utf8), expectedDER == selection.identity.certificate,
                      let fingerprint = auth.certificateSHA1?.lowercased() else { throw CardError.cardChanged }
                return try body(expectedDER) { info in
                    try self.bridgeSigningService.signIDPrimeMPass(info, selection: selection, pin: auth.pin) {
                        self.readerCertificatesEnabled() &&
                            self.batchLock.withLock { self.activeWork?.forgotten.contains(fingerprint) == false }
                    }
                }
            }
            // The option may have been turned off while the person was approving. Nothing has been sent yet.
            if auth.nativeIDPrimeMPass, !bridgeSigningService.safeNetMPassEnabled { throw IDPrimeMPassError.unavailable }
            return try bridgeSigningService.withCredential(reader: reader, route: .token(family)) { credential in
                try credential.withSignature(expectedSHA1: auth.certificateSHA1, expectedDER: expectedDER,
                                             expectedTokenBinding: auth.tokenBinding,
                                             expectedSignaturePIN: auth.usesSignaturePIN, askingPIN: { _ in auth.pin },
                                             idPrimeMPassSHA1: auth.nativeIDPrimeMPass, body)
            }
        }
        return try withBridgeCard(reader: reader, expectedDER: expectedDER) { card in
            let cert = try self.unattended?.prepare(card) ?? card.prepareForSigning(
                pin: auth.pin, expectedCertificateSHA1: auth.certificateSHA1, expectedCertificateDER: expectedDER)
            return try body(cert) { digestInfo in
                let signature = try card.sign(digestInfo: digestInfo)
                if auth.contactless { card.disconnect() }
                return signature
            }
        }
    }

    struct SignedOutput {
        let data: Data
        /// Read by prepareForSigning from the actual card, independent of the caller's selection.
        let certificateDER: Data
    }

    private func completeLocalSignature(_ output: SignedOutput, auth: Authorization, session: String, request: BridgeRequest) {
        if auth.tokenFamily != nil {
            // No eID enrollment callback or reusable PIN session for a USB token.
            var completed = request
            completed.signedCertificateDER = output.certificateDER
            onSignResult?(completed, nil)
            return
        }
        let certificate = SigningService.CertificateSummary(der: output.certificateDER)
        let id = certificate.sha1Hex
        let retained = batchLock.withLock {
            guard retainBatch(for: id) else { return false }
            if let originalID = request.batchSession, let approval = pinSessions[originalID]?.approval,
               approval.origin == request.origin, approval.certificate.der == output.certificateDER {
                rememberBatch(session, approval)
            } else if let deadline = auth.batchDeadline, let origin = request.origin {
                rememberBatch(session, PinSession(originalID: session, origin: origin, certificate: certificate,
                                                  deadline: deadline, pin: auth.pin, contactless: auth.contactless))
            }
            return true
        }
        var completed = request
        if retained {
            completed.signedCertificateDER = output.certificateDER
            onLocalCardSigned?(output.certificateDER)
        }
        onSignResult?(completed, nil)
    }

    @discardableResult
    private func signPDFData(_ pdf: Data, certJSON: Data?, auth: Authorization,
                             reader: String?, appearance: PDFStampPlacement? = nil) throws -> SignedOutput {
        try appearance?.validate(document: pdf)
        if let appearance, !StampPDF.canApply(appearance, to: pdf) { throw StampPDF.fail() }
        let expectedDER = try auth.expectedDER(requested: certJSON)
        let out = try withBridgeSignature(reader: reader, auth: auth, expectedDER: expectedDER) { cardCert, sign in
            let signed = try PAdESSigner().signPDF(pdf, certDER: cardCert, appearance: appearance, signBlock: sign)
            return SignedOutput(data: signed, certificateDER: cardCert)
        }
        return out
    }

    // A name for the XML reference only. The byte route never stages caller data on disk.
    private static let webXMLName = URL(fileURLWithPath: "/document.xml", isDirectory: false)

    private func signXAdESData(_ documents: [(URL, Data?)], format: XAdESSigner.Format, type: XAdESSigner.SigType,
                               digest: XAdESSigner.DigestAlgorithm, certJSON: Data?, auth: Authorization,
                               reader: String?) throws -> SignedOutput {
        let expectedDER = try auth.expectedDER(requested: certJSON)
        return try withBridgeSignature(reader: reader, auth: auth, expectedDER: expectedDER) { cardCert, sign in
            // the portal asks for signatureType "Embedded" (enveloping): a detached signature carries no content
            let xml = try XAdESSigner().sign(documents: documents, format: format, type: type,
                                             digest: digest, certDER: cardCert, chainDER: [ChainCerts.mdQSign],
                                             signBlock: { bytes in try sign(digest.digestInfo(of: bytes)) },
                                             tsaBlock: { data in try PAdESSigner.fetchTimestampToken(data: data) },
                                             ocspDerBlock: { issuer, c in try XAdESSigner.fetchOCSPResponse(issuerDER: issuer, certDER: c) })
            return SignedOutput(data: xml, certificateDER: cardCert)
        }
    }
}
