#if os(macOS) || os(Linux)
import XCTest
#if os(macOS)
import Security
#endif
@testable import MoldSignKit

final class SafeNetClientCardTests: XCTestCase {
    private struct Vector: Decodable {
        let certificate, digestInfo, signature: String
    }

    private final class Installation: SafeNetClientProvider {
        enum Failure: Error { case lost }
        let transport = SimulatedIDPrime(certificates: [])
        let der, info, validSignature: Data
        var visible: [Data]
        var tokenBinding: Int? = 1
        var enabled = true
        var eligible = true
        var failLogin = false
        var corrupt = false
        var scans = 0
        var submissions = 0
        static let password = String(repeating: "aB-", count: 4)

        init() throws {
            let file = VectorTests.repoRoot.appendingPathComponent("spec/vectors/idprime.json")
            let v = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            der = Data(hex: v.certificate)
            info = Data(hex: v.digestInfo)
            validSignature = Data(hex: v.signature)
            visible = [der]
            transport.atr = Data(hex: "3BD5180081313A7D8073C8211030")
        }

        func open(_ family: TokenFamily = .safeNetJava) throws -> SafeNetClientCard {
            try SafeNetClientCard(transport: transport, family: family, eligible: { _ in self.eligible },
                                  signingEnabled: { self.enabled }, provider: self, currentATR: { reader in
                XCTAssertEqual(reader, self.transport.readerName)
                XCTAssertTrue(self.transport.disconnected)
                return self.transport.atr
            })
        }

        func certificates(reader: String) throws -> [Data] {
            XCTAssertEqual(reader, transport.readerName)
            XCTAssertTrue(transport.disconnected)
            scans += 1
            return visible
        }

        func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data {
            XCTAssertEqual(reader, transport.readerName)
            XCTAssertTrue(transport.disconnected)
            XCTAssertEqual(digestInfo, info)
            XCTAssertEqual(certificate, der)
            XCTAssertTrue(pin == Self.password)
            submissions += 1
            if failLogin { throw Failure.lost }
            return corrupt ? Data(count: validSignature.count) : validSignature
        }
    }

    private let acs = Data(hex: "3BBE96000041052000A1B2C3D4E5F600009000")

    func testCryptoMateDiscoveryAndSigningRequireExactClientAndIssuer() throws {
        let fake = try Installation()
        XCTAssertThrowsError(try fake.open(.cryptoMate64))
        fake.transport.atr = acs
        XCTAssertThrowsError(try fake.open(.safeNetJava))
        XCTAssertEqual(fake.scans, 0)
        let reader = fake.transport.readerName
        func configured(issuers: [Data]) -> SigningService {
            let service = SigningService(tokenIssuers: issuers, clientFamily: .cryptoMate64,
                                         provider: fake, currentATR: { _ in fake.transport.atr })
            service.experimentalTokens = true
            service.cryptoMateClientEnabled = true
            service.readersWithCards = { [reader] }
            service.transportFactory = { _ in fake.transport }
            return service
        }
        XCTAssertThrowsError(try configured(issuers: []).readCertificate(reader: reader))
        let service = configured(issuers: [fake.der])
        let summary = try service.readCertificate(reader: reader)
        XCTAssertTrue(summary.isUSBToken && summary.isCryptoMateClient)
        XCTAssertFalse(summary.isSafeNetClient || summary.isIDPrime || summary.usesSignaturePIN)
        XCTAssertEqual(summary.der, fake.der)
        XCTAssertEqual(try service.tokenEntry(for: summary.sha1Hex, requestedDER: fake.der)?.certificate, summary)
        XCTAssertThrowsError(try service.tokenEntry(for: summary.sha1Hex, requestedDER: fake.der + Data([0])))
        let route = try SigningService.Route(expected: summary)
        let signature = try service.withCredential(reader: reader, route: route) { credential in
            try credential.withSignature(expectedDER: summary.der, expectedTokenBinding: summary.tokenBinding, askingPIN: { signaturePIN in
                XCTAssertFalse(signaturePIN)
                return Installation.password
            }) { _, sign in try sign(fake.info) }
        }
        XCTAssertEqual(signature, fake.validSignature)
        XCTAssertThrowsError(try service.withCredential(reader: reader, route: route) { credential in
            try credential.withSignature(expectedDER: summary.der, expectedTokenBinding: summary.tokenBinding, askingPIN: { _ in
                service.cryptoMateClientEnabled = false
                return Installation.password
            }) { _, sign in try sign(fake.info) }
        })
        XCTAssertFalse(service.cryptoMateClientEnabled)
        XCTAssertThrowsError(try service.tokenEntry(for: summary.sha1Hex, requestedDER: fake.der))
        XCTAssertEqual(fake.submissions, 1)
        XCTAssertEqual(fake.transport.calls, 0)
    }

