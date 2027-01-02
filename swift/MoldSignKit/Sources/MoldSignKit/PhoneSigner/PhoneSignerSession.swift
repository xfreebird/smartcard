import Foundation

extension PhoneSigner {
    /// A stranger's phone must not hold the computer's attention: handshakes are short.
    public static let handshakeTimeout: TimeInterval = 10
    /// Approval, PIN and the card take the owner a while, but not forever.
    public static let requestTimeout: TimeInterval = 180
    /// How long the computer waits for the owner to confirm a new phone.
    public static let pairingConfirmationTimeout: TimeInterval = 120
}

/// Sends messages one at a time in the order they were queued, so record counters stay in step when a
/// progress update and a result are produced on different tasks.
final class PhoneSignerOutbox: @unchecked Sendable {
    private typealias Item = (message: PhoneSignerMessage, sent: AsyncStream<Void>.Continuation?)
    private let continuation: AsyncStream<Item>.Continuation
    private let pump: Task<Void, Never>

    init(link: PhoneSignerLink, channel: PhoneSignerChannel) {
        let (stream, continuation) = AsyncStream<Item>.makeStream()
        self.continuation = continuation
        pump = Task {
            var failed = false
            for await item in stream {
                defer { item.sent?.finish() }
                guard !failed else { continue }
                do {
                    try await link.send(channel.seal(item.message))
                    item.sent?.yield()
                } catch {
                    failed = true
                    continuation.finish()
                    link.close()
                }
            }
        }
    }

    deinit { continuation.finish() }

    func send(_ message: PhoneSignerMessage) { continuation.yield((message, nil)) }

    /// Wait for the carrier to accept one chunk before queuing the next. A cancellation or card
    /// change can then stop a large preview even while Bluetooth is draining its notification queue.
    func sendChunk(_ message: PhoneSignerMessage) async throws {
        let (sent, signal) = AsyncStream<Void>.makeStream()
        if case .terminated = continuation.yield((message, signal)) { throw PhoneSignerLinkFailure.closed }
        var delivery = sent.makeAsyncIterator()
        guard await delivery.next() != nil else {
            try Task.checkCancellation()
            throw PhoneSignerLinkFailure.closed
        }
    }

    /// Lets queued messages go out, then stops.
    func finish() async {
        continuation.finish()
        await pump.value
    }
}

// MARK: - Computer

/// The computer's end of one authenticated link to a paired phone.
public final class PhoneSignerComputerSession: @unchecked Sendable {
    private typealias Pending = (id: String, continuation: CheckedContinuation<(signature: Data, certificate: Data), Error>,
                                 progress: @Sendable (PhoneSignerStage) -> Void)

    public let phoneKey: Data
    private let link: PhoneSignerLink
    private let channel: PhoneSignerChannel
    private let outbox: PhoneSignerOutbox
    private let lock = NSLock()
    private var name: String
    private var announced: Data?
    private var token: TokenFamily?
    private var hubSupported: Bool
    private var hub: (id: String, reply: CheckedContinuation<URL, Error>, timer: Task<Void, Never>)?
    public var supportsHUB: Bool { lock.withLock { hubSupported && !closed } }

