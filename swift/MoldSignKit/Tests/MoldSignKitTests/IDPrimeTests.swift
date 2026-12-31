import XCTest
@testable import MoldSignKit

final class IDPrimeTests: XCTestCase {
    private struct Vector: Decodable {
        let atr, certificate, digestInfo, signature, select, mse, hash, compute: String
        let files: [String: String]
        var der: Data { Data(hex: certificate) }
        var info: Data { Data(hex: digestInfo) }

        func token() throws -> SimulatedIDPrime {
            let token = SimulatedIDPrime(certificates: [])
            token.atr = Data(hex: atr)
            for (file, contents) in files {
                token.files[try XCTUnwrap(UInt16(file, radix: 16))] = Data(hex: contents)
            }
            token.signer = { _, digestInfo in
                XCTAssertEqual(digestInfo, info)
                return Data(hex: signature)
            }
            return token
        }
    }

    private func vector() throws -> Vector {
        let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/idprime.json")
        return try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
    }

    private func card(_ token: SimulatedIDPrime, enabled: @escaping () -> Bool = { true }) throws -> IDPrimeCard {
        try IDPrimeCard(transport: token, eligible: { _ in true }, signingEnabled: enabled)
    }

    func testSharedWireVectorCompressedCertificateSignaturePINAndSingleOperation() throws {
        let v = try vector(), token = try v.token()
        let driver = try card(token)
        XCTAssertEqual(token.select, Data(hex: v.select))
        XCTAssertEqual(token.selectedFiles, [0x0204, 0x0005, 0x0101, 0x1003])
        XCTAssertEqual(driver.identities.map(\.certificate), [v.der])
        XCTAssertEqual(driver.identities.map(\.usesSignaturePIN), [true])
        XCTAssertFalse(token.prepared)
        XCTAssertEqual(token.pinAttempts, 0)
        var steps: [SigningService.Step] = []
        let signature = try driver.sign(v.info, certificate: v.der, askingPIN: {
            XCTAssertTrue(token.prepared)
            return SimulatedIDPrime.pin
        }, progress: { steps.append($0) })
        XCTAssertEqual(steps, [.verifyingPIN, .signing])
        XCTAssertEqual(signature, Data(hex: v.signature))
        XCTAssertEqual(token.signingCommands, [v.mse, v.hash, v.compute].map { Data(hex: $0) })
        XCTAssertEqual(token.continuations, 1)
        XCTAssertEqual(token.pinReference, 0x83)
        XCTAssertTrue(token.disconnected)
        XCTAssertThrowsError(try driver.sign(v.info, certificate: v.der, askingPIN: {
            XCTFail("Second prompt"); return ""
        }))
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
    }

    func testOnlyPCSCT0OmitsCase4LeAndFetchesEachResult() throws {
        let v = try vector()
        for profile in [IDPrimeProfile.md930, .md940] {
            for t0 in [false, true] {
                let token = SimulatedIDPrime(certificates: [v.der], profile: profile)
                // The same ATR also reaches a transport that accepts complete APDUs.
                if profile == .md940 { token.atr = Data(hex: "3B7F96000080318065B0855956FB120FFE829000") }
                token.usesPCSCT0 = t0
                token.signer = { _, _ in Data(hex: v.signature) }
                let driver = try card(token)
                let signature = try driver.sign(v.info, certificate: v.der, askingPIN: { SimulatedIDPrime.pin })
                XCTAssertEqual(signature, Data(hex: v.signature))
                XCTAssertEqual(token.pinAttempts, 1)
                XCTAssertEqual(token.signatures, 1)
                let hash = Data(hex: v.hash)
                XCTAssertEqual(Array(token.signingCommands.dropFirst()), [t0 ? Data(hash.dropLast()) : hash, Data(hex: v.compute)])
                XCTAssertEqual(token.continuations, t0 ? token.selectedFiles.count + 2 : 1)
            }
        }
    }

