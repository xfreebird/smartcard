import Foundation

/// One experimental SafeNet IDPrime signing operation on an isolated reader session.
final class IDPrimeCard {
    let identities: [IDPrimeIdentity]
    private let session: Session
    private let signingEnabled: () -> Bool
    private let stateLock = NSLock()
    private var consumed = false

    static func matches(_ atr: Data?) -> Bool { TokenRecognizer.idPrimeProfile(atr: atr) != nil }

    init(transport: CardTransport, eligible: (Data) throws -> Bool,
         signingEnabled: @escaping () -> Bool) throws {
        guard signingEnabled(), let atr = transport.atr, let profile = TokenRecognizer.idPrimeProfile(atr: atr)
        else { throw UnsupportedTokenError(family: .idPrime) }
        let session = Session(transport: transport, atr: atr, profile: profile)
        self.session = session
        self.signingEnabled = signingEnabled
        identities = try session.discover().filter {
            try X509Validity($0.certificate).isCurrent && eligible($0.certificate)
        }
        guard !identities.isEmpty else {
            throw CardError.signFailed("No current MDQSign signing certificate on this SafeNet IDPrime")
        }
    }

    func sign(_ info: Data, certificate: Data, askingPIN: () throws -> String,
              progress: ((SigningService.Step) -> Void)? = nil) throws -> Data {
        try stateLock.withLock {
            guard !consumed else { throw CardError.cardChanged }
            consumed = true
        }
        defer { session.transport.disconnect() }
        guard let selected = identities.first(where: { $0.certificate == certificate }) else {
            throw CardError.cardChanged
        }
        guard let algorithm = PhoneSignerDigestPolicy.algorithm(of: info),
              let digest = PhoneSignerDigestPolicy.digest(of: info) else {
            throw CardError.signFailed("SafeNet IDPrime requires a SHA-256 or SHA-1 DigestInfo")
        }
        // SHA-1 is the captured md940 MPass contract (2026-12-30): algorithm reference 0x02
        // with the full DigestInfo as the hash input. Other profiles stay SHA-256-only.
        if algorithm == .sha1, session.profile != .md940 {
            throw CardError.signFailed("SafeNet IDPrime SHA-1 requires the md940 profile")
        }
        try checkEnabled()
        try session.transport.prepareForTokenSigning()
        let pin = try askingPIN()
        guard ExperimentalTokens.acceptsSafeNetPIN(pin) else {
            throw CardError.signFailed("Unsupported SafeNet IDPrime PIN format")
        }

        // VERIFY sends a clear PIN to the token. Consent may outlive the original card,
        // its key/PIN mapping, or the experimental setting. Re-read before submitting it.
        progress?(.verifyingPIN)
        try checkEnabled()
        guard try session.discover().contains(selected), try X509Validity(certificate).isCurrent else {
            throw CardError.cardChanged
        }
        try checkEnabled()
        try session.verify(pin, signaturePIN: selected.usesSignaturePIN)
        progress?(.signing)
        try checkEnabled()
        let mse: Data, hash: Data, echo: Data
        if algorithm == .sha1 {
            mse = Data(hex: "002241B6068001028401") + Data([selected.keyReference])
            hash = Data(hex: "002A90A0259023") + info
            echo = info
        } else {
            mse = Data(hex: "002241B6068001428401") + Data([selected.keyReference])
            hash = Data(hex: "002A90A0229020") + digest
            echo = digest
        }
        _ = try session.send(mse, limit: 0)
        guard try session.send(hash, limit: echo.count, case4Le: UInt8(echo.count)) == echo else {
            throw CardError.cardNotResponding
        }
        let signature = try session.send(Data(hex: "002A9E9A00"), limit: selected.keyBytes)
        guard signature.count == selected.keyBytes,
              PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: certificate)
        else { throw CardError.signFailed("SafeNet IDPrime signature did not verify") }
        return signature
    }

    /// Read-only handoff. The installed client must own its own connection and credentials.
    /// This native session can neither verify a PIN nor sign after it has been handed off.
    func releaseForMPass(reader: String, certificate: Data) throws -> IDPrimeIdentity {
        try stateLock.withLock {
            guard !consumed else { throw CardError.cardChanged }
            consumed = true
        }
        defer { session.transport.disconnect() }
        try checkEnabled()
        guard session.profile == .md940, session.transport.isLocalReader, !reader.isEmpty,
              !reader.utf8.contains(0), session.transport.readerName.utf8.elementsEqual(reader.utf8),
              identities.count == 1, let identity = identities.first,
              identity.certificate == certificate, !identity.usesSignaturePIN else {
            throw UnsupportedTokenError(family: .idPrime)
        }
        return identity
    }

    private func checkEnabled() throws {
        try Task.checkCancellation()
        guard signingEnabled() else { throw UnsupportedTokenError(family: .idPrime) }
        guard session.transport.atr == session.atr else { throw CardError.cardChanged }
    }

    private struct Session {
        let transport: CardTransport
        let atr: Data
        let profile: IDPrimeProfile

        func discover() throws -> [IDPrimeIdentity] {
            let containers = try read(0x0204, byPath: true, limit: 100 * 86)
            let keyMap = profile == .md940 ? try read(0x0005, byPath: true, limit: 256 * 8) : nil
            let index = try read(0x0101, byPath: true, limit: 8192)
            return try IDPrimeIdentity.load(profile: profile, containers: containers, keyMap: keyMap, index: index) {
                try read($0, byPath: false, limit: 8192)
            }
        }

        private func read(_ file: UInt16, byPath: Bool, limit: Int) throws -> Data {
            if byPath {
                _ = try send(Data(hex: "00A4040C0BA000000018800000000662"), limit: 0)
            }
            let id = Data([UInt8(file >> 8), UInt8(truncatingIfNeeded: file)])
            let select = Data([0, 0xA4, byPath ? 8 : 0, 0, 2]) + id
            let fci = try send(select, limit: 512, case4Le: 0)
            let size = try fileSize(fci, id: id)
            guard (1...limit).contains(size) else { throw CardError.cardNotResponding }
            var data = Data()
            while data.count < size {
                let length = min(0xE0, size - data.count)
                let read = Data([0, 0xB0, UInt8(data.count >> 8), UInt8(truncatingIfNeeded: data.count), UInt8(length)])
                let chunk = try send(read, limit: length)
                guard chunk.count == length else { throw CardError.cardNotResponding }
                data.append(chunk)
            }
            return data
        }

        private func fileSize(_ fci: Data, id: Data) throws -> Int {
            let outer = try ProtectionASN1.parse(fci)
            guard outer.tag == 0x6F || outer.tag == 0x62 else { throw CardError.cardNotResponding }
            let fields = outer.children.flatMap { $0.tag == 0x62 ? $0.children : [$0] }
            let identifiers = fields.filter { $0.tag == 0x83 }
            let sizes = fields.filter { $0.tag == 0x80 || $0.tag == 0x81 }
            guard identifiers.count <= 1, identifiers.allSatisfy({ $0.content == id }),
                  sizes.count == 1, let bytes = sizes.first?.content, (1...2).contains(bytes.count) else {
                throw CardError.cardNotResponding
            }
            return bytes.reduce(0) { $0 * 256 + Int($1) }
        }

        /// Only GET RESPONSE may follow 61xx. Never replay a command, including after 6Cxx.
        func send(_ command: Data, limit: Int, case4Le: UInt8? = nil) throws -> Data {
            var next = command
            // PC/SC T=0 sends Lc and data first, then reads the result via GET RESPONSE.
            if let case4Le, !transport.usesPCSCT0 { next.append(case4Le) }
            var result = Data()
            for _ in 0..<16 {
                try Task.checkCancellation()
                let response = Data(try transport.transmit(next))
                guard response.count >= 2, response.count - 2 <= limit - result.count else {
                    throw CardError.cardNotResponding
                }
                let sw1 = response[response.count - 2], sw2 = response[response.count - 1]
                result.append(response.dropLast(2))
                if sw1 == 0x90 && sw2 == 0 { return result }
                guard sw1 == 0x61, result.count < limit else { throw CardError.cardNotResponding }
                next = Data([0, 0xC0, 0, 0, sw2])
            }
            throw CardError.cardNotResponding
        }

        /// VERIFY is deliberately outside the continuation loop. An interrupted transfer
        /// may already have consumed a retry. Do not expose card data or the transport error.
        func verify(_ pin: String, signaturePIN: Bool) throws {
            let length = profile == .md940 ? 16 : pin.utf8.count
            var command = Data(count: 5 + length)
            defer { command.resetBytes(in: 0..<command.count) }
            command[1] = 0x20
            command[3] = signaturePIN ? 0x83 : 0x11
            command[4] = UInt8(length)
            for (i, digit) in pin.utf8.enumerated() { command[5 + i] = digit }
            let unknown = CardError.signFailed("SafeNet PIN outcome unknown. Stop and check the token before another attempt.")
            guard let response = try? transport.transmit(command), response.count == 2 else { throw unknown }
            let status = response.reduce(UInt16(0)) { $0 << 8 | UInt16($1) }
            switch status {
            case 0x9000: return
            case 0x6983: throw CardError.pinBlocked
            case 0x63C0...0x63CF: throw CardError.wrongPIN(remaining: Int(status & 15))
            default: throw unknown
            }
        }
    }
}