    public func requestHUBLogin() async throws -> URL {
        let id = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { reply in
                lock.withLock {
                    guard !Task.isCancelled, !closed, hubSupported else {
                        return reply.resume(throwing: PhoneSignerFailure(.unsupported))
                    }
                    guard hub == nil, pending == nil, preview == nil else { return reply.resume(throwing: PhoneSignerFailure(.busy)) }
                    let timer = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(300)) } catch { return }
                        self?.cancelHub(id)
                    }
                    hub = (id, reply, timer)
                    outbox.send(.hubLogin(id: id))
                }
            }
        } onCancel: { self.cancelHub(id) }
    }

    private func cancelHub(_ id: String) {
        lock.withLock {
            guard hub?.id == id else { return }
            outbox.send(.cancel(id: id))
            finishHub(.failure(CancellationError()))
        }
    }

    // Under lock. A late reply must never complete the next request.
    private func finishHub(_ result: Result<URL, Error>) {
        guard let active = hub else { return }
        hub = nil
        active.timer.cancel()
        active.reply.resume(with: result)
    }

    private var previewSupported: Bool
    private var pending: Pending?
    private var preview: PendingPreview?
    /// Requests cancelled before they were registered; they must not start afterwards.
    private var withdrawn: Set<String> = []
    private var closed = false
    private var identityChanged: (@Sendable (Data?) -> Void)?
    private var ended: (@Sendable () -> Void)?

    /// The phone's name as it last announced it.
    public var phoneName: String { lock.withLock { name } }
    /// The certificate of the card the phone signs with, as last announced (nil: none chosen there).
    public var certificate: Data? { lock.withLock { announced } }
    /// The USB token that holds `certificate`; nil: an identity card, or a phone too old to say.
    public var tokenFamily: TokenFamily? { lock.withLock { token } }
    var announcement: (certificate: Data?, token: TokenFamily?) { lock.withLock { (announced, token) } }
    /// Read from the peer's latest encrypted identity. Older peers never receive preview messages.
    public var supportsPreview: Bool { lock.withLock { !closed && previewSupported } }
    public var isOpen: Bool { lock.withLock { !closed } }

    private init(link: PhoneSignerLink, channel: PhoneSignerChannel, phoneKey: Data, name: String, certificate: Data?,
                 supportsPreview: Bool, token: TokenFamily?, supportsHUB: Bool) {
        hubSupported = supportsHUB
        self.link = link
        self.channel = channel
        self.phoneKey = phoneKey
        self.name = name
        announced = certificate
        self.token = token
        previewSupported = supportsPreview && token == nil
        outbox = PhoneSignerOutbox(link: link, channel: channel)
    }

    /// Authenticates `phone` over a fresh link and learns which card it signs with.
    public static func open(link: PhoneSignerLink, identity: PhoneSignerIdentityKey, phone: PhoneSignerPeer,
                            computerName: String) async throws -> PhoneSignerComputerSession {
        try await phoneSignerDeadline(PhoneSigner.handshakeTimeout, closing: link) {
            let handshake = try PhoneSignerComputerHandshake(identity: identity, phoneKey: phone.key)
            try await link.send(handshake.offer)
            let channel = try handshake.finish(answer: try await link.receive())
            return try await greet(link: link, channel: channel, phoneKey: phone.key, computerName: computerName)
        }
    }

    /// Pairs with the phone that scanned `pairing`'s code. `showCode` puts the connection code on the
    /// computer's screen (again, with the tries left, after a wrong one); the pairing completes only when
    /// the owner typed that code on the phone. Closing `link` withdraws it. A caller that gets an error
    /// after `showCode` ran must not reuse `pairing`: one scanned code allows one set of tries.
    public static func pair(link: PhoneSignerLink, pairing: PhoneSignerComputerPairing, computerName: String,
                            showCode: @Sendable (_ phoneName: String, _ code: String, _ attemptsLeft: Int?) async -> Void
    ) async throws -> PhoneSignerComputerSession {
        let answer = try await phoneSignerDeadline(PhoneSigner.handshakeTimeout, closing: link) {
            try await link.send(pairing.offer)
            return try pairing.finish(answer: try await link.receive())
        }
        let channel = answer.channel
        await showCode(answer.phoneName, answer.code, nil)
        try await link.send(channel.seal(.pair(name: computerName)))
        var attemptsLeft = PhoneSigner.pairingCodeAttempts
        while true {
            let typed = try await phoneSignerDeadline(PhoneSigner.pairingConfirmationTimeout, closing: link) { () -> String in
                switch try channel.open(try await link.receive()) {
                case .pairingCode(let typed): return typed
                case .failure(_, let failure): throw failure   // the owner gave up on the phone
                default: throw PhoneSignerHandshakeFailure.malformed
                }
            }
            if typed == answer.code { break }
            attemptsLeft -= 1
            try await link.send(channel.seal(.failure(id: "pair", failure: PhoneSignerFailure(.wrongCode, attemptsLeft: attemptsLeft))))
            guard attemptsLeft > 0 else {
                link.close()
                throw PhoneSignerFailure(.wrongCode, attemptsLeft: 0)
            }
            await showCode(answer.phoneName, answer.code, attemptsLeft)
        }
        return try await phoneSignerDeadline(PhoneSigner.handshakeTimeout, closing: link) {
            try await link.send(channel.seal(.paired(nonce: answer.nonce)))
            guard case .paired(nonce: nil) = try channel.open(try await link.receive()) else {
                throw PhoneSignerHandshakeFailure.malformed
            }
            return try await greet(link: link, channel: channel, phoneKey: answer.phoneKey, computerName: computerName)
        }
    }

    private static func greet(link: PhoneSignerLink, channel: PhoneSignerChannel, phoneKey: Data,
                              computerName: String) async throws -> PhoneSignerComputerSession {
        try await link.send(channel.seal(.hello(name: computerName, version: PhoneSigner.protocolVersion, ceiSigning: 1)))
        switch try channel.open(try await link.receive()) {
        case .identity(let certificate, let name, let supportsPreview, let token, let supportsHUB):
            let session = PhoneSignerComputerSession(link: link, channel: channel, phoneKey: phoneKey, name: name,
                                                     certificate: certificate, supportsPreview: supportsPreview, token: token, supportsHUB: supportsHUB)
            Task { await session.listen() }
            return session
        case .failure(_, let failure):
            throw failure
        default:
            throw PhoneSignerHandshakeFailure.malformed
        }
    }

    /// `identityChanged`: the phone switched to another card (or to none). `ended`: the link is gone.
    public func observe(identityChanged: @escaping @Sendable (Data?) -> Void, ended: @escaping @Sendable () -> Void) {
        let alreadyClosed: Bool = lock.withLock {
            self.identityChanged = identityChanged
            self.ended = ended
            return closed
        }
        if alreadyClosed { ended() }
    }

    private struct PendingPreview {
        let id: String
        let hash: String
        let continuation: CheckedContinuation<Data, Error>
        let watchdog: Task<Void, Never>
        var total: Int?
        var bytes = Data()
    }

    /// Ask separately for the owner's approval. Before use, the app must decode the result with
    /// IdentityDocument(savedPreview:certificateDER:) and recheck the selected phone and certificate.
    public func requestPreview(certificateDER: Data) async throws -> Data {
        try await requestPreview(certificateDER: certificateDER, timeout: PhoneSigner.requestTimeout)
    }

    func requestPreview(certificateDER: Data, timeout: TimeInterval) async throws -> Data {
        let id = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    if Task.isCancelled { return continuation.resume(throwing: CancellationError()) }
                    let failure: PhoneSignerFailureCode?
                    if closed { failure = .connectionLost }
                    else if !previewSupported { failure = .unsupported }
                    else if pending != nil || preview != nil || hub != nil { failure = .busy }
                    else if announced == nil { failure = .noCard }
                    else if announced != certificateDER { failure = .cardChanged }
                    else { failure = nil }
                    if let failure { return continuation.resume(throwing: PhoneSignerFailure(failure)) }
                    let hash = certificateDER.sha256().hexString.lowercased()
                    let watchdog = Task { [weak self] in
                        do { try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) }
                        catch { return }
                        self?.cancelPreview(id, PhoneSignerFailure(.cancelled))
                    }
                    preview = PendingPreview(id: id, hash: hash, continuation: continuation, watchdog: watchdog)
                    outbox.send(.previewRequest(id: id, certificateSHA256: hash))
                }
            }
        } onCancel: {
            self.cancelPreview(id, CancellationError())
        }
    }

    private func cancelPreview(_ id: String, _ error: Error) {
        lock.withLock {
            guard preview?.id == id else { return }
            endPreview(.failure(error), withdraw: true)
        }
    }

    /// Called under lock. Late records from a withdrawn request cannot complete its successor.
    private func endPreview(_ result: Result<Data, Error>, withdraw: Bool = false) {
        guard let current = preview else { return }
        preview = nil
        current.watchdog.cancel()
        if withdraw { outbox.send(.cancel(id: current.id)) }
        current.continuation.resume(with: result)
    }

    private func receivePreview(id: String, hash: String, offset: Int, total: Int, bytes: Data) {
        lock.withLock {
            guard preview?.id == id else { return }
            guard hash == preview?.hash else {
                return endPreview(.failure(PhoneSignerFailure(.cardChanged)), withdraw: true)
            }
            let limit = announced.map(RomanianCEIProfile.issued) == true ? RomanianCEIImages.transferLimit : PhoneSigner.maxPreviewBytes
            guard (1...limit).contains(total), preview?.total == nil || preview?.total == total,
                  offset == preview?.bytes.count, offset < total,
                  bytes.count == min(PhoneSigner.previewChunkBytes, total - offset) else {
                return endPreview(.failure(PhoneSignerFailure(.invalidRequest)), withdraw: true)
            }
            preview?.total = total
            preview?.bytes.append(bytes)
            if let complete = preview?.bytes, complete.count == total {
                endPreview(.success(complete))
            }
        }
    }

    /// Asks the phone for one signature and returns it only after checking it against `certificateDER`.
    /// Cancelling the task tells the phone to stop; a card conversation already under way still finishes there.
    public func sign(_ request: PhoneSignerSignRequest, certificateDER: Data,
                     progress: @escaping @Sendable (PhoneSignerStage) -> Void = { _ in }) async throws -> Data {
        // A request that cannot be encoded must fail here, not take the link down when it is sent.
        guard request.isWellFormed, request.matchesProfile(certificateDER), certificateDER.sha256().hexString.lowercased() == request.certificateSHA256,
              (try? PhoneSignerMessage.sign(request).encoded()) != nil else {
            throw PhoneSignerFailure(.invalidRequest)
        }
        let watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(PhoneSigner.requestTimeout * 1_000_000_000))
            if !Task.isCancelled { self?.abandon(request.id, PhoneSignerFailure(.cancelled)) }
        }
        defer { watchdog.cancel() }
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(signature: Data, certificate: Data), Error>) in
                lock.lock()
                if withdrawn.remove(request.id) != nil {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if closed || pending != nil || preview != nil || hub != nil {
                    let failure = PhoneSignerFailure(closed ? .connectionLost : .busy)
                    lock.unlock()
                    continuation.resume(throwing: failure)
                    return
                }
                if PhoneSignerDigestPolicy.ceiDigest(request.digestInfo) != nil && announced != certificateDER {
                    lock.unlock()
                    continuation.resume(throwing: PhoneSignerFailure(.cardChanged))
                    return
                }
                pending = (request.id, continuation, progress)
                lock.unlock()
                outbox.send(.sign(request))
            }
        } onCancel: {
            self.abandon(request.id, CancellationError(), rememberIfEarly: true)
        }
        guard result.certificate == certificateDER else { throw PhoneSignerFailure(.cardChanged) }
        guard PhoneSignerDigestPolicy.verify(signature: result.signature, digestInfo: request.digestInfo,
                                             certificateDER: certificateDER) else { throw PhoneSignerFailure(.cardError) }
        return result.signature
    }

    /// Synchronous form for the core's signing closures (PAdES/XAdES builders are blocking). Never call
    /// it on the main thread. `cancelPending` from another thread makes it throw `CancellationError`.
    public func signAndWait(_ request: PhoneSignerSignRequest, certificateDER: Data,
                            progress: @escaping @Sendable (PhoneSignerStage) -> Void = { _ in }) throws -> Data {
        final class Outcome: @unchecked Sendable { var value: Result<Data, Error> = .failure(CancellationError()) }
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            do { outcome.value = .success(try await self.sign(request, certificateDER: certificateDER, progress: progress)) }
            catch { outcome.value = .failure(error) }
            done.signal()
        }
        done.wait()
        return try outcome.value.get()
    }

    /// Withdraws a signature in flight. A preview is withdrawn by cancelling its own task.
    public func cancelPending() {
        guard let id = lock.withLock({ pending?.id }) else { return }
        abandon(id, CancellationError())
    }

    public func close() { finish() }

    /// Stops waiting for `id` locally and tells the phone.
    private func abandon(_ id: String, _ error: Error, rememberIfEarly: Bool = false) {
        guard let waiting = take(id) else {
            if rememberIfEarly { lock.withLock { _ = withdrawn.insert(id) } }
            return
        }
        outbox.send(.cancel(id: id))
        waiting.continuation.resume(throwing: error)
    }

    private func take(_ id: String) -> Pending? {
        lock.withLock {
            guard let current = pending, current.id == id else { return nil }
            pending = nil
            return current
        }
    }

    private func listen() async {
        do {
            while true {
                switch try channel.open(try await link.receive()) {
                case .identity(let certificate, let name, let announcedPreview, let token, let supportsHUB):
                    // A token has no identity document to preview.
                    let supportsPreview = announcedPreview && token == nil
                    let changed: (@Sendable (Data?) -> Void)? = lock.withLock {
                        if announced != certificate || !supportsPreview {
                            endPreview(.failure(PhoneSignerFailure(.cardChanged)), withdraw: true)
                        }
                        hubSupported = supportsHUB
                        if !supportsHUB { finishHub(.failure(PhoneSignerFailure(.unsupported))) }
                        self.name = name
                        announced = certificate
                        self.token = token
                        previewSupported = supportsPreview
                        return identityChanged
                    }
                    changed?(certificate)
                case .hubRedirect(let id, let destination):
                    lock.withLock {
                        if hub?.id == id, let url = RomanianHUB.phoneDestination(destination) { finishHub(.success(url)) }
                    }
                case .previewChunk(let id, let hash, let offset, let total, let bytes):
                    receivePreview(id: id, hash: hash, offset: offset, total: total, bytes: bytes)
                case .progress(let id, let stage):
                    let report: (@Sendable (PhoneSignerStage) -> Void)? = lock.withLock { pending?.id == id ? pending?.progress : nil }
                    report?(stage)
                case .signature(let id, let signature, let certificate):
                    take(id)?.continuation.resume(returning: (signature, certificate))
                case .failure(let id, let failure):
                    if let signature = take(id) {
                        signature.continuation.resume(throwing: failure.cardError)
                    } else {
                        lock.withLock {
                            if hub?.id == id { finishHub(.failure(failure)) }
                            if preview?.id == id { endPreview(.failure(failure)) }
                        }
                    }
                default:
                    break
                }
            }
        } catch {
            finish()
        }
    }

    private func finish() {
        let (waiting, notify): (Pending?, (@Sendable () -> Void)?) = lock.withLock {
            guard !closed else { return (nil, nil) }
            closed = true
            finishHub(.failure(PhoneSignerFailure(.connectionLost)))
            endPreview(.failure(PhoneSignerFailure(.connectionLost)))
            let current = pending
            pending = nil
            return (current, ended)
        }
        link.close()
        // The phone may still complete the card conversation; its result is lost with the link.
        waiting?.continuation.resume(throwing: PhoneSignerFailure(.connectionLost))
        notify?()
    }
}