    #if canImport(Security)
    func testSHA1SignsTheMPassDigestInfoWithTheCapturedWireContract() throws {
        let identity = try TestIdentity(commonName: "SHA1 HOLDER", signing: true)
        let token = try SimulatedIDPrime(identities: [identity])
        let driver = try card(token)
        let cert = identity.certDER
        let info = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("eSemnBun IDPrime SHA-1 MPass synthetic challenge".utf8))
        XCTAssertEqual(info.count, 35)
        XCTAssertEqual(driver.identities.map(\.usesSignaturePIN), [false])
        let signature = try driver.sign(info, certificate: cert, askingPIN: { SimulatedIDPrime.pin })
        XCTAssertTrue(PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: cert))
        // Captured md940 SHA-1 contract: MSE reference 0x02, PSO tag 90 with the full
        // 35-byte DigestInfo (echoed), then the same compute command as SHA-256.
        XCTAssertEqual(token.signingCommands, [
            Data(hex: "002241B606800102840155"),
            Data(hex: "002A90A0259023") + info + Data([0x23]),
            Data(hex: "002A9E9A00")])
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.pinReference, 0x11)
        XCTAssertEqual(token.signatures, 1)
        XCTAssertTrue(token.disconnected)
        XCTAssertThrowsError(try driver.sign(info, certificate: cert, askingPIN: {
            XCTFail("Second prompt"); return ""
        }))
        XCTAssertEqual(token.signatures, 1)
    }

    func testSHA1T0OmitsCase4LeAndEchoesTheFullDigestInfo() throws {
        let identity = try TestIdentity(commonName: "SHA1 HOLDER", signing: true)
        let token = try SimulatedIDPrime(identities: [identity])
        token.usesPCSCT0 = true
        let driver = try card(token)
        let info = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("t0 sha1".utf8))
        let signature = try driver.sign(info, certificate: identity.certDER, askingPIN: { SimulatedIDPrime.pin })
        XCTAssertTrue(PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: identity.certDER))
        let hash = Data(hex: "002A90A0259023") + info + Data([0x23])
        XCTAssertEqual(Array(token.signingCommands.dropFirst()), [Data(hash.dropLast()), Data(hex: "002A9E9A00")])
    }

    func testPhoneSignsTheExactMPassLoginAndNoOtherSHA1() throws {
        let identity = try TestIdentity(commonName: "PHONE MPASS", signing: true)
        let info = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("login".utf8))
        let hash = identity.certDER.sha256().hexString
        func request(_ origin: String?, documents: [String] = ["document.xml"], digest: Data? = nil) -> PhoneSignerSignRequest {
            PhoneSignerSignRequest(batch: "b", index: 0, documents: documents, origin: origin, certificateSHA256: hash,
                                   digestInfo: digest ?? info)
        }
        XCTAssertTrue(request("https://mpass.gov.md").isMPassLogin)
        for other in [request(nil), request("https://msign.gov.md"), request("https://mpass.gov.md.example"),
                      request("https://mpass.gov.md", documents: ["a", "b"]),
                      request("https://mpass.gov.md", digest: XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data()))] {
            XCTAssertFalse(other.isMPassLogin)
        }
        for (login, signaturePIN, enabled, signs) in [(true, false, true, true), (false, false, true, false),
                                                      (true, true, true, false), (true, false, false, false)] {
            let token = try SimulatedIDPrime(identities: [identity], signaturePIN: signaturePIN)
            let service = SigningService(tokenIssuers: [identity.certDER])
            service.transportFactory = { _ in token }
            service.safeNetMPassEnabled = enabled
            let sign = { try service.signDigestInfo(info, pin: SimulatedIDPrime.pin, expectedCertificateDER: identity.certDER,
                                                    expectedIDPrime: true, expectedSignaturePIN: signaturePIN, mpassLogin: login) }
            if signs {
                XCTAssertTrue(PhoneSignerDigestPolicy.verify(signature: try sign(), digestInfo: info, certificateDER: identity.certDER))
            } else {
                XCTAssertThrowsError(try sign())
            }
            XCTAssertEqual(token.pinAttempts, signs ? 1 : 0)
        }
    }

    func testSHA1RequiresMD940AndTheMPassGate() throws {
        let identity = try TestIdentity(commonName: "SHA1 HOLDER", signing: true)
        let info = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("x".utf8))
        // The driver refuses SHA-1 on a non-md940 profile before any PIN.
        let md930 = try SimulatedIDPrime(identities: [identity], profile: .md930)
        let driver930 = try card(md930)
        XCTAssertThrowsError(try driver930.sign(info, certificate: identity.certDER, askingPIN: {
            XCTFail("SHA-1 on md930 prompted"); return ""
        }))
        XCTAssertEqual(md930.pinAttempts, 0)
        // The shared pre-consent gate refuses general SHA-1 for an IDPrime identity but
        // allows the scoped MPass exemption on a user-role identity only.
        let summary = SigningService.CertificateSummary(der: identity.certDER, isIDPrime: true)
        XCTAssertThrowsError(try summary.checkTokenSignature(sha256: false))
        XCTAssertThrowsError(try summary.checkTokenSignature(sha256: false, idPrimeMPassSHA1: false))
        XCTAssertNoThrow(try summary.checkTokenSignature(sha256: false, idPrimeMPassSHA1: true))
        XCTAssertNoThrow(try summary.checkTokenSignature(sha256: true))
        let signatureRole = SigningService.CertificateSummary(der: identity.certDER, isIDPrime: true, usesSignaturePIN: true)
        XCTAssertThrowsError(try signatureRole.checkTokenSignature(sha256: false, idPrimeMPassSHA1: true))
    }
    #endif

    func testSparseSlotsAndDistinct930And940KeyRules() throws {
        let v = try vector()
        let profiles: [(IDPrimeProfile, Bool, UInt8)] = [
            (.md930, false, 0x13), (.md930, true, 0x12), (.md930Plus, false, 0x12),
            (.md930Plus, true, 0x12), (.md940, false, 0x55), (.md940, true, 0x55)
        ]
        for (profile, exchange, key) in profiles {
            let token = SimulatedIDPrime(certificates: [v.der], profile: profile, exchange: exchange)
            token.signer = { _, _ in Data(hex: v.signature) }
            let driver = try card(token)
            XCTAssertEqual(token.selectedFiles.contains(5), profile == .md940)
            XCTAssertEqual(driver.identities.map(\.usesSignaturePIN), [false])
            _ = try driver.sign(v.info, certificate: v.der, askingPIN: { SimulatedIDPrime.pin })
            XCTAssertEqual(token.selectedKey, key)
            XCTAssertEqual(token.pinReference, 0x11)
            XCTAssertEqual(token.pinAttempts, 1)
        }
    }

    func testRequiresOptInAndKnownProfileBeforeSendingAnyCommand() throws {
        let token = try vector().token()
        XCTAssertThrowsError(try card(token, enabled: { false }))
        for hex in ["", "3BFF9600008131FE4380318065B00000000012917882900069",
                    "3B7F96000080318065B0850300EF120FFE829000",
                    "3BFF9600008131804380318065B0850300EF120FFE82900066"] {
            token.atr = Data(hex: hex)
            XCTAssertFalse(IDPrimeCard.matches(token.atr))
            XCTAssertThrowsError(try card(token))
        }
        XCTAssertEqual(token.calls, 0)
    }

    func testInvalidOrAmbiguousPublicMetadataStopsDiscovery() throws {
        let v = try vector()
        let mutations: [(SimulatedIDPrime) -> Void] = [
            { $0.files[0x0204]!.removeLast() }, { $0.files[0x0204]![172] = 0 },
            { $0.files[0x0204]![252] = 0 }, { $0.files[0x0204]![255] = 16 },
            { $0.files[5] = nil }, { $0.files[5]!.removeLast() }, { $0.files[5]![0] = 0 },
            { $0.files[5]![1] = 0 }, { $0.files[5]![1] = 0xFF }, { $0.files[5]![2] = 1 },
            { $0.files[5]![7] = 2 }, { $0.files[5]![7] = 4 },
            { $0.files[5]!.append(Data([1, 0x22, 2, 0, 0, 0, 0, 1])) },
            { $0.files[5]!.append(Data([1, 0x32, 1, 0, 0, 0, 0, 1])) },
            { $0.files[0x0101]![0] = 2 }, { $0.files[0x0101]![8] = 65 },
            { $0.files[0x0101]![10] = 65 }, { $0.files[0x0101]![4] ^= 1 },
            { $0.files[0x0101]!.replaceSubrange(1...2, with: [0x02, 0x04]) },
            { $0.files[0x1003]![2] ^= 1 }, { $0.files[0x1003]![3] = 255 },
            { $0.files[0x1003]![99] ^= 1 }, { $0.files[0x1003]!.removeLast() },
            { $0.files[0x1003]!.append(0) }, { $0.files[0x1003] = Data(count: 8193) },
            { $0.fciOverride = Data(hex: "6F048002FFFF") },
            { $0.fciOverride = Data(hex: "6F088002010283020101") },
            { $0.fciOverride = Data(hex: "6F088002010280020102") },
            { $0.endlessContinuation = true }
        ]
        for (i, mutation) in mutations.enumerated() {
            let token = try v.token()
            mutation(token)
            XCTAssertThrowsError(try card(token), "mutation \(i)")
            XCTAssertEqual(token.pinAttempts, 0)
        }
        let duplicate = SimulatedIDPrime(certificates: [v.der, v.der])
        XCTAssertThrowsError(try card(duplicate))
        duplicate.files[0x0101]![23] = 1
        XCTAssertThrowsError(try card(duplicate))
    }

    func testWrongCardInvalidDigestAndIsolationFailureStopBeforePrompt() throws {
        let v = try vector()
        // SHA-1 is now a supported md940 driver capability (gated for MPass above this layer);
        // its refusal lives in testSHA1RequiresMD940AndTheMPassGate, not here.
        for (info, der, isolated) in [(v.info + Data([0]), v.der, true),
                                     (v.info, v.der + Data([0]), true), (v.info, v.der, false)] {
            let token = try v.token(), driver = try card(token)
            token.allowIsolation = isolated
            XCTAssertThrowsError(try driver.sign(info, certificate: der, askingPIN: {
                XCTFail("Ineligible operation prompted"); return ""
            }))
            XCTAssertEqual(token.pinAttempts, 0)
            XCTAssertTrue(token.disconnected)
        }
    }

    func testConsentDoesNotSurviveChangedCardKeyOrRoleAndNoPINRetries() throws {
        let v = try vector()
        let changes: [(SimulatedIDPrime) -> Void] = [
            { $0.atr = nil }, { $0.files[5]![1] = 0x51 }, { $0.files[5]![7] = 1 },
            { $0.files[0x0204]![172] = 67 },
            { token in
                var changed = v.der
                changed[changed.count - 1] ^= 1
                token.files[0x1003] = changed
                token.files[0x0101]!.replaceSubrange(3...4, with: [0, 0])
            }
        ]
        for change in changes {
            let token = try v.token(), driver = try card(token)
            XCTAssertThrowsError(try driver.sign(v.info, certificate: v.der, askingPIN: {
                change(token); return SimulatedIDPrime.pin
            }))
            XCTAssertEqual(token.pinAttempts, 0)
            XCTAssertTrue(token.disconnected)
        }
        for pin in ["", "123", "12 34", "123a", "１２３４", String(repeating: "7", count: 17)] {
            let token = try v.token()
            XCTAssertThrowsError(try card(token).sign(v.info, certificate: v.der, askingPIN: { pin }))
            XCTAssertEqual(token.pinAttempts, 0)
        }
        var enabled = true
        let token = try v.token(), driver = try card(token, enabled: { enabled })
        XCTAssertThrowsError(try driver.sign(v.info, certificate: v.der, askingPIN: {
            enabled = false
            return SimulatedIDPrime.pin
        }))
        XCTAssertEqual(token.pinAttempts, 0)
    }

    func testBlockedWrongAndUncertainVerificationOutcomesStopWithoutRecovery() throws {
        let v = try vector()
        for reply in ["63C2", "6983", "6985", "6100", "6C10", "009000", "90", ""] {
            let token = try v.token()
            token.verifyReply = reply.isEmpty ? nil : Data(hex: reply)
            XCTAssertThrowsError(try card(token).sign(v.info, certificate: v.der, askingPIN: { SimulatedIDPrime.pin })) { error in
                switch (reply, error) {
                case ("63C2", CardError.wrongPIN(remaining: 2)), ("6983", CardError.pinBlocked): break
                default: XCTAssertTrue(error.localizedDescription.contains("SafeNet PIN outcome unknown"))
                }
            }
            XCTAssertEqual(token.pinAttempts, 1)
            XCTAssertEqual(token.signatures, 0)
            XCTAssertEqual(token.powerCycles, 0)
            XCTAssertTrue(token.disconnected)
        }
    }

    func testTamperedEchoOrSignatureFailsWithoutReplay() throws {
        let v = try vector()
        for echo in [true, false] {
            let token = try v.token()
            token.tamperEcho = echo
            token.incorrectSignature = !echo
            XCTAssertThrowsError(try card(token).sign(v.info, certificate: v.der, askingPIN: { SimulatedIDPrime.pin }))
            XCTAssertEqual(token.signatures, echo ? 0 : 1)
            XCTAssertEqual(token.pinAttempts, 1)
            XCTAssertTrue(token.disconnected)
        }
    }

    func testServiceRequiresTrustedCertificateAndExplicitPINRole() throws {
        let v = try vector()
        let untrusted = SigningService()
        untrusted.experimentalTokens = true
        untrusted.transportFactory = { _ in try v.token() }
        XCTAssertThrowsError(try untrusted.readCertificates(reader: "Synthetic"))
        let service = SigningService(tokenIssuers: [v.der])
        XCTAssertFalse(service.experimentalTokens, "Native IDPrime needs no experimental opt-in")
        var sessions = [SimulatedIDPrime]()
        service.readersWithCards = { ["Synthetic"] }
        service.transportFactory = { _ in
            let token = try v.token()
            sessions.append(token)
            return token
        }
        let certificate = try XCTUnwrap(service.listCards().first?.certificate)
        XCTAssertEqual(certificate.der, v.der)
        XCTAssertTrue(certificate.isIDPrime && certificate.isUSBToken && certificate.usesSignaturePIN)
        XCTAssertThrowsError(try service.signDigestInfo(v.info, pin: SimulatedIDPrime.pin, expectedCertificateDER: v.der,
                                                       expectedIDPrime: true))
        XCTAssertTrue(sessions.allSatisfy { $0.pinAttempts == 0 })
        let signature = try service.signDigestInfo(v.info, pin: SimulatedIDPrime.pin, expectedCertificateDER: v.der,
                                                   expectedIDPrime: true, expectedSignaturePIN: true)
        XCTAssertEqual(signature, Data(hex: v.signature))
        XCTAssertEqual(sessions.last?.pinAttempts, 1)
        XCTAssertTrue(sessions.allSatisfy(\.disconnected))
    }

    #if canImport(Security)
    func testOfflinePAdESReleases4096BitTokenBeforeTimestamping() throws {
        let identity = try TestIdentity(keySize: 4096, signing: true)
        let token = try SimulatedIDPrime(identities: [identity], signaturePIN: true)
        let service = SigningService(tokenIssuers: [identity.certDER])
        service.experimentalTokens = true
        service.transportFactory = { _ in token }
        let selected = SigningService.CertificateSummary(der: identity.certDER, isIDPrime: true, usesSignaturePIN: true)
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let signed = try service.signPDF(pdf, pin: SimulatedIDPrime.pin, reader: token.readerName,
                                         expectedCertificate: selected) { step in
            if step == .timestamping { XCTAssertTrue(token.disconnected) }
        }
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertTrue(report.hasUnverifiedTimestamp)
        XCTAssertEqual(report.level, "PAdES-B-B")
        XCTAssertNil(report.timestampTime)
        XCTAssertNil(report.cmsTimestampTime)
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
        XCTAssertEqual(token.continuations, 2)
        XCTAssertEqual(tsa.requests.count, 1)
    }

    func testMultipleKeysSelectExactIdentityAndSkipExpiredOrEncryptionOnly() throws {
        let first = try TestIdentity(signing: true)
        let second = try TestIdentity(commonName: "SECOND", keySize: 3072, signing: true)
        let plain930 = try SimulatedIDPrime(identities: [second], profile: .md930)
        XCTAssertThrowsError(try card(plain930))
        XCTAssertEqual(plain930.pinAttempts, 0)
        let plus = try SimulatedIDPrime(identities: [second], profile: .md930Plus)
        XCTAssertEqual(try card(plus).identities.map(\.certificate), [second.certDER])
        let expired = try TestIdentity(expired: true, signing: true), encryption = try TestIdentity(encryption: true)
        XCTAssertThrowsError(try card(SimulatedIDPrime(identities: [.shared]))) // no KeyUsage
        let token = try SimulatedIDPrime(identities: [first, expired, encryption, second])
        token.files[5]![7] = 3 // key map is reversed, so the first row describes the last certificate
        let driver = try card(token)
        XCTAssertEqual(driver.identities.map(\.certificate), [first.certDER, second.certDER])
        XCTAssertEqual(driver.identities.map(\.usesSignaturePIN), [false, true])
        let info = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data("example".utf8))
        let signature = try driver.sign(info, certificate: second.certDER, askingPIN: { SimulatedIDPrime.pin })
        XCTAssertEqual(signature.count, 384)
        XCTAssertEqual(token.selectedKey, 0x58)
        XCTAssertEqual(token.pinReference, 0x83)
        XCTAssertEqual(token.continuations, 2)
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
    }
    #endif
}