// MARK: - Holder PIN change (md940 physical user role, TOK-18)

/// Why a token PIN change stopped before any secret was dispatched.
public enum TokenPINChangeStop: Error, Equatable, Sendable {
    case unsupportedProfile
    case notLocalReader
    case cardChanged
    case consentRequired
    case input(TokenPINInputIssue)
    /// The public status read failed or disclosed no exact remaining count.
    case statusUnknown
    /// Fewer than two remaining attempts, a low flag, or a blocked PIN.
    case retryBudgetUnsafe(remaining: Int?)
    /// The evidence gate refused; nothing was sent.
    case preparation([TokenPINChangeIssue])
}

/// A dispatched change's categorical result and the saved accounts it affects.
public struct TokenPINChangeOutcome: Equatable, Sendable {
    public let result: TokenPINChangeResult
    public let affectedAccounts: Set<String>
    public init(result: TokenPINChangeResult, affectedAccounts: Set<String>) {
        self.result = result
        self.affectedAccounts = affectedAccounts
    }
}

public enum TokenPINChangeStep: Equatable, Sendable {
    case checkingCard, readingStatus, changing, done
}

extension IDPrimeCard {
    /// Non-consuming public user-PIN status: the vendor's GET DATA PIN-info query
    /// (capture 2026-12-30). `DF21[0]` is the remaining count in any authentication
    /// state; no PIN is sent and no attempt is spent.
    func userPINStatus() throws -> TokenPINRetries {
        _ = try session.send(Data(hex: "00A4040C0BA000000018800000000662"), limit: 0)
        let command = Data([0x00, 0xCB, 0x00, 0xFF, 0x05, 0xA0, 0x03, 0x83, 0x01, 0x11])
        let data = try session.send(command, limit: 256, case4Le: 0x00)
        guard let object = BERTLV.first(0xA0, in: data),
              BERTLV.first(0x83, in: object) == Data([0x11]),
              let counters = BERTLV.first(0xDF21, in: object), counters.count >= 1,
              BERTLV.first(0xDF28, in: object) == Data([0x10]) else {
            throw CardError.cardNotResponding
        }
        return TokenPINRetries(meaning: .remaining, value: Int(counters[counters.startIndex]), maximum: nil, low: false)
    }