// MARK: - Phone

/// What the phone app supplies: its identity, and the approval + PIN + card flow for one request.
public struct PhoneSignerPhoneHost: Sendable {
    public var phoneName: String
    /// Public certificate of the card this phone signs with, or nil when none is chosen.
    public var certificate: @Sendable () async -> Data?
    /// The USB token that holds this certificate, or nil for an identity card. The computer only draws it.
    public var tokenFamily: @Sendable (_ certificate: Data) async -> TokenFamily?
    /// Runs approval, PIN and the card for one request and returns the card's signature. Throws
    /// `PhoneSignerFailure` or a `CardError`. Cancelling the task withdraws a request that has not
    /// reached the card yet.
    public var sign: @Sendable (_ request: PhoneSignerSignRequest, _ computer: PhoneSignerPeer,
                                _ progress: @escaping @Sendable (PhoneSignerStage) -> Void) async throws -> Data
    /// Pairing: the computer shows a connection code; ask the owner to type it. `attemptsLeft` is nil
    /// the first time and the tries left after a wrong code. Nil: the owner gave up. It must return
    /// (nil) when its task is cancelled, which happens when the computer goes away meanwhile.
    public var pairingCode: @Sendable (_ computer: PhoneSignerPeer, _ attemptsLeft: Int?) async -> String?
    /// A computer completed pairing with the scanned code and the typed one: store it.
    public var paired: @Sendable (PhoneSignerPeer) async -> Void
    /// A paired computer proved its key (`peer`) or the link ended (nil). Drives the status line only.
    public var connected: @Sendable (PhoneSignerPeer?) -> Void
    /// Yields whenever the phone signs with another card (or none): the connected computer is told at
    /// once, over the link it already has.
    public var identityChanges: @Sendable () -> AsyncStream<Void>
    /// Optional. Authenticate for the paired computer locally and return the official HUB redirect.
    public var hubLogin: (@Sendable (PhoneSignerPeer) async throws -> URL)?
    /// Optional. Ask the owner for this computer, then return the saved preview bound to the current
    /// signing certificate. Dismiss the approval sheet if the task is cancelled.
    public var sharePreview: (@Sendable (Data, PhoneSignerPeer) async throws -> Data)?

