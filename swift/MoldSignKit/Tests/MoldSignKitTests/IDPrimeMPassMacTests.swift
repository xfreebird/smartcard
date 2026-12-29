#if os(macOS)
import CryptoTokenKit
import Security
import XCTest
@testable import MoldSignKit

/// Every system boundary is replaced. No CTK enumeration, Keychain query, PIN or provider call.
final class IDPrimeMPassMacTests: XCTestCase {
    private typealias Token = MacSafeNetClient.Token
    private let reader = "Fixture reader"
    private let id = "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-IDP:fixture"
    private let der = Data([1, 2, 3])
    private let pin = "12345678" // Fictional fixture, never a real credential.
    private var info: Data { XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("fixture".utf8)) }

    private final class Fixture {
        enum Failure: Error { case lost }
        var backendFailure: NSError?
        var tokens: [Token]
        var tokenReads = 0, opens = 0, checks = 0, credentials = 0, signs = 0, closes = 0
        var events = [String]()
        var authorized = true, credentialAccepted = true, failSign = false, emptySign = false
        var wrongToken: String?, wrongCertificate: Data?
        var tokenAtRead: ((Int) -> [Token])?
        var supportAtCheck: ((Int) -> Bool)?
        var afterCredential: (() -> Void)?, afterSign: (() -> Void)?
        var signedDigest: Data?
        let returned = Data([7, 8, 9])

        init(id: String, reader: String) { tokens = [Token(id: id, slot: reader)] }
        func provider() -> MacIDPrimeMPassProvider {
            .init(backend: .init(tokens: {
                self.tokenReads += 1; self.events.append("tokens")
                return self.tokenAtRead?(self.tokenReads) ?? self.tokens
            }, open: { tokenID, certificate in
                self.opens += 1; self.events.append("open")
                return .init(tokenID: self.wrongToken ?? tokenID, certificate: self.wrongCertificate ?? certificate,
                    supportsSHA1: {
                        self.checks += 1; self.events.append("supports")
                        return self.supportAtCheck?(self.checks) ?? true
                    }, setCredential: { bytes in
                        self.credentials += 1; self.events.append("credential")
                        XCTAssertTrue(bytes == Data("12345678".utf8), "Only the fictional fixture credential is accepted")
                        self.afterCredential?()
                        return self.credentialAccepted
                    }, createSignature: { digest in
                        self.signs += 1; self.events.append("sign"); self.signedDigest = digest
                        self.afterSign?()
                        if let error = self.backendFailure { throw error }
                        if self.failSign { throw Failure.lost }
                        return self.emptySign ? nil : self.returned
                    }, cleanup: { self.closes += 1; self.events.append("close") })
            }))
        }
        func reset() {
            tokenReads = 0; opens = 0; checks = 0; credentials = 0; signs = 0; closes = 0
            events = []; signedDigest = nil
        }
    }

    func testOnlyIDPrimeClassAndByteExactReaderAreAdmitted() throws {
        let device = Token(id: id, slot: reader)
        XCTAssertEqual(try MacIDPrimeMPassProvider.tokenID(reader: reader, tokens: [device]), id)
        // Another reader never substitutes for the selected reader.
        XCTAssertEqual(try MacIDPrimeMPassProvider.tokenID(reader: reader, tokens:
            [device, Token(id: id + "2", slot: "Other reader")]), id)
        for other in ["com.gemalto.Gemalto-Smart-Card-Token.PKCS11-Token:fixture",
                      "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-CLC:fixture",
                      "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-IDP-Lookalike:fixture",
                      "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-IDP:", "other." + id] {
            XCTAssertThrowsError(try MacIDPrimeMPassProvider.tokenID(reader: reader, tokens: [Token(id: other, slot: reader)]))
        }
        for tokens in [[], [Token(id: id, slot: nil)], [Token(id: id, slot: reader.lowercased())],
                       [device, device], [device, Token(id: "other:fixture", slot: reader)]] {
            XCTAssertThrowsError(try MacIDPrimeMPassProvider.tokenID(reader: reader, tokens: tokens))
        }
        XCTAssertThrowsError(try MacIDPrimeMPassProvider.tokenID(reader: " ", tokens: []))
        XCTAssertThrowsError(try MacIDPrimeMPassProvider.tokenID(reader: reader, tokens: [Token(id: id + "\0", slot: reader)]))
        XCTAssertThrowsError(try MacSafeNetClient.tokenID(reader: reader, tokens: [device]), "Java must remain separate")
    }

    func testBindingChecksExactIdentityAndAlgorithmWithoutSupplyingCredentials() throws {
        let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
        let bound = try provider.binding(reader: reader, certificate: der)
        XCTAssertFalse(bound.isEmpty)
        XCTAssertEqual(bound, try provider.binding(reader: reader, certificate: der))
        XCTAssertNotEqual(bound, try provider.binding(reader: reader, certificate: der + Data([4])))
        XCTAssertEqual(fixture.checks, 3)
        XCTAssertEqual(fixture.credentials, 0); XCTAssertEqual(fixture.signs, 0); XCTAssertEqual(fixture.closes, 3)
    }

    func testIDPrimeKeyRequiresHardwareTokenAndExactCertificatePublicKeyLabel() throws {
        let label = Data(repeating: 1, count: 20)
        var attributes: [String: Any] = [kSecAttrTokenID as String: id,
            kSecAttrCanSign as String: true, kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrApplicationLabel as String: label]
        XCTAssertTrue(try MacSafeNetClient.isSigningKey(attributes, tokenID: id, publicKeyLabel: label))
        XCTAssertThrowsError(try MacSafeNetClient.isSigningKey(attributes, tokenID: id, publicKeyLabel: Data(repeating: 2, count: 20)))
        attributes[kSecAttrTokenID as String] = nil // A software key cannot stand in for the token.
        XCTAssertThrowsError(try MacSafeNetClient.isSigningKey(attributes, tokenID: id, publicKeyLabel: label))
    }

    func testTokenChangeDuringPreconsentBindingFailsAndCleansContext() {
        let fixture = Fixture(id: id, reader: reader)
        fixture.tokenAtRead = { read in [Token(id: read >= 2 ? self.id + "changed" : self.id, slot: self.reader)] }
        XCTAssertThrowsError(try fixture.provider().binding(reader: reader, certificate: der))
        XCTAssertEqual(fixture.credentials, 0); XCTAssertEqual(fixture.signs, 0); XCTAssertEqual(fixture.closes, 1)
    }

    func testBindingRejectsUnsupportedAlgorithmWrongDEROrWrongToken() {
        for failure in 0..<3 {
            let fixture = Fixture(id: id, reader: reader)
            if failure == 0 { fixture.supportAtCheck = { _ in false } }
            if failure == 1 { fixture.wrongCertificate = Data([9]) }
            if failure == 2 { fixture.wrongToken = id + "changed" }
            XCTAssertThrowsError(try fixture.provider().binding(reader: reader, certificate: der))
            XCTAssertEqual(fixture.credentials, 0); XCTAssertEqual(fixture.signs, 0); XCTAssertEqual(fixture.closes, 1)
        }
    }

    func testCanonicalSHA1UsesOneCredentialAndOneSigningCallWithRechecks() throws {
        let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
        let bound = try provider.binding(reader: reader, certificate: der)
        fixture.reset()
        let result = try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader, binding: bound,
                                       stillAuthorized: { fixture.authorized })
        XCTAssertEqual(result, fixture.returned)
        XCTAssertEqual(fixture.signedDigest, PhoneSignerDigestPolicy.digest(of: info))
        XCTAssertEqual(fixture.credentials, 1); XCTAssertEqual(fixture.signs, 1); XCTAssertEqual(fixture.closes, 1)
        XCTAssertEqual(fixture.checks, 2)
        let credential = try XCTUnwrap(fixture.events.firstIndex(of: "credential"))
        let sign = try XCTUnwrap(fixture.events.firstIndex(of: "sign"))
        XCTAssertTrue(fixture.events[..<credential].contains("supports"))
        XCTAssertTrue(fixture.events[(credential + 1)..<sign].contains("supports"))
        XCTAssertTrue(fixture.events[(credential + 1)..<sign].contains("tokens"))
    }

    func testOtherAlgorithmsAndNoncanonicalInputStopBeforeAnySystemBoundary() {
        var damaged = info; damaged[0] ^= 1
        for value in [Data(), Data(repeating: 0, count: 20), info.dropLast(), info + Data([0]), damaged,
                      XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data())] {
            let fixture = Fixture(id: id, reader: reader)
            XCTAssertThrowsError(try fixture.provider().sign(digestInfo: Data(value), certificate: der, pin: pin,
                reader: reader, binding: Data([1]), stillAuthorized: { true }))
            XCTAssertEqual(fixture.tokenReads, 0); XCTAssertEqual(fixture.opens, 0)
            XCTAssertEqual(fixture.credentials, 0); XCTAssertEqual(fixture.signs, 0)
        }
    }

    func testChangedBindingStopsBeforeOpeningIdentityOrSupplyingCredential() throws {
        let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
        var bound = try provider.binding(reader: reader, certificate: der); bound[0] ^= 1
        fixture.reset()
        XCTAssertThrowsError(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
            binding: bound, stillAuthorized: { true }))
        XCTAssertEqual(fixture.opens, 0); XCTAssertEqual(fixture.credentials, 0); XCTAssertEqual(fixture.signs, 0)
    }

    func testChangedSelectionBeforeCredentialStopsWithoutASecret() throws {
        let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
        let bound = try provider.binding(reader: reader, certificate: der)
        fixture.reset()
        fixture.tokenAtRead = { read in [Token(id: read >= 2 ? self.id + "changed" : self.id, slot: self.reader)] }
        XCTAssertThrowsError(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
            binding: bound, stillAuthorized: { true }))
        XCTAssertEqual(fixture.credentials, 0); XCTAssertEqual(fixture.signs, 0); XCTAssertEqual(fixture.closes, 1)
    }

    func testRevocationBeforeAndAfterCredentialNeverDispatches() throws {
        for afterCredential in [false, true] {
            let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
            let bound = try provider.binding(reader: reader, certificate: der)
            fixture.reset()
            if afterCredential { fixture.afterCredential = { fixture.authorized = false } }
            else { fixture.authorized = false }
            XCTAssertThrowsError(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
                binding: bound, stillAuthorized: { fixture.authorized }))
            XCTAssertEqual(fixture.credentials, afterCredential ? 1 : 0); XCTAssertEqual(fixture.signs, 0)
            XCTAssertEqual(fixture.closes, afterCredential ? 1 : 0)
        }
    }

    func testTokenOrAlgorithmChangeAfterCredentialNeverDispatches() throws {
        for changeToken in [false, true] {
            let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
            let bound = try provider.binding(reader: reader, certificate: der)
            fixture.reset()
            if changeToken {
                fixture.tokenAtRead = { read in [Token(id: read >= 3 ? self.id + "changed" : self.id, slot: self.reader)] }
            } else { fixture.supportAtCheck = { $0 == 1 } }
            XCTAssertThrowsError(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
                binding: bound, stillAuthorized: { true }))
            XCTAssertEqual(fixture.credentials, 1); XCTAssertEqual(fixture.signs, 0); XCTAssertEqual(fixture.closes, 1)
        }
    }

    func testCredentialRejectionStopsBeforeSigningAndCleansContext() throws {
        let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
        let bound = try provider.binding(reader: reader, certificate: der)
        fixture.reset(); fixture.credentialAccepted = false
        XCTAssertThrowsError(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
            binding: bound, stillAuthorized: { true }))
        XCTAssertEqual(fixture.credentials, 1); XCTAssertEqual(fixture.signs, 0); XCTAssertEqual(fixture.closes, 1)
    }

    func testCTKAuthenticationFailureIsSanitizedAndNeverRetried() throws {
        let refusal = NSError(domain: TKError.errorDomain, code: TKError.Code.authenticationFailed.rawValue,
                              userInfo: [NSLocalizedDescriptionKey: "sensitive provider details"])
        let wrapped = NSError(domain: NSOSStatusErrorDomain, code: Int(errSecAuthFailed),
                              userInfo: [NSUnderlyingErrorKey: refusal])
        for error in [refusal, wrapped] {
            let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
            let bound = try provider.binding(reader: reader, certificate: der)
            fixture.reset()
            fixture.backendFailure = error
            XCTAssertThrowsError(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
                binding: bound, stillAuthorized: { true })) {
                XCTAssertEqual($0 as? IDPrimeMPassError, .authenticationFailed)
                let message = MoldSignServer.message(for: $0)
                XCTAssertTrue(message.contains("authentication failed"))
                XCTAssertFalse(message.contains("sensitive provider details"))
                XCTAssertFalse(message.contains(self.pin))
            }
            XCTAssertEqual(fixture.credentials, 1)
            XCTAssertEqual(fixture.signs, 1)
            XCTAssertEqual(fixture.closes, 1)
        }
        XCTAssertEqual(MacIDPrimeMPassProvider.signingError(NSError(domain: "other", code: refusal.code)), .outcomeUnknown)
        XCTAssertEqual(MacIDPrimeMPassProvider.signingError(NSError(domain: TKError.errorDomain,
            code: TKError.Code.communicationError.rawValue)), .outcomeUnknown)
    }

    func testLostOrEmptySigningReplyIsUnknownWithNoRetry() throws {
        for lost in [false, true] {
            let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
            let bound = try provider.binding(reader: reader, certificate: der)
            fixture.reset(); fixture.failSign = lost; fixture.emptySign = !lost
            XCTAssertThrowsError(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
                binding: bound, stillAuthorized: { true })) {
                XCTAssertEqual($0 as? IDPrimeMPassError, .outcomeUnknown)
                let message = MoldSignServer.message(for: $0)
                XCTAssertTrue(message.contains("Stop and check"))
                XCTAssertFalse(message.contains(self.pin))
                XCTAssertFalse(message.lowercased().contains("try again"))
            }
            XCTAssertEqual(fixture.credentials, 1); XCTAssertEqual(fixture.signs, 1); XCTAssertEqual(fixture.closes, 1)
        }
    }

    func testRevocationAfterReturnedSignatureDoesNotInventASecondAttempt() throws {
        let fixture = Fixture(id: id, reader: reader), provider = fixture.provider()
        let bound = try provider.binding(reader: reader, certificate: der)
        fixture.reset(); fixture.afterSign = { fixture.authorized = false }
        XCTAssertEqual(try provider.sign(digestInfo: info, certificate: der, pin: pin, reader: reader,
            binding: bound, stillAuthorized: { fixture.authorized }), fixture.returned)
        XCTAssertEqual(fixture.signs, 1); XCTAssertEqual(fixture.closes, 1)
    }
}
#endif
