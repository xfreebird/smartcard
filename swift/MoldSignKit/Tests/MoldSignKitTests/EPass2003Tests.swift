import XCTest
@testable import MoldSignKit

final class EPass2003Tests: XCTestCase {
    private struct Vectors: Decodable {
        struct Pair: Decodable { let command, reply: String }
        let host, initializeResponse, authenticate, syntheticPIN, digestInfo: String
        let select, challenge, external, mse, pso, pinChange: Pair
    }

    private func vectors(_ cipher: EPass2003Cipher = .aes128) throws -> Vectors {
        let name = cipher == .aes128 ? "epass2003" : "epass2003-tdea"
        let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/\(name).json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    func testIndependentWireVectorsAndResponseAuthentication() throws {
        try checkWireVectors(.aes128)
        try checkWireVectors(.tdea)
    }

    private func checkWireVectors(_ cipher: EPass2003Cipher) throws {
        let v = try vectors(cipher)
        let host = Data(hex: v.host)
        let response = Data(hex: v.initializeResponse)
        var invalid = response
        invalid[21] ^= 1
        XCTAssertThrowsError(try EPass2003Channel.handshake(host: host, response: invalid, cipher: cipher))
        let setup = try EPass2003Channel.handshake(host: host, response: response, cipher: cipher)
        XCTAssertEqual(setup.command, Data(hex: v.authenticate))
        var counter = Data(setup.command.suffix(8)) + Data(count: cipher.blockSize - 8)

        func check(_ pair: Vectors.Pair, _ header: String, _ input: Data, _ le: UInt16?, _ output: Data) throws {
            counter[cipher.blockSize - 1] += 1
            let command = try EPass2003Channel.wrap(header: Data(hex: header), data: input,
                                                   le: le, key: setup.key, counter: counter, cipher: cipher)
            XCTAssertEqual(command, Data(hex: pair.command))
            let reply = Data(hex: pair.reply)
            func unwrap(_ data: Data) throws -> Data {
                try EPass2003Channel.unwrap(data, key: setup.key, counter: counter, cipher: cipher)
            }
            XCTAssertEqual(try unwrap((Data([0]) + reply).dropFirst()), output)
            for offset in [0, reply.count - 3, reply.count - 1] {
                var tampered = reply
                tampered[offset] ^= 1
                XCTAssertThrowsError(try unwrap(tampered))
            }
            XCTAssertThrowsError(try unwrap(Data(reply.suffix(2))))
        }
        try check(v.select, "0CA40000", Data(hex: "2003"), 0,
                  Data(hex: "6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF"))
        let challenge = Data(hex: "0011223344556677")
        try check(v.challenge, "0C840000", Data(), 8, challenge)
        let answer = try EPass2003Crypto.answer(challenge: challenge, pin: v.syntheticPIN)
        try check(v.external, "0C820181", answer, nil, Data())
        try check(v.mse, "0C2241B8", Data(hex: "8001848102A020"), nil, Data())
        let block = try EPass2003Card.signatureBlock(Data(hex: v.digestInfo))
        try check(v.pso, "0C2A8086", block, 0, Data(UInt8.min...UInt8.max))
        try check(v.pinChange, "8CE50401", Data([0x77]) + EPass2003Crypto.pinHash("12345678"), nil, Data())
    }

    func testProfileSelectsTheCipherAndRejectsOtherReplies() {
        let aes = Data(hex: "80010181021234820100830200008401019000")
        let tdea = Data(hex: "8001008102123482010083020000840101850A001122334455667788998601008701019000")
        XCTAssertEqual(EPass2003Channel.cipher(profile: aes), .aes128)
        XCTAssertEqual(EPass2003Channel.cipher(profile: tdea), .tdea)
        for (profile, offsets) in [(aes, [0, 1, 2, 3, 7, 9, 16, 17]), (tdea, [0, 1, 2, 3, 7, 9, 16, 17, 18, 29, 31, 34, 35])] {
            for offset in offsets {
                var changed = profile
                changed[offset] ^= 1
                XCTAssertNil(EPass2003Channel.cipher(profile: changed), "byte \(offset)")
            }
            XCTAssertNil(EPass2003Channel.cipher(profile: Data(profile.dropLast(2))))
        }
        XCTAssertNil(EPass2003Channel.cipher(profile: Data()))
        XCTAssertNil(EPass2003Channel.cipher(profile: Data(hex: "6A88")))
    }

    func testLargeReadsAndSignatureUseConsistentAPDULengths() throws {
        for cipher in [EPass2003Cipher.aes128, .tdea] {
            let key = Data(UInt8(1)...UInt8(16))
            let counter = Data(count: cipher.blockSize)
            for le: UInt16 in [255, 256, 0x738] {
                let command = try EPass2003Channel.wrap(header: Data(hex: "0CB00000"), data: Data(),
                                                        le: le, key: key, counter: counter, cipher: cipher)
                if le == 255 {
                    XCTAssertEqual(command.count, 19)
                    XCTAssertEqual(command.prefix(5), Data(hex: "0CB000000D"))
                    XCTAssertEqual(command[5..<8], Data(hex: "9701FF"))
                    XCTAssertEqual(command.suffix(1), Data([255]))
                } else {
                    XCTAssertEqual(command.count, 23)
                    XCTAssertEqual(command.prefix(7), Data(hex: "0CB0000000000E"))
                    XCTAssertEqual(command[7..<11], Data([0x97, 2, UInt8(le >> 8), UInt8(truncatingIfNeeded: le)]))
                    XCTAssertEqual(command.suffix(2), Data([UInt8(le >> 8), UInt8(truncatingIfNeeded: le)]))
                }
            }
            let signature = try EPass2003Channel.wrap(header: Data(hex: "0C2A8086"), data: Data(count: 256),
                                                      le: 0, key: key, counter: counter, cipher: cipher)
            let length = Int(signature[5]) * 256 + Int(signature[6])
            XCTAssertEqual(signature[4], 0)
            XCTAssertEqual(signature.count, 7 + length + 2)
            XCTAssertEqual(signature.suffix(2), Data([0, 0]))
        }
    }

    func testRejectsUnsupportedLoginAndRawBlocks() throws {
        for pin in ["", "abc", String(repeating: "x", count: 17), "12\n34", "testé"] {
            XCTAssertThrowsError(try EPass2003Crypto.answer(challenge: Data(count: 8), pin: pin))
        }
        XCTAssertThrowsError(try EPass2003Crypto.answer(challenge: Data(count: 7), pin: "test"))
        for digest in [XAdESSigner.DigestAlgorithm.sha1, .sha256] {
            let info = digest.digestInfo(of: Data("synthetic".utf8))
            let block = try EPass2003Card.signatureBlock(info)
            XCTAssertEqual(block.count, 256)
            XCTAssertEqual(block.suffix(info.count), info)
            XCTAssertThrowsError(try EPass2003Card.signatureBlock(info + Data([0])))
            XCTAssertThrowsError(try EPass2003Card.signatureBlock(info.dropLast()))
        }
        for input in [Data(count: 256), Data(count: 51), Data(count: 35)] {
            XCTAssertThrowsError(try EPass2003Card.signatureBlock(input))
        }
    }

    #if os(macOS) || os(Linux)
    func testMissingReaderStopsBeforeHardwareAccess() {
        let service = SigningService()
        XCTAssertThrowsError(try service.ePass2003Certificate(reader: "")) { error in
            XCTAssertEqual((error as? UnsupportedTokenError)?.family, .ePass2003)
        }
    }
    #endif

    #if canImport(Security)
    private var expected: String { TestIdentity.shared.certDER.sha256().hexString }
    private var certificate: Data { TestIdentity.shared.certDER }

    /// Only this test service trusts the simulated identity. One connection per request.
    private func service(for token: SimulatedEPass2003, issuers: [Data]? = nil) -> SigningService {
        let service = SigningService(tokenIssuers: issuers ?? [certificate])
        service.experimentalTokens = true
        service.readersWithCards = { [token.readerName] }
        var opened = false
        service.transportFactory = { reader in
            XCTAssertFalse(opened, "The token must never be reconnected to retry a failed operation")
            opened = true
            XCTAssertEqual(reader, token.readerName)
            return token
        }
        return service
    }

    func testNativeDiscoveryNeedsNoExperimentalOptInAndRequiresThePinnedIssuer() throws {
        let disabled = try SimulatedEPass2003()
        let off = service(for: disabled)
        off.experimentalTokens = false
        XCTAssertEqual(off.listCards().map(\.certificate.der), [certificate])
        XCTAssertFalse(disabled.readOffsets.isEmpty)
        XCTAssertEqual(disabled.pinAttempts, 0)

        let untrusted = try SimulatedEPass2003()
        let standard = SigningService()
        standard.experimentalTokens = true
        standard.transportFactory = { _ in untrusted }
        standard.readersWithCards = { [untrusted.readerName] }
        XCTAssertThrowsError(try standard.readCertificate(reader: untrusted.readerName))
        XCTAssertFalse(untrusted.readOffsets.isEmpty)
        XCTAssertEqual(untrusted.pinAttempts, 0)
        XCTAssertTrue(untrusted.disconnected)
    }

    func testDiscoverySeparatesSupportedTokenLegacyTokenAndEID() throws {
        let token = try SimulatedEPass2003()
        let legacy = try SimulatedEPass2003()
        legacy.atr = Data(hex: "3B9F958131FE9F006646530501001171DF00000000005A")
        let eidState = SimulatedCardState()
        let eid = try TestIdentity(commonName: "TEST EID")
        let service = SigningService(tokenIssuers: [certificate])
        service.experimentalTokens = true
        service.readersWithCards = { [token.readerName, "Legacy", "eID"] }
        service.transportFactory = { reader in
            if reader == token.readerName { return token }
            if reader == "Legacy" { return legacy }
            guard reader == "eID" else { throw CardError.noReader }
            return SimulatedCosmoXCard(state: eidState, identity: eid)
        }
        let entries = service.listCards()
        XCTAssertEqual(entries.map(\.reader), [token.readerName, "eID"])
        XCTAssertEqual(entries.map(\.certificate.isEPass2003), [true, false])
        XCTAssertEqual(entries.map(\.certificate.der), [certificate, eid.certDER])
        XCTAssertEqual(service.reader(forCertificateSHA1: certificate.sha1().hexString), token.readerName)
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertEqual(legacy.calls, 0)
        XCTAssertEqual(eidState.verifyAttempts, 0)
        XCTAssertTrue(token.disconnected && legacy.disconnected)
    }

    func testTwoSigningKeysOnOneReaderRequireExplicitSelection() throws {
        let second = try TestIdentity(commonName: "TEST REÎNNOIT")
        let identities = [TestIdentity.shared, second]
        let issuers = identities.map(\.certDER)
        let service = SigningService(tokenIssuers: issuers)
        service.experimentalTokens = true
        let reader = "Simulated ePass2003"
        service.readersWithCards = { [reader] }
        var connections: [SimulatedEPass2003] = []
        service.transportFactory = { selectedReader in
            XCTAssertEqual(selectedReader, reader)
            let token = try SimulatedEPass2003(identities: identities, includeMap: true) { fixture in
                fixture.reverseDirectory = connections.count.isMultiple(of: 2)
                fixture.swapCertificateFiles()
            }
            connections.append(token)
            return token
        }
        XCTAssertThrowsError(try service.readCertificate(reader: reader))
        let summaries = try service.readCertificates(reader: reader)
        XCTAssertEqual(Set(summaries.map(\.der)), Set(issuers))
        XCTAssertTrue(summaries.allSatisfy(\.isEPass2003))
        let entries = service.listCards()
        XCTAssertEqual(entries.map(\.reader), [reader, reader])
        XCTAssertEqual(Set(entries.map(\.certificate.der)), Set(issuers))
        let discoveries = connections.count
        for summary in summaries {
            XCTAssertEqual(service.reader(forCertificateSHA1: summary.sha1Hex), reader)
            let entry = try service.tokenEntry(for: summary.sha1Hex, requestedDER: summary.der)
            XCTAssertEqual(entry?.certificate.der, summary.der)
            XCTAssertEqual(entry?.reader, reader)
            let otherDER = summary.der == certificate ? second.certDER : certificate
            XCTAssertThrowsError(try service.tokenEntry(for: summary.sha1Hex, requestedDER: otherDER))
            XCTAssertThrowsError(try service.tokenEntry(for: summary.sha1Hex, requestedDER: nil))
        }
        XCTAssertEqual(connections.count, discoveries, "Cache both identities from the same reader")
        XCTAssertTrue(connections.allSatisfy { $0.pinAttempts == 0 && $0.disconnected })

        let info = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data("two keys".utf8))
        let pin = try vectors().syntheticPIN
        for (der, handle) in [(second.certDER, UInt16(0xA040)), (certificate, UInt16(0xA020))] {
            let signature = try service.signDigestInfo(info, pin: pin, reader: reader,
                                                       expectedCertificateDER: der, expectedEPass2003: true)
            let token = try XCTUnwrap(connections.last)
            XCTAssertEqual(token.selectedHandle, handle)
            XCTAssertEqual(token.pinAttempts, 1)
            XCTAssertEqual(token.signatures, 1)
            XCTAssertTrue(PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: der))
        }
    }

    func testRenewalShowsOnlyCurrentCertificateAndSignsWithItsKey() throws {
        let expired = try TestIdentity(expired: true)
        let identities = [expired, TestIdentity.shared]
        let issuers = identities.map(\.certDER)
        let discovery = try SimulatedEPass2003(identities: identities)
        let summaries = try service(for: discovery, issuers: issuers).readCertificates(reader: discovery.readerName)
        XCTAssertEqual(summaries.map(\.der), [certificate])
        XCTAssertEqual(discovery.pinAttempts, 0)

        let signing = try SimulatedEPass2003(identities: identities, includeMap: true)
        let selected = try XCTUnwrap(summaries.first)
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let requested = try Fixtures.data("unsigned.pdf")
        let signed = try service(for: signing, issuers: issuers).signPDF(
            requested, pin: vectors().syntheticPIN, reader: signing.readerName, expectedCertificate: selected)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertEqual(signing.selectedHandle, 0xA040)
        XCTAssertEqual(signing.pinAttempts, 1)
        XCTAssertEqual(tsa.requests.count, 1)

        let stale = try SimulatedEPass2003(identities: identities)
        let old = SigningService.CertificateSummary(der: expired.certDER, isEPass2003: true)
        XCTAssertThrowsError(try service(for: stale, issuers: issuers).signPDF(requested, askingPIN: {
            XCTFail("An expired selection must not select the renewed key")
            return ""
        }, reader: stale.readerName, expectedCertificate: old))
        XCTAssertEqual(stale.pinAttempts, 0)
        XCTAssertNil(stale.selectedHandle)
        XCTAssertEqual(tsa.requests.count, 1)
    }

    func testAmbiguousOrConflictingKeySelectionsStopBeforePIN() throws {
        let second = try TestIdentity(commonName: "SECOND HOLDER")
        let issuers = [certificate, second.certDER]
        let duplicate = try SimulatedEPass2003(identities: [.shared, second], includeMap: true) { files in
            files.files[0x24A1] = files.files[0x24A0]
        }
        let conflict = try SimulatedEPass2003(identities: [.shared, second])
        let pdf = try Fixtures.data("unsigned.pdf")
        for token in [duplicate, conflict] {
            XCTAssertThrowsError(try service(for: token, issuers: issuers).signPDF(pdf, askingPIN: {
                XCTFail("An ambiguous identity must never cause a PIN prompt")
                return ""
            }, reader: token.readerName, expectedCertificate: selectedToken,
               expectedCertificateSHA256: token === conflict ? second.certDER.sha256().hexString : expected))
            XCTAssertEqual(token.pinAttempts, 0)
            XCTAssertNil(token.selectedHandle)
            XCTAssertTrue(token.disconnected)
        }
    }

    func testTokenNeverEntersTheEIDOnlyPath() throws {
        let token = try SimulatedEPass2003()
        XCTAssertThrowsError(try service(for: token).withCard(reader: token.readerName) { _ in
            XCTFail("An ePass2003 cannot be opened as a CosmoX card")
        })
        XCTAssertEqual(token.calls, 0)
        XCTAssertTrue(token.disconnected)
    }

    private var selectedToken: SigningService.CertificateSummary {
        .init(der: certificate, isEPass2003: true)
    }

    func testServiceRefusesWrongProfileBeforeAnyPINCommand() throws {
        let pdf = try Fixtures.data("unsigned.pdf")
        for selected in [nil, SigningService.CertificateSummary(der: certificate)] {
            let token = try SimulatedEPass2003()
            let service = service(for: token)
            service.experimentalTokens = selected?.isEPass2003 != true
            XCTAssertThrowsError(try service.signPDF(pdf, askingPIN: {
                XCTFail("No PIN request for a mismatched or disabled profile")
                return ""
            }, reader: token.readerName, expectedCertificateSHA1: certificate.sha1().hexString,
               expectedCertificate: selected))
            XCTAssertEqual(token.calls, 0)
        }
        let token = try SimulatedEPass2003()
        token.atr = nil
        XCTAssertThrowsError(try service(for: token).signPDF(pdf, pin: "", reader: token.readerName,
                                                            expectedCertificate: selectedToken))
        XCTAssertEqual(token.calls, 0)
    }

    func testExperimentalSettingDoesNotDisableTheSupportedNativeProfile() throws {
        let token = try SimulatedEPass2003()
        let service = service(for: token)
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let output = try service.signPDF(pdf, askingPIN: {
            service.experimentalTokens = false
            return try self.vectors().syntheticPIN
        }, reader: token.readerName, expectedCertificate: selectedToken)
        XCTAssertFalse(output.isEmpty)
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
        XCTAssertTrue(token.disconnected)
    }

    func testStableNativeOptOutWhilePromptingStopsBeforeLogin() throws {
        let token = try SimulatedEPass2003(), service = service(for: token)
        XCTAssertThrowsError(try service.signPDF(Fixtures.data("unsigned.pdf"), askingPIN: {
            service.nativeTokensEnabled = false
            return try self.vectors().syntheticPIN
        }, reader: token.readerName, expectedCertificate: selectedToken)) {
            XCTAssertEqual($0 as? UnsupportedTokenError, .init(family: .ePass2003))
        }
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertTrue(token.disconnected)
    }

    func testServiceSignsPAdESWithTheSelectedToken() throws {
        let token = try SimulatedEPass2003()
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        var prompts = 0
        let signed = try service(for: token).signPDF(pdf, askingPIN: {
            prompts += 1
            XCTAssertEqual(token.readOffsets, [0, 0, 0x738, 0, 0])
            XCTAssertEqual(token.pinAttempts, 0)
            return try self.vectors().syntheticPIN
        }, reader: token.readerName, expectedCertificate: selectedToken, expectedCertificateSHA256: expected)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertTrue(report.hasUnverifiedTimestamp)
        XCTAssertEqual(report.level, "PAdES-B-B")
        XCTAssertNil(report.timestampTime)
        XCTAssertNil(report.cmsTimestampTime)
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
        XCTAssertEqual(tsa.requests.count, 1)
        XCTAssertTrue(token.disconnected)
    }

    func testServiceSignsXAdESAndPhoneDigestsWithBothAlgorithms() throws {
        let doc = try XCTUnwrap(Bundle.module.url(forResource: "unsigned", withExtension: "pdf", subdirectory: "Fixtures"))
        let pin = try vectors().syntheticPIN
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        for digest in [XAdESSigner.DigestAlgorithm.sha1, .sha256] {
            let token = try SimulatedEPass2003()
            let xml = try service(for: token).signXAdES(
                files: [doc], format: .t, type: .enveloping, digest: digest, pin: pin,
                reader: token.readerName, expectedCertificateSHA1: certificate.sha1().hexString, expectedCertificate: selectedToken)
            let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
            XCTAssertTrue(report.signatureValid && report.contentIntact)
            XCTAssertTrue(String(decoding: xml, as: UTF8.self).contains(digest.signatureURI))
            XCTAssertEqual(token.pinAttempts, 1)
            XCTAssertEqual(token.signatures, 1)
            XCTAssertTrue(token.disconnected)

            let phone = try SimulatedEPass2003()
            let info = digest.digestInfo(of: Data("paired computer".utf8))
            let signature = try service(for: phone).signDigestInfo(
                info, pin: pin, reader: phone.readerName, expectedCertificateDER: certificate, expectedEPass2003: true)
            XCTAssertTrue(PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: certificate))
            XCTAssertEqual(phone.pinAttempts, 1)
            XCTAssertEqual(phone.signatures, 1)
            XCTAssertTrue(phone.disconnected)
        }
        XCTAssertEqual(tsa.requests.count, 2)
    }

    func testServiceRequiresTheExactIdentityBeforePIN() throws {
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let cases: [(String?, String?)] = [
            (nil, nil), (certificate.sha1().hexString, String(repeating: "0", count: 64)),
            (String(repeating: "0", count: 40), expected),
        ]
        for (sha1, sha256) in cases {
            let token = try SimulatedEPass2003()
            XCTAssertThrowsError(try service(for: token).signPDF(pdf, askingPIN: {
                XCTFail("PIN requested without a matching identity")
                return ""
            }, reader: token.readerName, expectedCertificateSHA1: sha1, expectedCertificate: sha256 == nil ? nil : selectedToken,
               expectedCertificateSHA256: sha256))
            XCTAssertEqual(token.pinAttempts, 0)
            XCTAssertEqual(token.signatures, 0)
        }
        let xmlToken = try SimulatedEPass2003()
        let doc = try XCTUnwrap(Bundle.module.url(forResource: "unsigned", withExtension: "pdf", subdirectory: "Fixtures"))
        XCTAssertThrowsError(try service(for: xmlToken).signXAdES(
            files: [doc], format: .bes, pin: vectors().syntheticPIN, reader: xmlToken.readerName,
            expectedCertificateSHA1: String(repeating: "0", count: 40), expectedCertificate: selectedToken))
        XCTAssertEqual(xmlToken.pinAttempts, 0)
        let phone = try SimulatedEPass2003()
        let info = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: pdf)
        XCTAssertThrowsError(try service(for: phone).signDigestInfo(
            info, pin: vectors().syntheticPIN, reader: phone.readerName, expectedCertificateDER: certificate + Data([0]), expectedEPass2003: true)) {
            guard case CardError.cardChanged = $0 else { return XCTFail("Expected a certificate mismatch") }
        }
        XCTAssertEqual(phone.pinAttempts, 0)
        XCTAssertTrue(tsa.requests.isEmpty)
    }

    func testServiceStopsAfterOneAttemptOnRejectedOrUnconfirmedPIN() throws {
        let info = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data("test".utf8))
        let pin = try vectors().syntheticPIN
        for scenario in ["wrong", "uncounted", "blocked", "lost", "invalidMAC"] {
            let token = try SimulatedEPass2003()
            token.blockedPIN = scenario == "blocked"
            token.losePINResponse = scenario == "lost"
            token.tamperPINResponse = scenario == "invalidMAC"
            if scenario == "uncounted" { token.wrongPINStatus = 0x6300 }
            XCTAssertThrowsError(try service(for: token).signDigestInfo(info,
                pin: ["wrong", "uncounted"].contains(scenario) ? "wrong" : pin, reader: token.readerName, expectedCertificateDER: certificate, expectedEPass2003: true)) {
                switch (scenario, $0) {
                case ("wrong", CardError.wrongPIN(2)), ("blocked", CardError.pinBlocked): break
                case ("uncounted", let error):
                    guard case CardError.wrongPIN(nil) = error else { return XCTFail("Expected a wrong PIN without a count") }
                    XCTAssertEqual(DiagnosticLog.code(for: error), "card.wrong-pin.unknown")
                    XCTAssertEqual(error.localizedDescription, "Signing failed: Wrong PIN")
                case ("lost", CardError.signFailed(let message)), ("invalidMAC", CardError.signFailed(let message)):
                    XCTAssertTrue(message.contains("unknown"))
                default: XCTFail("Unexpected error for " + scenario)
                }
            }
            XCTAssertEqual(token.pinAttempts, 1)
            XCTAssertEqual(token.signatures, 0)
            XCTAssertEqual(token.powerCycles, 0)
            XCTAssertTrue(token.disconnected)
        }
    }

    #endif

    private func pinLimitCertificate() throws -> Data {
        try Data(contentsOf: VectorTests.repoRoot.appendingPathComponent("spec/vectors/encryption/test-signing-only.der"))
    }

    func testUserPINLimitNeverClaimsRemainingOrContinuesToSigning() throws {
        let cert = try pinLimitCertificate()
        for (other, cipher) in [(UInt8(0), EPass2003Cipher.aes128), (1, .aes128), (255, .aes128), (1, .tdea)] {
            let token = try SimulatedEPass2003(certificates: [cert], cipher: cipher) { $0.files[0x9F00] = Data([7, other]) }
            token.isLocalReader = true
            let card = try EPass2003Card(transport: token, eligible: { $0 == cert }, signingEnabled: { true })
            let status = try card.readUserPINLimit(reader: token.readerName, certificate: cert)
            XCTAssertEqual(status, TokenPINRetries(maximum: 7))
            XCTAssertFalse(status.hasExactRemaining)
            XCTAssertTrue(token.disconnected)
            let calls = token.calls
            XCTAssertThrowsError(try card.readUserPINLimit(reader: token.readerName, certificate: cert))
            XCTAssertThrowsError(try card.sign(Data(), certificate: cert, askingPIN: { XCTFail(); return "" }))
            XCTAssertEqual(token.calls, calls)
            XCTAssertEqual(token.pinAttempts, 0)
            XCTAssertEqual(token.signatures, 0)
        }
    }

    func testUserPINLimitRejectsMismatchedTargetBeforeReading() throws {
        let cert = try pinLimitCertificate()
        for mismatch in ["reader", "remote", "certificate", "changed-atr", "disabled"] {
            let token = try SimulatedEPass2003(certificates: [cert]) {
                $0.files[0x9F00] = Data([7, 1])
            }
            token.isLocalReader = mismatch != "remote"
            let card = try EPass2003Card(transport: token, eligible: { _ in true }, signingEnabled: { mismatch != "disabled" })
            if mismatch == "changed-atr" { token.atr = Data([0x3B, 0]) }
            let calls = token.calls
            XCTAssertThrowsError(try card.readUserPINLimit(reader: mismatch == "reader" ? "other" : token.readerName,
                certificate: mismatch == "certificate" ? Data() : cert))
            XCTAssertEqual(token.calls, calls)
            XCTAssertEqual(token.pinAttempts, 0)
            XCTAssertTrue(token.disconnected)
        }
    }

    func testUserPINLimitFailsClosedForUnusableMetadata() throws {
        let cert = try pinLimitCertificate()
        for file in [nil, Data([5]), Data([0, 9]), Data([16, 9]), Data([5, 9, 0])] {
            let token = try SimulatedEPass2003(certificates: [cert]) { $0.files[0x9F00] = file }
            token.isLocalReader = true
            let card = try EPass2003Card(transport: token, eligible: { $0 == cert }, signingEnabled: { true })
            XCTAssertThrowsError(try card.readUserPINLimit(reader: token.readerName, certificate: cert))
            XCTAssertTrue(token.disconnected)
            XCTAssertEqual(token.pinAttempts, 0)
            XCTAssertEqual(token.powerCycles, 0)
        }
    }

    #if canImport(Security)
    func testReadsCertificateWithoutLoginAndSignsOnePDF() throws {
        let token = try SimulatedEPass2003()
        let card = try EPass2003Card(transport: token)
        XCTAssertEqual(card.identities.map(\.certificate), [TestIdentity.shared.certDER])
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertEqual(token.readOffsets, [0, 0, 0x738, 0, 0])
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let signed = try card.signPDF(pdf, expectedSHA256: expected) { try self.vectors().syntheticPIN }
        XCTAssertEqual(signed.prefix(pdf.count), pdf)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertTrue(report.hasUnverifiedTimestamp)
        XCTAssertEqual(report.level, "PAdES-B-B")
        XCTAssertNil(report.timestampTime)
        XCTAssertNil(report.cmsTimestampTime)
        XCTAssertFalse(report.chainTrusted, "The simulated signing identity is self-signed")
        XCTAssertEqual(tsa.requests.count, 1)
        var tampered = signed
        tampered[15] ^= 1
        XCTAssertFalse(try XCTUnwrap(Validator.validatePDF(tampered).first).contentIntact)
        XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: expected) { XCTFail(); return "" })
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
        XCTAssertTrue(token.disconnected)
        XCTAssertEqual(token.powerCycles, 0)
    }

    func testTDEAProfileReadsWithoutLoginAndSignsOnePDF() throws {
        let discovery = try SimulatedEPass2003(cipher: .tdea)
        let summary = try service(for: discovery).readCertificate(reader: discovery.readerName)
        XCTAssertEqual(summary.der, certificate)
        XCTAssertTrue(summary.isEPass2003)
        XCTAssertEqual(discovery.pinAttempts, 0)

        let token = try SimulatedEPass2003(cipher: .tdea)
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let signed = try service(for: token).signPDF(
            Fixtures.data("unsigned.pdf"), pin: vectors(.tdea).syntheticPIN, reader: token.readerName,
            expectedCertificate: summary)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
        XCTAssertTrue(token.disconnected)

        let wrong = try SimulatedEPass2003(cipher: .tdea)
        let info = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data("test".utf8))
        XCTAssertThrowsError(try service(for: wrong).signDigestInfo(info, pin: "wrong", reader: wrong.readerName,
                                                                    expectedCertificateDER: certificate, expectedEPass2003: true)) {
            guard case CardError.wrongPIN(2) = $0 else { return XCTFail("Expected one rejected attempt") }
        }
        XCTAssertEqual(wrong.pinAttempts, 1)
        XCTAssertEqual(wrong.signatures, 0)
    }

    func testTDEAProfileStopsOnMismatchedModelOrInvalidMAC() throws {
        for (cipher, atr) in [(EPass2003Cipher.tdea, EPass2003Channel.atr), (.aes128, EPass2003Channel.tdeaATR)] {
            let mismatched = try SimulatedEPass2003(cipher: cipher)
            mismatched.atr = atr
            XCTAssertThrowsError(try EPass2003Card(transport: mismatched))
            XCTAssertEqual(mismatched.calls, 1, "Stop before the handshake")
        }
        let token = try SimulatedEPass2003(cipher: .tdea)
        token.tamperMAC = true
        XCTAssertThrowsError(try EPass2003Card(transport: token)) { error in
            guard case CardError.macVerificationFailed = error else { return XCTFail() }
        }
        XCTAssertEqual(token.calls, 4)
        XCTAssertEqual(token.pinAttempts, 0)
    }

    func testOtherCOSAndInvalidSecureMessageStopBeforeLogin() throws {
        let token = try SimulatedEPass2003()
        token.atr = Data(hex: "3B9F958131FE9F006646530501001171DF00000000005A")
        XCTAssertThrowsError(try EPass2003Card(transport: token))
        XCTAssertEqual(token.calls, 0)
        token.atr = EPass2003Channel.atr
        token.tamperMAC = true
        XCTAssertThrowsError(try EPass2003Card(transport: token)) { error in
            guard case CardError.macVerificationFailed = error else { return XCTFail() }
        }
        XCTAssertEqual(token.calls, 4)
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertEqual(token.powerCycles, 0)
    }

    func testCertificatePDFAndCancellationBeforeLogin() throws {
        let token = try SimulatedEPass2003()
        let card = try EPass2003Card(transport: token)
        let pdf = try Fixtures.data("unsigned.pdf")
        let count = token.calls
        XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: String(repeating: "0", count: 64)) {
            XCTFail(); return ""
        }) { error in
            guard case CardError.cardChanged = error else { return XCTFail() }
        }
        XCTAssertThrowsError(try card.signPDF(Data(), expectedSHA256: expected) { XCTFail(); return "" })
        XCTAssertEqual(token.calls, count)
        let other = try SimulatedEPass2003()
        let cancelled = try EPass2003Card(transport: other)
        XCTAssertThrowsError(try cancelled.signPDF(pdf, expectedSHA256: expected) { throw CancellationError() })
        XCTAssertEqual(other.calls, count)
    }

    func testNoRetryOrTimestampAfterLoginFailureOrBadSignature() throws {
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let pin = try vectors().syntheticPIN
        for scenario in ["wrong", "lost", "signature"] {
            let token = try SimulatedEPass2003()
            token.losePINResponse = scenario == "lost"
            token.incorrectSignature = scenario == "signature"
            let card = try EPass2003Card(transport: token)
            XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: expected) {
                scenario == "wrong" ? "not-the-test-pin" : pin
            }) { error in
                switch (scenario, error) {
                case ("wrong", CardError.wrongPIN(2)): break
                case ("lost", CardError.signFailed(let reason)): XCTAssertTrue(reason.contains("unknown"))
                case ("signature", CardError.signFailed(let reason)): XCTAssertTrue(reason.contains("did not verify"))
                default: XCTFail("Unexpected failure for " + scenario)
                }
            }
            XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: expected) { XCTFail(); return pin })
            XCTAssertEqual(token.pinAttempts, 1)
            XCTAssertEqual(token.signatures, scenario == "signature" ? 1 : 0)
            XCTAssertTrue(token.disconnected)
            XCTAssertEqual(token.powerCycles, 0)
        }
        XCTAssertTrue(tsa.requests.isEmpty)
    }
    #endif
}

#if canImport(Security)
private extension EPass2003Card {
    convenience init(transport: SimulatedEPass2003) throws {
        try self.init(transport: transport, eligible: { $0 == TestIdentity.shared.certDER }, signingEnabled: { true })
    }

    func signPDF(_ pdf: Data, expectedSHA256: String, askingPIN: () throws -> String) throws -> Data {
        try SigningCredential.ePass2003(self).withSignature(expectedSHA256: expectedSHA256,
                                                           askingPIN: { _ in try askingPIN() }) { cert, sign in
            try PAdESSigner().signPDF(pdf, certDER: cert, signBlock: sign)
        }
    }
}
#endif