    public init(phoneName: String, certificate: @escaping @Sendable () async -> Data?,
                tokenFamily: @escaping @Sendable (Data) async -> TokenFamily? = { _ in nil },
                sign: @escaping @Sendable (PhoneSignerSignRequest, PhoneSignerPeer,
                                           @escaping @Sendable (PhoneSignerStage) -> Void) async throws -> Data,
                pairingCode: @escaping @Sendable (PhoneSignerPeer, Int?) async -> String? = { _, _ in nil },
                paired: @escaping @Sendable (PhoneSignerPeer) async -> Void = { _ in },
                connected: @escaping @Sendable (PhoneSignerPeer?) -> Void = { _ in },
                identityChanges: @escaping @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
                hubLogin: (@Sendable (PhoneSignerPeer) async throws -> URL)? = nil,
                sharePreview: (@Sendable (Data, PhoneSignerPeer) async throws -> Data)? = nil) {
        self.phoneName = phoneName
        self.certificate = certificate
        self.tokenFamily = tokenFamily
        self.sign = sign
        self.pairingCode = pairingCode
        self.paired = paired
        self.connected = connected
        self.identityChanges = identityChanges
        self.hubLogin = hubLogin
        self.sharePreview = sharePreview
    }

    func identity(_ certificate: Data?, allowCEI: Bool = false) async -> PhoneSignerMessage {
        let cei = certificate.map(RomanianCEIProfile.issued) == true
        let announced = cei && !allowCEI ? nil : certificate
        var token: TokenFamily?
        if let announced { token = await tokenFamily(announced) }
        return .identity(certificate: announced, name: phoneName, supportsPreview: sharePreview != nil && token == nil && (!cei || allowCEI),
                         token: token, supportsHUB: hubLogin != nil)
    }
}