    func testInstalledClientsRejectLegacyIDAloneBeforeConsent() throws {
        for family in [TokenFamily.cryptoMate64, .safeNetJava] {
            let fake = try Installation()
            if family == .cryptoMate64 { fake.transport.atr = acs }
            let credential = SigningCredential.installedClient(try fake.open(family))
            let summary = try XCTUnwrap(credential.certificates().first)
            XCTAssertEqual(summary.sha1Hex, SigningService.CertificateSummary(der: fake.der).sha1Hex)
            XCTAssertEqual(summary.sha256Hex, fake.der.sha256().hexString)
            for fingerprint in [nil, String(summary.sha256Hex.prefix(16)), String(repeating: "0", count: 64)] {
                XCTAssertThrowsError(try credential.withSignature(expectedSHA1: summary.sha1Hex,
                    expectedSHA256: fingerprint, expectedTokenBinding: credential.tokenBinding, askingPIN: { _ in
                        XCTFail("An incomplete selection reached the PIN prompt")
                        return ""
                    }) { _, sign in try sign(fake.info) }) { error in
                        guard case CardError.cardChanged = error else { return XCTFail("Unexpected rejection") }
                    }
            }
            XCTAssertEqual(fake.submissions, 0)
            let signature = try credential.withSignature(expectedSHA256: summary.sha256Hex.lowercased(),
                expectedTokenBinding: credential.tokenBinding, askingPIN: { _ in Installation.password }
            ) { _, sign in try sign(fake.info) }
            XCTAssertEqual(signature, fake.validSignature)
            XCTAssertEqual(fake.submissions, 1)
        }
    }

    func testReplacedClientWithIdenticalReaderATRAndCertificateCannotReceivePIN() throws {
        for family in [TokenFamily.cryptoMate64, .safeNetJava] {
            let fake = try Installation()
            if family == .cryptoMate64 { fake.transport.atr = acs }
            let reader = fake.transport.readerName
            let service = SigningService(tokenIssuers: [fake.der], clientFamily: family,
                                         provider: fake, currentATR: { _ in fake.transport.atr })
            service.experimentalTokens = true
            service.safeNetClientEnabled = true
            service.cryptoMateClientEnabled = true
            service.transportFactory = { _ in fake.transport }
            let original = try service.readCertificate(reader: reader)
            fake.tokenBinding = 2
            let replacement = try service.readCertificate(reader: reader)
            XCTAssertEqual(original.der, replacement.der)
            XCTAssertNotEqual(original.tokenBinding, replacement.tokenBinding)
            func changed(_ error: Error) {
                guard case CardError.cardChanged = error else { return XCTFail("Wrong failure for swapped client") }
            }
            XCTAssertThrowsError(try service.signPDF(Data(), askingPIN: {
                XCTFail("A replacement reached consent")
                return ""
            }, reader: reader, expectedCertificate: original)) { changed($0) }
            XCTAssertThrowsError(try service.signXAdES(files: [], format: .bes, pin: Installation.password,
                                                      reader: reader, expectedCertificate: original)) { changed($0) }
            // The CLI asks from a live credential. A swap inside the PIN prompt must also fail.
            let credential = SigningCredential.installedClient(try fake.open(family))
            XCTAssertThrowsError(try credential.withSignature(expectedSHA256: fake.der.sha256().hexString,
                                                               expectedTokenBinding: credential.tokenBinding,
                                                               expectedSignaturePIN: nil, askingPIN: { _ in
                fake.tokenBinding = 3
                return Installation.password
            }) { _, sign in try sign(fake.info) }) { changed($0) }
            XCTAssertEqual(fake.tokenBinding, 3)
            XCTAssertEqual(fake.submissions, 0)
            XCTAssertEqual(fake.transport.calls, 0)
        }
    }

    func testPKCS11DiscoveryRequiresBinding() throws {
        let fake = try Installation()
        fake.tokenBinding = nil
        #if os(macOS)
        XCTAssertNoThrow(try fake.open(.safeNetJava)) // CryptoTokenKit
        #else
        XCTAssertThrowsError(try fake.open(.safeNetJava))
        #endif
        fake.transport.atr = acs
        XCTAssertThrowsError(try fake.open(.cryptoMate64))
        XCTAssertEqual(fake.submissions, 0)
    }