    /// One authenticated holder change of the md940 physical user PIN, exactly as the
    /// vendor and OpenSC send it: `00 24 00 11 20` + current(16)‖new(16), zero-padded.
    /// The current value authenticates inside the change; there is no prior VERIFY, no
    /// retry-maximum parameter, no second attempt and no role/driver fallback. The
    /// evidence gate (spec/token-pin-change.md) must pass before anything is dispatched.
    func changeUserPIN(current: String, new: String, confirmation: String,
                       reader: String, insertion: String, expectedCertificate: Data,
                       holderConsent: Bool,
                       evidence: TokenPINChangeEvidence = TokenPINChangeEvidenceRegistry.md940User,
                       mode: TokenPINLinkMode = TokenPINChangeEvidenceRegistry.md940UserMode,
                       progress: ((TokenPINChangeStep) throws -> Void)? = nil) throws -> TokenPINChangeOutcome {
        try stateLock.withLock {
            guard !consumed else { throw CardError.cardChanged }
            consumed = true
        }
        defer { session.transport.disconnect() }
        guard session.profile == .md940 else { throw TokenPINChangeStop.unsupportedProfile }
        guard session.transport.isLocalReader else { throw TokenPINChangeStop.notLocalReader }
        guard !reader.isEmpty, session.transport.readerName.utf8.elementsEqual(reader.utf8) else {
            throw TokenPINChangeStop.cardChanged
        }
        guard holderConsent else { throw TokenPINChangeStop.consentRequired }
        guard let selected = identities.first(where: { $0.certificate == expectedCertificate }),
              !selected.usesSignaturePIN else { throw TokenPINChangeStop.cardChanged }
        let policy = TokenPINChangeEvidenceRegistry.md940UserPolicy
        if let issue = TokenPINChangeContract.validate(current: current, new: new, confirmation: confirmation, policy: policy) {
            throw TokenPINChangeStop.input(issue)
        }
        try checkEnabled()
        try session.transport.prepareForTokenSigning()
        try progress?(.checkingCard)
        guard session.transport.atr == session.atr, try session.discover().contains(selected) else {
            throw TokenPINChangeStop.cardChanged
        }
        try progress?(.readingStatus)
        let retries: TokenPINRetries
        do { retries = try userPINStatus() } catch { throw TokenPINChangeStop.statusUnknown }
        guard retries.hasExactRemaining, let remaining = retries.value, remaining >= 2, !retries.low else {
            throw TokenPINChangeStop.retryBudgetUnsafe(remaining: retries.value)
        }
        let accounts = Set(identities.filter { !$0.usesSignaturePIN }.map {
            "token-v1:idprime:user:" + $0.certificate.sha256().hexString.lowercased()
        })
        let deviceBinding = "atr:" + session.atr.hexString.lowercased()
        let target = TokenPINChangeTarget(
            profile: .md940, role: .user, transport: .localReader,
            reader: session.transport.readerName, insertion: insertion,
            certificateSHA256: expectedCertificate.sha256().hexString.lowercased(),
            keyBinding: "md940-key-\(selected.keyReference)-user", deviceBinding: deviceBinding)
        let scope = TokenPINAffectedScope(kind: .exactDeviceRole, deviceBinding: deviceBinding,
                                          accountIDs: accounts, evidenceID: TokenPINChangeEvidenceRegistry.captureReport)
        let issues = TokenPINChangeContract.assess(target: target, policy: policy, retries: retries,
                                                   evidence: evidence, mode: mode, scope: scope)
        if !issues.isEmpty && !TokenPINChangeAcceptance.ownerValidating {
            throw TokenPINChangeStop.preparation(issues)
        }
        // Consent may outlive the card: re-read identity and role before sending any secret.
        try checkEnabled()
        guard session.transport.atr == session.atr, try session.discover().contains(selected) else {
            throw TokenPINChangeStop.cardChanged
        }
        // Last stop: an error thrown here ends the change with no PIN sent.
        try progress?(.changing)
        var command = Data(count: 37)
        defer { command.resetBytes(in: 0..<command.count) }
        command[1] = 0x24
        command[3] = 0x11
        command[4] = 0x20
        for (i, digit) in current.utf8.enumerated() { command[5 + i] = digit }
        for (i, digit) in new.utf8.enumerated() { command[21 + i] = digit }
        // Record the dispatched stage before the call; keep it if the reply is lost.
        let reply: TokenPINChangeReply
        var trusted = false, refusalProvesNoMutation = false
        var remainingAfter: Int?
        do {
            let response = try session.transport.transmit(command)
            guard response.count == 2 else {
                reply = .malformed
                return finish(reply: reply, trusted: false, refusalProvesNoMutation: false,
                              remaining: nil, accounts: accounts, progress: progress)
            }
            let status = response.reduce(UInt16(0)) { $0 << 8 | UInt16($1) }
            switch status {
            case 0x9000:
                reply = .success; trusted = true
            case 0x63C0...0x63CF:
                // ISO semantics: a wrong current value refuses before writing the new one.
                reply = .wrongCurrent; trusted = true; refusalProvesNoMutation = true
                remainingAfter = Int(status & 15)
            case 0x6983:
                reply = .blocked; trusted = true; refusalProvesNoMutation = true; remainingAfter = 0
            default:
                reply = .otherRefusal
            }
        } catch {
            reply = .transportFailure
        }
        return finish(reply: reply, trusted: trusted, refusalProvesNoMutation: refusalProvesNoMutation,
                      remaining: remainingAfter, accounts: accounts, progress: progress)
    }

    private func finish(reply: TokenPINChangeReply, trusted: Bool, refusalProvesNoMutation: Bool,
                        remaining: Int?, accounts: Set<String>,
                        progress: ((TokenPINChangeStep) throws -> Void)?) -> TokenPINChangeOutcome {
        var result = TokenPINChangeContract.classify(stage: .changeDispatched, reply: reply, trusted: trusted,
                                                     refusalProvesNoMutation: refusalProvesNoMutation, remaining: remaining)
        if result.kind == .changed {
            // A failed public postcheck qualifies the confirmation; it never reopens the change.
            let postcheck = (try? userPINStatus()) != nil
            result = TokenPINChangeContract.classify(stage: .changeConfirmed, reply: .success, trusted: true,
                                                     postcheckUnavailable: !postcheck)
        }
        try? progress?(.done)
        return TokenPINChangeOutcome(result: result,
                                     affectedAccounts: result.vaultImpact == .invalidateAffected ? accounts : [])
    }
}