/// The phone's end of one link. It answers only computers it is paired with (or the one whose code was
/// just scanned), signs one request at a time and never acts before the computer has proven its key.
public enum PhoneSignerPhoneSession {
    private final class Active: @unchecked Sendable {
        private let lock = NSLock()
        private let outbox: PhoneSignerOutbox
        private var id: String?
        private var task: Task<Void, Never>?
        private var sharing = false

        init(outbox: PhoneSignerOutbox) { self.outbox = outbox }

        func start(_ request: String, preview: Bool = false,
                   work: @escaping @Sendable () async throws -> PhoneSignerMessage) {
            lock.withLock {
                guard id == nil else {
                    outbox.send(.failure(id: request, failure: PhoneSignerFailure(.busy)))
                    return
                }
                id = request
                sharing = preview
                task = Task {
                    let answer: PhoneSignerMessage
                    do { answer = try await work() }
                    catch { answer = .failure(id: request, failure: PhoneSignerFailure(cardError: error)) }
                    // A batch's next signature may arrive as soon as the answer leaves.
                    lock.withLock { id = nil; task = nil; sharing = false }
                    outbox.send(answer)
                }
            }
        }

        func cancel(_ request: String?, previewOnly: Bool = false) {
            let work: Task<Void, Never>? = lock.withLock {
                guard !previewOnly || sharing else { return nil }
                return request == nil || request == id ? task : nil
            }
            work?.cancel()
        }
    }

