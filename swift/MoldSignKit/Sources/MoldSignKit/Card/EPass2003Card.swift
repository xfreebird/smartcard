import Foundation

/// TOK-08. STISC CardFS signing identities on one reader. Never route this session through
/// CosmoX authentication, recovery, a PIN vault or the general raw-signing API.
final class EPass2003Card {
    private let channel: EPass2003Channel
    let identities: [EPass2003Objects]
    private let transport: CardTransport
    private let signingEnabled: () -> Bool
    private var consumed = false

    init(transport: CardTransport, eligible: (Data) throws -> Bool,
         signingEnabled: @escaping () -> Bool) throws {
        self.transport = transport
        self.signingEnabled = signingEnabled
        let channel = try EPass2003Channel(transport: transport)
        // The capture selects DF 2003 directly. Check its complete FCI including ENTERSAFE-ESPK.
        let df = try channel.send(0xA4, 0, 0, data: Data(hex: "2003"), le: 0)
        guard df == Data(hex: "6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF") else {
            throw CardError.signFailed("Unsupported ePass2003 application")
        }
        let directory = try Self.readFile(channel, fid: 0x6F01, size: 1500)
        let all = try EPass2003Objects.loadAll(directory: directory) { fid, size in
            try Self.readFile(channel, fid: fid, size: size)
        }
        identities = try all.filter {
            let current = try X509Validity($0.certificate).isCurrent
            return try current && eligible($0.certificate)
        }
        guard !identities.isEmpty else {
            throw CardError.signFailed("No current MDQSign signing certificate on this ePass2003")
        }
        self.channel = channel
    }

    private static func word(_ value: UInt16) -> Data { Data([UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]) }

    private static func readFile(_ channel: EPass2003Channel, fid: UInt16, size: Int) throws -> Data {
        guard (1...4096).contains(size) else { throw CardError.cardNotResponding }
        let fci = try channel.send(0xA4, 0, 0, data: word(fid), le: 0)
        var expected = Data(hex: "6F168002") + word(UInt16(size))
        expected += Data(hex: "820201008302") + word(fid)
        expected += Data(hex: "86089096FF96FFFFFFFF")
        guard fci == expected else { throw CardError.signFailed("Unexpected ePass2003 file metadata") }
        var output = Data()
        while output.count < size {
            let count = min(0x738, size - output.count)
            let chunk = try channel.send(0xB0, UInt8(output.count >> 8), UInt8(truncatingIfNeeded: output.count),
                                         le: UInt16(count))
            guard chunk.count == count else { throw CardError.cardNotResponding }
            output.append(chunk)
        }
        return output
    }

    /// Public CardFS metadata for holder-change preparation. The first byte of
    /// DF 2003 / EF 9F00 describes the configured ceiling on the MSCP layout.
    /// Neither byte establishes remaining attempts. Never query by trying a PIN.
    func readUserPINLimit(reader: String, certificate: Data) throws -> TokenPINRetries {
        guard !consumed else { throw CardError.cardChanged }
        consumed = true
        defer { transport.disconnect() }
        try checkSigningEnabled()
        guard transport.isLocalReader, !reader.isEmpty, reader == transport.readerName,
              EPass2003Channel.supports(atr: transport.atr),
              identities.filter({ $0.certificate == certificate }).count == 1,
              try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
        let file = try Self.readFile(channel, fid: 0x9F00, size: 2)
        try checkSigningEnabled()
        guard let maximum = file.first, (1...15).contains(maximum) else {
            throw CardError.signFailed("Unsupported ePass2003 PIN limit")
        }
        return TokenPINRetries(maximum: Int(maximum))
    }

    /// One verified certificate and one signature per secure session. Release the reader
    /// before the caller can contact the timestamp authority, including on failure.
    func sign(_ info: Data, certificate: Data, askingPIN: () throws -> String,
              progress: ((SigningService.Step) -> Void)? = nil) throws -> Data {
        guard !consumed, let selected = identities.first(where: { $0.certificate == certificate }) else {
            throw CardError.cardChanged
        }
        consumed = true
        defer { transport.disconnect() }
        let block = try Self.signatureBlock(info)
        try checkSigningEnabled()
        try transport.prepareForTokenSigning()
        let pin = try askingPIN()
        guard ExperimentalTokens.acceptsPIN(pin) else { throw CardError.signFailed("Unsupported ePass2003 PIN format") }
        progress?(.verifyingPIN)
        let challenge = try channel.send(0x84, 0, 0, le: 8)
        // Consent or a USB exchange can outlive the active setting or signing task.
        try checkSigningEnabled()
        guard try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
        try authenticate(EPass2003Crypto.answer(challenge: challenge, pin: pin))
        progress?(.signing)
        let mse = Data(hex: "8001848102") + Self.word(selected.privateHandle)
        guard try channel.send(0x22, 0x41, 0xB8, data: mse).isEmpty else { throw CardError.cardNotResponding }
        let signature = try channel.send(0x2A, 0x80, 0x86, data: block, le: 0)
        guard signature.count == 256,
              PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: certificate)
        else { throw CardError.signFailed("ePass2003 signature did not verify") }
        return signature
    }

    private func checkSigningEnabled() throws {
        try Task.checkCancellation()
        guard signingEnabled() else { throw UnsupportedTokenError(family: .ePass2003) }
    }

    /// The token accepts a full RSA block. Build it only from a supported canonical DigestInfo.
    static func signatureBlock(_ info: Data) throws -> Data {
        guard PhoneSignerDigestPolicy.algorithm(of: info) != nil else {
            throw CardError.signFailed("Expected a SHA-256 or SHA-1 DigestInfo")
        }
        return Data([0, 1]) + Data(repeating: 0xFF, count: 253 - info.count) + Data([0]) + info
    }

    private func authenticate(_ answer: Data) throws {
        do {
            guard try channel.send(0x82, 1, 0x81, data: answer).isEmpty else { throw CardError.cardNotResponding }
        } catch CardError.apduError(0x6983) {
            throw CardError.pinBlocked
        } catch CardError.apduError(let sw) where sw & 0xFFF0 == 0x63C0 {
            throw CardError.wrongPIN(remaining: Int(sw & 15))
        } catch CardError.apduError(0x6300) {
            throw CardError.wrongPIN(remaining: nil)
        } catch {
            throw CardError.signFailed("ePass2003 PIN outcome unknown. Stop and check the token before another attempt.")
        }
    }
}