    func testCryptoMateRechecksEvenMaskedATRBytesAndNeverRetries() throws {
        let fake = try Installation()
        fake.transport.atr = acs
        var replacement = acs
        replacement[10] ^= 1
        XCTAssertEqual(TokenRecognizer.family(atr: replacement), .cryptoMate64)
        XCTAssertThrowsError(try fake.open(.cryptoMate64).sign(fake.info, certificate: fake.der) {
            fake.transport.atr = replacement
            return Installation.password
        })
        XCTAssertEqual(fake.submissions, 0)
        for good in [" aB~", String(repeating: "!", count: 64)] {
            XCTAssertTrue(ExperimentalTokens.acceptsCryptoMatePIN(good))
        }
        for bad in ["", "abc", "abc\n", "abc\0", "abcdă", String(repeating: "a", count: 65)] {
            XCTAssertFalse(ExperimentalTokens.acceptsCryptoMatePIN(bad))
            XCTAssertThrowsError(try fake.open(.cryptoMate64).sign(fake.info, certificate: fake.der) { bad })
        }
        let sha1 = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data())
        XCTAssertThrowsError(try fake.open(.cryptoMate64).sign(sha1, certificate: fake.der) { XCTFail(); return "" })
        XCTAssertEqual(fake.submissions, 0)
        for lost in [false, true] {
            fake.failLogin = lost
            fake.corrupt = !lost
            let card = try fake.open(.cryptoMate64)
            XCTAssertThrowsError(try card.sign(fake.info, certificate: fake.der) { Installation.password }) { error in
                if lost { XCTAssertTrue(error.localizedDescription.contains("CryptoMate64 PIN outcome unknown")) }
            }
            XCTAssertThrowsError(try card.sign(fake.info, certificate: fake.der) { XCTFail(); return "" })
        }
        XCTAssertEqual(fake.submissions, 2)
        XCTAssertEqual(fake.transport.calls, 0)
    }

    func testClientTakesOverOnlyTheChosenReaderAndVerifiesOneSignature() throws {
        let fake = try Installation()
        let card = try fake.open()
        XCTAssertEqual(card.certificates, [fake.der])
        let signature = try card.sign(fake.info, certificate: fake.der) { Installation.password }
        XCTAssertEqual(signature, fake.validSignature)
        XCTAssertThrowsError(try card.sign(fake.info, certificate: fake.der) { XCTFail(); return "" })
        XCTAssertEqual(fake.submissions, 1)
        XCTAssertEqual(fake.scans, 2)
        XCTAssertEqual(fake.transport.calls, 0)
    }

    func testJavaTokenDoesNotReceiveEIDCommandsOrStartClientWithoutOptIn() throws {
        for enabled in [false, true] {
            let fake = try Installation()
            XCTAssertThrowsError(try ExperimentalTokens.refuseRecognizedToken(on: fake.transport, enabled: enabled))
            XCTAssertEqual(fake.transport.calls, 0)
            fake.enabled = enabled
            if enabled { fake.transport.atr = Data(hex: "3B7F00000080318065B0846160FB120FFD829000") }
            XCTAssertThrowsError(try fake.open())
            XCTAssertEqual(fake.scans, 0)
        }
    }

    func testUntrustedDuplicateAndOversizedIdentitiesFailClosed() throws {
        let fake = try Installation()
        for choices in [[], [fake.der, fake.der], [Data(count: 8193)], [Data([0x30])]] {
            fake.visible = choices
            XCTAssertThrowsError(try fake.open())
        }
        fake.visible = [fake.der]
        fake.eligible = false
        XCTAssertThrowsError(try fake.open())
        XCTAssertEqual(fake.submissions, 0)
    }

    func testUnsupportedDigestAndWrongCertificatePrecedeAnyPrompt() throws {
        let fake = try Installation()
        let sha1 = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data())
        for (info, der) in [(sha1, fake.der), (fake.info, fake.der + Data([0])), (fake.info + Data([0]), fake.der)] {
            XCTAssertThrowsError(try fake.open().sign(info, certificate: der) { XCTFail(); return "" })
        }
        XCTAssertEqual(fake.submissions, 0)
    }

    func testReaderSelectionAndOptInRecheckedAfterPrompt() throws {
        let mutations: [(Installation) -> Void] = [
            { $0.enabled = false }, { $0.transport.atr = nil },
            { $0.transport.atr = Data(hex: "3BD518008131FE7D8073C82110F4") },
            { $0.visible = [] }, { $0.visible.append($0.der) }
        ]
        for mutate in mutations {
            let fake = try Installation()
            XCTAssertThrowsError(try fake.open().sign(fake.info, certificate: fake.der) {
                mutate(fake)
                return Installation.password
            })
            XCTAssertEqual(fake.submissions, 0)
        }
    }

    func testInvalidPasswordNeverSubmittedAndNoRetryOnUncertainResultOrWrongSignature() throws {
        let fake = try Installation()
        for length in [4, 64] {
            XCTAssertTrue(ExperimentalTokens.acceptsSafeNetClientPIN(String(repeating: "!", count: length)))
        }
        for bad in ["", "abc", "abc\n", "abc\0", "abcdă", String(repeating: "a", count: 65)] {
            XCTAssertThrowsError(try fake.open().sign(fake.info, certificate: fake.der) { bad })
        }
        XCTAssertEqual(fake.submissions, 0)
        for fail in [false, true] {
            let card = try fake.open()
            fake.failLogin = fail
            fake.corrupt = !fail
            XCTAssertThrowsError(try card.sign(fake.info, certificate: fake.der) { Installation.password }) { error in
                if fail { XCTAssertTrue(error.localizedDescription.contains("SafeNet PIN outcome unknown")) }
            }
            XCTAssertThrowsError(try card.sign(fake.info, certificate: fake.der) { XCTFail(); return "" })
        }
        XCTAssertEqual(fake.submissions, 2)
    }
}

