#if os(macOS)
import Security
import XCTest
@testable import MoldSignKit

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
