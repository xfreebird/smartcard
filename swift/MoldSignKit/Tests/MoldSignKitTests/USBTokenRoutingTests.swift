import XCTest
@testable import MoldSignKit

/// No physical reader. A mismatched route must stop before the first command, including discovery.
final class USBTokenRoutingTests: XCTestCase {
    private final class Reader: CardTransport {
        let readerName = "Synthetic USB"
        let atr: Data?
        var disconnected = false
        init(_ atr: Data?) { self.atr = atr }
        func transmit(_ apdu: Data) throws -> Data {
            XCTFail("A mismatched USB token received a command")
            throw CardError.cardChanged
        }
        func disconnect() { disconnected = true }
    }

    private let safeNet = Data(hex: "3B7F18000080318065B085000000120FFE829000")
    private let java = Data(hex: "3BD5180081313A7D8073C8211030")

    func testRejectedSelectionsNeverStartTheOtherDriver() throws {
        XCTAssertEqual(TokenRecognizer.idPrimeProfile(atr: safeNet), .md940)
        let service = SigningService()
        service.experimentalTokens = true
        let info = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data("fixture".utf8))
        let der = try Data(contentsOf: VectorTests.repoRoot.appendingPathComponent("spec/vectors/encryption/test-signing-only.der"))
        for (atr, ePass, idPrime) in [(safeNet, true, false), (safeNet, false, false),
                                     (EPass2003Channel.atr, false, true), (Data([0x3B, 0]), false, true)] {
            let summary = SigningService.CertificateSummary(der: der, isEPass2003: ePass, isIDPrime: idPrime)
            XCTAssertEqual(summary.isUSBToken, ePass || idPrime)
            let reader = Reader(atr)
            service.transportFactory = { _ in reader }
            XCTAssertThrowsError(try service.signPDF(Data(), askingPIN: {
                XCTFail("Wrong token family must fail before asking for a PIN")
                return ""
            }, reader: reader.readerName, expectedCertificate: summary))
            XCTAssertTrue(reader.disconnected)
            XCTAssertThrowsError(try service.signDigestInfo(info, pin: "", reader: reader.readerName,
                                                           expectedCertificateDER: der, expectedEPass2003: ePass,
                                                           expectedIDPrime: idPrime))
        }
    }

    func testDisabledSafeNetAndUnsupportedProfileCannotOpenASigningSession() {
        let service = SigningService()
        let disabled = Reader(safeNet)
        service.transportFactory = { _ in disabled }
        XCTAssertThrowsError(try service.readCertificates(reader: disabled.readerName)) {
            XCTAssertEqual(($0 as? UnsupportedTokenError)?.family, .idPrime)
        }
        XCTAssertTrue(disabled.disconnected)
        #if os(macOS) || os(Linux)
        XCTAssertThrowsError(try service.usbTokenCertificates(reader: disabled.readerName, family: .idPrime)) {
            XCTAssertEqual(($0 as? UnsupportedTokenError)?.family, .idPrime)
        }
        #endif
        service.experimentalTokens = true
        let unsupported = Reader(Data(hex: "3BFF1800008131804380318065B0A1B2C3D412021082900055"))
        service.transportFactory = { _ in unsupported }
        XCTAssertThrowsError(try service.readCertificates(reader: unsupported.readerName)) {
            XCTAssertEqual(($0 as? UnsupportedTokenError)?.family, .idPrime)
        }
        XCTAssertTrue(unsupported.disconnected)
    }

    func testClientNeedsBothSwitchesAndCannotReplaceANativeDriver() throws {
        let service = SigningService()
        XCTAssertFalse(service.safeNetClientEnabled)
        for (experimental, client) in [(false, false), (true, false), (false, true)] {
            service.experimentalTokens = experimental
            service.safeNetClientEnabled = client
            let reader = Reader(java)
            service.transportFactory = { _ in reader }
            XCTAssertThrowsError(try service.readCertificates(reader: reader.readerName)) {
                XCTAssertEqual(($0 as? UnsupportedTokenError)?.family, .safeNetJava)
            }
            XCTAssertTrue(reader.disconnected)
        }
        service.experimentalTokens = true
        service.safeNetClientEnabled = true
        #if os(macOS) || os(Linux)
        XCTAssertTrue(service.safeNetClientEnabled)
        #else
        XCTAssertFalse(service.safeNetClientEnabled)
        #endif
        let der = try Data(contentsOf: VectorTests.repoRoot.appendingPathComponent("spec/vectors/encryption/test-signing-only.der"))
        let client = SigningService.CertificateSummary(der: der, isSafeNetClient: true)
        XCTAssertTrue(client.isUSBToken && client.isSafeNetClient)
        XCTAssertFalse(client.isIDPrime || client.isEPass2003 || client.usesSignaturePIN)
        let native = SigningService.CertificateSummary(der: der, isIDPrime: true)
        for (atr, summary) in [(safeNet, client), (EPass2003Channel.atr, client), (java, native)] {
            let reader = Reader(atr)
            service.transportFactory = { _ in reader }
            XCTAssertThrowsError(try service.signPDF(Data(), askingPIN: {
                XCTFail("A driver mismatch reached the PIN prompt")
                return ""
            }, reader: reader.readerName, expectedCertificate: summary))
            XCTAssertTrue(reader.disconnected)
        }
        service.transportFactory = { _ in XCTFail("Unexpected connection"); throw CardError.cardChanged }
        let conflicting = SigningService.CertificateSummary(der: der, isIDPrime: true, isSafeNetClient: true)
        XCTAssertThrowsError(try service.signPDF(Data(), pin: "", expectedCertificate: conflicting))
        XCTAssertThrowsError(try service.signXAdES(files: [], format: .bes, digest: .sha1, pin: "", expectedCertificate: client))
        let files = ["one", "two"].map { URL(fileURLWithPath: $0) }
        XCTAssertThrowsError(try service.signXAdES(files: files, format: .bes, pin: "", expectedCertificate: client))
    }

    func testIncompatibleDigestOrAmbiguousFamilyFailsWithoutOpeningAReader() throws {
        let service = SigningService()
        service.experimentalTokens = true
        service.transportFactory = { _ in XCTFail("Unexpected connection"); throw CardError.cardChanged }
        let der = try Data(contentsOf: VectorTests.repoRoot.appendingPathComponent("spec/vectors/encryption/test-signing-only.der"))
        let summary = SigningService.CertificateSummary(der: der, isIDPrime: true, usesSignaturePIN: true)
        XCTAssertTrue(summary.isUSBToken && summary.isIDPrime && summary.usesSignaturePIN)
        XCTAssertFalse(summary.isEPass2003)
        XCTAssertThrowsError(try service.signXAdES(files: [], format: .bes, digest: .sha1, pin: "",
                                                   expectedCertificate: summary))
        let files = ["one", "two"].map { URL(fileURLWithPath: $0) }
        XCTAssertThrowsError(try service.signXAdES(files: files, format: .bes, pin: "", expectedCertificate: summary))
        let sha1 = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data())
        XCTAssertThrowsError(try service.signDigestInfo(sha1, pin: "", expectedCertificateDER: der, expectedIDPrime: true))
        let sha256 = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data())
        XCTAssertThrowsError(try service.signDigestInfo(sha256, pin: "", expectedCertificateDER: der,
                                                       expectedEPass2003: true, expectedIDPrime: true))
    }
}