    /// Serves `link` until it ends. `pairing` is the code the owner just scanned and accepted, if any.
    /// Returns normally when the computer goes away; throws when the link had to be refused.
    public static func serve(link: PhoneSignerLink, identity: PhoneSignerIdentityKey, computers: [PhoneSignerPeer],
                             pairing: PhoneSignerPairingOffer? = nil, host: PhoneSignerPhoneHost) async throws {
        defer { link.close() }
        let opened: (channel: PhoneSignerChannel, computer: PhoneSignerPeer, check: PhoneSignerPairingCheck?)
        do {
            opened = try await phoneSignerDeadline(PhoneSigner.handshakeTimeout, closing: link) {
                let first = try await link.receive()
                if PhoneSignerPhoneHandshake.isPairingOffer(first) {
                    guard let pairing else { throw PhoneSignerHandshakeFailure.unknownPeer }
                    let reply = try PhoneSignerPhoneHandshake.answerPairing(
                        offer: first, identity: identity, pairing: pairing, phoneName: host.phoneName)
                    try await link.send(reply.answer)
                    return (reply.channel, PhoneSignerPeer(key: pairing.computerKey, name: pairing.computerName), reply.check)
                }
                let reply = try PhoneSignerPhoneHandshake.answer(offer: first, identity: identity,
                                                                 computers: computers.map(\.key))
                try await link.send(reply.answer)
                let known = computers.first { $0.key == reply.computer } ?? PhoneSignerPeer(key: reply.computer, name: "-")
                return (reply.channel, known, nil)
            }
        } catch let failure as PhoneSignerHandshakeFailure {
            // A phone cannot drop a Bluetooth central; tell an unknown computer to leave instead.
            try? await link.send(Data([PhoneSignerRecordType.reject.rawValue]))
            throw failure
        }

        let channel = opened.channel
        var computer = opened.computer
        let outbox = PhoneSignerOutbox(link: link, channel: channel)
        let active = Active(outbox: outbox)
        var proven = false
        var allowCEI = false
        var announcer: Task<Void, Never>?
        defer {
            active.cancel(nil)
            announcer?.cancel()
            if proven { host.connected(nil) }
        }
        do {
            if let check = opened.check {
                // A pairing link: nothing else is answered until the owner typed the computer's code.
                guard try await pair(link: link, channel: channel, outbox: outbox, check: check, computer: &computer,
                                     host: host) else { return }
            }
            while true {
                let message = try channel.open(try await link.receive())
                switch message {
                case .hello(let name, let version, let ceiSigning):
                    guard version == PhoneSigner.protocolVersion else {
                        outbox.send(.failure(id: "hello", failure: PhoneSignerFailure(.unsupported)))
                        await outbox.finish()
                        return
                    }
                    if !proven { allowCEI = ceiSigning == 1 }
                    computer.name = name
                    proven = true
                    host.connected(computer)
                    let certificate = await host.certificate()
                    outbox.send(await host.identity(certificate, allowCEI: allowCEI))
                    if announcer == nil {
                        announcer = Task { [allowCEI] in
                            var announced = certificate
                            for await _ in host.identityChanges() {
                                let next = await host.certificate()
                                outbox.send(await host.identity(next, allowCEI: allowCEI))
                                if next != announced { active.cancel(nil, previewOnly: true) }
                                announced = next
                            }
                        }
                    }
                case .hubLogin(let id):
                    guard proven else { throw PhoneSignerHandshakeFailure.malformed }
                    active.start(id) {
                        guard let login = host.hubLogin else { throw PhoneSignerFailure(.unsupported) }
                        let url = try await login(opened.computer)
                        try Task.checkCancellation()
                        guard RomanianHUB.phoneDestination(url.absoluteString) != nil else { throw PhoneSignerFailure(.invalidRequest) }
                        return .hubRedirect(id: id, destination: url.absoluteString)
                    }
                case .previewRequest(let id, let hash):
                    guard proven else { throw PhoneSignerHandshakeFailure.malformed }
                    // Name the computer the owner paired, even if a later hello supplies another name.
                    active.start(id, preview: true) { [allowCEI] in
                        let timeout = Task {
                            do { try await Task.sleep(nanoseconds: UInt64(PhoneSigner.requestTimeout * 1_000_000_000)) }
                            catch { return }
                            active.cancel(id, previewOnly: true)
                        }
                        defer { timeout.cancel() }
                        return try await preview(id: id, hash: hash, allowCEI: allowCEI, computer: opened.computer,
                                                 host: host, outbox: outbox)
                    }
                case .sign(let request):
                    guard proven else { throw PhoneSignerHandshakeFailure.malformed }
                    guard request.isWellFormed, allowCEI || PhoneSignerDigestPolicy.ceiDigest(request.digestInfo) == nil else {
                        outbox.send(.failure(id: request.id, failure: PhoneSignerFailure(.invalidRequest)))
                        continue
                    }
                    let requester = computer
                    active.start(request.id) {
                        guard let certificate = await host.certificate() else { throw PhoneSignerFailure(.noCard) }
                        guard certificate.sha256().hexString.lowercased() == request.certificateSHA256 else {
                            throw PhoneSignerFailure(.cardChanged)
                        }
                        guard request.matchesProfile(certificate) else { throw PhoneSignerFailure(.invalidRequest) }
                        outbox.send(.progress(id: request.id, stage: .waitingForApproval))
                        let signature = try await host.sign(request, requester) { stage in
                            outbox.send(.progress(id: request.id, stage: stage))
                        }
                        // Never hand over bytes that are not this card's signature of this digest.
                        guard PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: request.digestInfo,
                                                             certificateDER: certificate) else {
                            throw PhoneSignerFailure(.cardError)
                        }
                        return .signature(id: request.id, signature: signature, certificate: certificate)
                    }
                case .cancel(let id):
                    active.cancel(id)
                default:
                    break
                }
            }
        } catch PhoneSignerLinkFailure.closed {
            return
        }
    }

    /// Only the final chunk is returned so the caller releases the request slot before sending it.
    private static func preview(id: String, hash: String, allowCEI: Bool, computer: PhoneSignerPeer,
                                host: PhoneSignerPhoneHost, outbox: PhoneSignerOutbox) async throws -> PhoneSignerMessage {
        guard let share = host.sharePreview else { throw PhoneSignerFailure(.unsupported) }
        guard let certificate = await host.certificate() else { throw PhoneSignerFailure(.noCard) }
        guard certificate.sha256().hexString.lowercased() == hash else { throw PhoneSignerFailure(.cardChanged) }
        try Task.checkCancellation()
        let cei = RomanianCEIProfile.issued(certificate)
        guard !cei || allowCEI else { throw PhoneSignerFailure(.unsupported) }
        let bytes = try await share(certificate, computer)
        let limit = cei ? RomanianCEIImages.transferLimit : PhoneSigner.maxPreviewBytes
        guard (1...limit).contains(bytes.count) else { throw PhoneSignerFailure(.invalidRequest) }
        var offset = 0
        while true {
            guard await host.certificate() == certificate else { throw PhoneSignerFailure(.cardChanged) }
            try Task.checkCancellation()
            let chunk = Data(bytes.dropFirst(offset).prefix(PhoneSigner.previewChunkBytes))
            let message = PhoneSignerMessage.previewChunk(id: id, certificateSHA256: hash, offset: offset,
                                                         total: bytes.count, bytes: chunk)
            offset += chunk.count
            if offset == bytes.count { return message }
            try await outbox.sendChunk(message)
        }
    }

    private enum CodeEntry: Sendable { case typed(String?), linkEnded }

    /// The code step of pairing. True when the computer is stored and the link goes on as a session;
    /// false when the owner gave up or ran out of tries.
    private static func pair(link: PhoneSignerLink, channel: PhoneSignerChannel, outbox: PhoneSignerOutbox,
                             check: PhoneSignerPairingCheck, computer: inout PhoneSignerPeer,
                             host: PhoneSignerPhoneHost) async throws -> Bool {
        // This message opened with keys bound to the scanned secret: it is the computer whose code was scanned.
        let name = try await phoneSignerDeadline(PhoneSigner.handshakeTimeout, closing: link) { () -> String in
            guard case .pair(let name) = try channel.open(try await link.receive()) else {
                throw PhoneSignerHandshakeFailure.malformed
            }
            return name
        }
        computer.name = name
        let asking = computer
        var attemptsLeft: Int?
        while true {
            // While the owner types, the computer sends nothing: a record or the end of the link stops the asking.
            let tries = attemptsLeft
            let entry = await withTaskGroup(of: CodeEntry.self) { group -> CodeEntry in
                group.addTask { .typed(await host.pairingCode(asking, tries)) }
                group.addTask {
                    _ = try? await link.receive()
                    return Task.isCancelled ? .typed(nil) : .linkEnded
                }
                let first = await group.next() ?? .linkEnded
                group.cancelAll()
                return first
            }
            guard case .typed(let typed) = entry else {
                link.close()
                throw PhoneSignerLinkFailure.closed
            }
            guard let typed else {
                outbox.send(.failure(id: "pair", failure: PhoneSignerFailure(.cancelled)))
                await outbox.finish()
                return false
            }
            outbox.send(.pairingCode(typed))
            let reply = try await phoneSignerDeadline(PhoneSigner.handshakeTimeout, closing: link) {
                try channel.open(try await link.receive())
            }
            switch reply {
            case .paired(let nonce?):
                // The computer says the digits are right; they must also be the ones it committed to.
                guard check.accepts(code: typed, nonce: nonce) else { throw PhoneSignerHandshakeFailure.authenticationFailed }
                await host.paired(computer)
                outbox.send(.paired(nonce: nil))
                return true
            case .failure(_, let failure) where failure.code == .wrongCode:
                guard let left = failure.attemptsLeft, left > 0 else {
                    _ = await host.pairingCode(asking, 0)   // lets the owner see that the tries are used up
                    return false
                }
                attemptsLeft = left
            default:
                throw PhoneSignerHandshakeFailure.malformed
            }
        }
    }
}