// MARK: - Holder PIN change (COS 40 08 18 and 40 30 18 user role, TOK-18, TOK-23)

extension EPass2003Card {
    /// One authenticated holder change, exactly as the Windows vendor capture and OpenSC
    /// 0.27.1 send it: challenge–response EXTERNAL AUTHENTICATE of the current PIN at
    /// reference 0x81, then the proprietary `80 E5 04 01` write of
    /// `[(max<<4)|max] || SHA1(new)||uint32be(len)` with the maximum read from EF 9F00.
    /// A wrong current PIN refuses at authentication, before any change dispatch. There
    /// is no second attempt, no fallback and no probing with candidate values.
    /// COS 40 30 18 gets the same commands inside its TDEA channel. That follows OpenSC, which has one
    /// path for both ciphers; no vendor change was captured on that model.
    func changeUserPIN(current: String, new: String, confirmation: String,
                       reader: String, insertion: String, expectedCertificate: Data,
                       holderConsent: Bool,
                       evidence proposed: TokenPINChangeEvidence? = nil,
                       progress: ((TokenPINChangeStep) throws -> Void)? = nil) throws -> TokenPINChangeOutcome {
        guard !consumed else { throw CardError.cardChanged }
        consumed = true
        defer { transport.disconnect() }
        let atr = transport.atr
        guard EPass2003Channel.supports(atr: atr) else { throw TokenPINChangeStop.unsupportedProfile }
        let aes = atr == EPass2003Channel.atr
        let evidence = proposed ?? (aes ? TokenPINChangeEvidenceRegistry.ePass2003User
                                        : TokenPINChangeEvidenceRegistry.ePass2003TDEAUser)
        guard transport.isLocalReader else { throw TokenPINChangeStop.notLocalReader }
        guard !reader.isEmpty, reader == transport.readerName else { throw TokenPINChangeStop.cardChanged }
        guard holderConsent else { throw TokenPINChangeStop.consentRequired }
        guard let selected = identities.first(where: { $0.certificate == expectedCertificate }) else {
            throw TokenPINChangeStop.cardChanged
        }
        let policy = TokenPINChangeEvidenceRegistry.ePass2003UserPolicy
        if let issue = TokenPINChangeContract.validate(current: current, new: new, confirmation: confirmation, policy: policy) {
            throw TokenPINChangeStop.input(issue)
        }
        try checkSigningEnabled()
        try transport.prepareForTokenSigning()
        try progress?(.checkingCard)
        // Authoritative maximum from the card; byte 1 stays uninterpreted.
        let limitFile = try Self.readFile(channel, fid: 0x9F00, size: 2)
        guard let maximum = limitFile.first, (1...15).contains(maximum) else {
            throw TokenPINChangeStop.statusUnknown
        }
        try checkSigningEnabled()
        guard try refreshIdentities().contains(where: { $0.certificate == expectedCertificate }) else {
            throw TokenPINChangeStop.cardChanged
        }
        try progress?(.readingStatus)
        var retries = TokenPINRetries(maximum: Int(maximum))
        if evidence.nonConsumingStatus || TokenPINChangeAcceptance.ownerValidating, !evidence.statusID.isEmpty {
            retries = try userPINRetries(maximum: Int(maximum))
        }
        if retries.hasExactRemaining {
            guard let remaining = retries.value, remaining >= 2, !retries.low else {
                throw TokenPINChangeStop.retryBudgetUnsafe(remaining: retries.value)
            }
        }
        let accounts = Set(identities.map {
            "token-v1:epass2003:user:" + $0.certificate.sha256().hexString.lowercased()
        })
        let deviceBinding = "atr:" + (transport.atr ?? Data()).hexString.lowercased()
        let target = TokenPINChangeTarget(
            profile: aes ? .ePass400818 : .ePass403018, role: .user, transport: .localReader,
            reader: transport.readerName, insertion: insertion,
            certificateSHA256: expectedCertificate.sha256().hexString.lowercased(),
            keyBinding: "epass2003-key-\(selected.privateHandle)-user", deviceBinding: deviceBinding)
        let scope = TokenPINAffectedScope(kind: .exactDeviceRole, deviceBinding: deviceBinding,
                                          accountIDs: accounts,
                                          evidenceID: aes ? TokenPINChangeEvidenceRegistry.ePassCaptureReport
                                                          : TokenPINChangeEvidenceRegistry.ePassTDEAReview)
        let issues = TokenPINChangeContract.assess(target: target, policy: policy, retries: retries,
                                                   evidence: evidence, mode: .notApplicable, scope: scope)
        if !issues.isEmpty && !TokenPINChangeAcceptance.ownerValidating {
            throw TokenPINChangeStop.preparation(issues)
        }
        // Consent may outlive the card: re-read identity before sending any secret.
        try checkSigningEnabled()
        guard transport.atr == atr,
              try refreshIdentities().contains(where: { $0.certificate == expectedCertificate }) else {
            throw TokenPINChangeStop.cardChanged
        }
        // Last stop: an error thrown here ends the change with no PIN sent.
        try progress?(.changing)
        let authReply: TokenPINChangeReply
        var authTrusted = false
        var authRemaining: Int?
        do {
            let challenge = try channel.send(0x84, 0, 0, le: 8)
            let answer = try EPass2003Crypto.answer(challenge: challenge, pin: current)
            _ = try channel.send(0x82, 1, 0x81, data: answer)
            authReply = .success; authTrusted = true
        } catch CardError.apduError(let sw) where sw & 0xFFF0 == 0x63C0 {
            authReply = .wrongCurrent; authTrusted = true; authRemaining = Int(sw & 15)
        } catch CardError.apduError(0x6300) {
            authReply = .wrongCurrent; authTrusted = true
        } catch CardError.apduError(0x6983) {
            authReply = .blocked; authTrusted = true; authRemaining = 0
        } catch {
            authReply = .transportFailure
        }
        if authReply != .success {
            let result = TokenPINChangeContract.classify(stage: .authenticationDispatched, reply: authReply,
                                                         trusted: authTrusted, remaining: authRemaining)
            try? progress?(.done)
            return TokenPINChangeOutcome(result: result,
                                         affectedAccounts: result.vaultImpact == .invalidateAffected ? accounts : [])
        }
        var payload = Data([(UInt8(maximum) << 4) | UInt8(maximum)])
        var hash = try EPass2003Crypto.pinHash(new)
        defer { hash.resetBytes(in: 0..<hash.count) }
        payload.append(hash)
        let changeReply: TokenPINChangeReply
        do {
            _ = try channel.send(0xE5, 0x04, 0x01, data: payload, cla: 0x8C)
            changeReply = .success
        } catch {
            changeReply = .transportFailure
        }
        var result = TokenPINChangeContract.classify(stage: .changeDispatched, reply: changeReply,
                                                     trusted: changeReply == .success)
        if result.kind == .changed {
            // A failed public postcheck qualifies the confirmation; it never reopens the change.
            let postcheck = (try? Self.readFile(channel, fid: 0x9F00, size: 2)) != nil
            result = TokenPINChangeContract.classify(stage: .changeConfirmed, reply: .success, trusted: true,
                                                     postcheckUnavailable: !postcheck)
        }
        try? progress?(.done)
        return TokenPINChangeOutcome(result: result,
                                     affectedAccounts: result.vaultImpact == .invalidateAffected ? accounts : [])
    }

    /// OpenSC's remaining probe: a no-data EXTERNAL AUTHENTICATE after a fresh challenge.
    /// Run only when reviewed evidence marks it non-consuming for this issuance.
    private func userPINRetries(maximum: Int) throws -> TokenPINRetries {
        _ = try channel.send(0x84, 0, 0, le: 8)
        do {
            _ = try channel.send(0x82, 1, 0x81)
            return TokenPINRetries(meaning: .unknown, value: nil, maximum: maximum, low: false)
        } catch CardError.apduError(let sw) where sw & 0xFFF0 == 0x63C0 {
            return TokenPINRetries(meaning: .remaining, value: Int(sw & 15), maximum: maximum, low: false)
        } catch CardError.apduError(0x6983) {
            return TokenPINRetries(meaning: .remaining, value: 0, maximum: maximum, low: false)
        } catch {
            throw TokenPINChangeStop.statusUnknown
        }
    }

    private func refreshIdentities() throws -> [EPass2003Objects] {
        let directory = try Self.readFile(channel, fid: 0x6F01, size: 1500)
        return try EPass2003Objects.loadAll(directory: directory) { fid, size in
            try Self.readFile(channel, fid: fid, size: size)
        }
    }
}
