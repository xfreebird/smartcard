#if os(macOS) || os(Linux)
import XCTest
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

        func open() throws -> SafeNetClientCard {
            try SafeNetClientCard(transport: transport, eligible: { _ in self.eligible },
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
#endif