#if os(macOS)

/// Only synthetic metadata. These tests never enumerate system tokens, query the Keychain or authenticate.
final class SafeNetClientMacTests: XCTestCase {
    private typealias Token = MacSafeNetClient.Token
    private let id = "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-Token:example"
    private let reader = "Test reader A"

    func testOnlyTheJavaExtensionClassAndExactReaderMatch() throws {
        let device = Token(id: id, slot: reader)
        let unrelated = Token(id: "com.example.other:example", slot: "Test reader B")
        XCTAssertEqual(try MacSafeNetClient.tokenID(reader: reader, tokens: [unrelated, device]), id)
        for other in ["com.gemalto.Gemalto-Smart-Card-Token.PKCS11-IDP:example",
                      "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-CLC:example",
                      "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-Token-Lookalike:example",
                      "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-Token:", "other." + id] {
            XCTAssertThrowsError(try MacSafeNetClient.tokenID(reader: reader, tokens: [Token(id: other, slot: reader)]))
        }
        XCTAssertThrowsError(try MacSafeNetClient.tokenID(reader: reader, tokens: [])) {
            XCTAssertEqual($0 as? UnsupportedTokenError, UnsupportedTokenError(family: .safeNetJava))
        }
    }

    func testMissingSlotChangedReaderAndAmbiguousDevicesFailClosed() {
        let device = Token(id: id, slot: reader)
        for devices in [[Token(id: id, slot: nil)], [Token(id: id, slot: reader.lowercased())],
                        [Token(id: id, slot: reader + " 00 00")], [device, device],
                        [device, Token(id: id + "2", slot: "Test reader B")],
                        [device, Token(id: "com.example.other:example", slot: reader)]] {
            XCTAssertThrowsError(try MacSafeNetClient.tokenID(reader: reader, tokens: devices)) {
                guard case CardError.cardChanged = $0 else { return XCTFail("Expected a reader change") }
            }
        }
        XCTAssertThrowsError(try MacSafeNetClient.tokenID(reader: "", tokens: [Token(id: id, slot: "")]))
    }

    func testKeyMustBelongToTheExactTokenAndCertificate() throws {
        let label = Data(repeating: 1, count: 20)
        var attributes: [String: Any] = [
            kSecAttrTokenID as String: id,
            kSecAttrCanSign as String: true,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrApplicationLabel as String: label,
        ]
        func allowed(_ expected: Data?) throws -> Bool {
            try MacSafeNetClient.isSigningKey(attributes, tokenID: id, publicKeyLabel: expected)
        }
        XCTAssertTrue(try allowed(label))
        XCTAssertThrowsError(try allowed(nil))
        XCTAssertThrowsError(try allowed(Data(repeating: 2, count: 20)))
        attributes[kSecAttrCanSign as String] = false
        XCTAssertFalse(try allowed(label))
        attributes[kSecAttrCanSign as String] = true
        attributes[kSecAttrKeyType as String] = kSecAttrKeyTypeECSECPrimeRandom
        XCTAssertFalse(try allowed(label))
        attributes[kSecAttrKeyType as String] = kSecAttrKeyTypeRSA
        attributes[kSecAttrTokenID as String] = id + "2"
        XCTAssertThrowsError(try allowed(label))
        attributes[kSecAttrTokenID as String] = nil
        XCTAssertThrowsError(try allowed(label))
    }

    func testCertificateChoiceUsesFullBytesAndRejectsDuplicateKeyBindings() throws {
        var identities = MacSafeNetClient.Identities<Int>()
        let old = Data([1, 2]), renewed = Data([1, 2, 3])
        try identities.add(7, certificate: renewed)
        try identities.add(2, certificate: old)
        XCTAssertEqual(identities.certificates, [renewed, old])
        XCTAssertEqual(try identities.key(for: old), 2)
        XCTAssertEqual(try identities.key(for: renewed), 7)
        XCTAssertThrowsError(try identities.key(for: Data([1])))
        XCTAssertThrowsError(try identities.add(3, certificate: renewed))
        XCTAssertThrowsError(try identities.add(3, certificate: Data()))
    }
}
#endif
#endif
