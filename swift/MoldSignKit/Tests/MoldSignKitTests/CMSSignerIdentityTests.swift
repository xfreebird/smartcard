#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// Offline CMS fixtures signed by the test card. All TestIdentity certificates
/// have serial 0x012345, so matching a serial alone cannot identify a signer.
final class CMSSignerIdentityTests: XCTestCase {
    private let first = TestIdentity.shared
    private let content = Data("Synthetic detached document".utf8)
    private let digestAlgorithm = DER.seq(DER.tlv(0x06, PAdESSigner.oidSha256) + Data([0x05, 0]))
    private let signatureAlgorithm = DER.seq(DER.tlv(0x06, PAdESSigner.oidSha256WithRSA) + Data([0x05, 0]))

    private func sign(_ bytes: Data, with identity: TestIdentity) -> Data {
        identity.sign(digestInfo: DER.seq(digestAlgorithm + DER.tlv(0x04, bytes.sha256())))
    }

    private func signerInfo(_ identity: TestIdentity, content: Data, reference: Data? = nil,
                            serialNumber: Data = Data([1, 0x23, 0x45]), keyID: Data? = nil) throws -> Data {
        let issuer = try XAdESSigner.nameDER(identity.certDER, subject: false)
        let serial = DER.tlv(0x02, serialNumber)
        let sid = keyID.map { DER.tlv(0x80, $0) } ?? DER.seq(issuer + serial)
        let version = DER.tlv(0x02, Data([keyID == nil ? 1 : 3]))
        func attribute(_ oid: Data, _ value: Data) -> Data {
            DER.seq(DER.tlv(0x06, oid) + DER.tlv(0x31, value))
        }
        var attrs = attribute(PAdESSigner.oidContentType, DER.tlv(0x06, PAdESSigner.oidIdData))
        attrs += attribute(PAdESSigner.oidMessageDigest, DER.tlv(0x04, content.sha256()))
        if let reference {
            let certID = DER.seq(DER.tlv(0x04, reference.sha256()))
            attrs += attribute(PAdESSigner.oidSigningCertificateV2, DER.seq(DER.seq(certID)))
        }
        let signature = sign(DER.tlv(0x31, attrs), with: identity)
        let head = version + sid + digestAlgorithm + DER.tlv(0xA0, attrs)
        return DER.seq(head + signatureAlgorithm + DER.tlv(0x04, signature))
    }

    private func envelope(_ certificates: [Data], _ signers: [Data], version: UInt8 = 1) -> Data {
        let header = DER.tlv(0x02, Data([version])) + DER.tlv(0x31, digestAlgorithm)
        let detached = DER.seq(DER.tlv(0x06, PAdESSigner.oidIdData))
        let certs = DER.tlv(0xA0, Data(certificates.joined()))
        let infos = DER.tlv(0x31, Data(signers.joined()))
        let signed = DER.seq(header + detached + certs + infos)
        return DER.seq(DER.tlv(0x06, PAdESSigner.oidIdSignedData) + DER.tlv(0xA0, signed))
    }

    private func verify(_ cms: Data) -> Validator.Report {
        Validator.validateCMS(cms, content: content, name: "Synthetic", kind: "CAdES")
    }

    private func assertUnattributed(_ report: Validator.Report, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(report.signatureValid, file: file, line: line)
        XCTAssertFalse(report.chainTrusted, file: file, line: line)
        XCTAssertTrue(report.certificateDetails.isEmpty, file: file, line: line)
        XCTAssertNil(report.certificateValidity, file: file, line: line)
    }

    func testIssuerAndSerialSelectTheSignerRegardlessOfCertificateOrder() throws {
        let other = try TestIdentity(commonName: "TEST SECOND")
        let info = try signerInfo(first, content: content)
        for certs in [[other.certDER, first.certDER], [first.certDER, other.certDER]] {
            let report = verify(envelope(certs, [info]))
            XCTAssertTrue(report.signatureValid)
            XCTAssertTrue(report.contentIntact)
            XCTAssertFalse(report.chainTrusted)
            XCTAssertEqual(report.certificateDetails["Subject · Name"], "TEST SEMNATAR")
            XCTAssertEqual(report.certificateDetails["SHA-256 fingerprint"], first.certDER.sha256().hexString)
        }
        assertUnattributed(verify(envelope([other.certDER], [info])))
        let wrongSerial = try signerInfo(first, content: content, reference: first.certDER, serialNumber: Data([9]))
        assertUnattributed(verify(envelope([first.certDER], [wrongSerial])))
    }

    func testAmbiguousIssuerAndSerialRequireASignedCertificateReference() throws {
        let sameName = try TestIdentity(commonName: "TEST SEMNATAR")
        let certs = [sameName.certDER, first.certDER]
        let ambiguous = try signerInfo(first, content: content)
        assertUnattributed(verify(envelope(certs, [ambiguous])))
        let bound = try signerInfo(first, content: content, reference: first.certDER)
        let report = verify(envelope(certs, [bound]))
        XCTAssertTrue(report.signatureValid)
        XCTAssertEqual(report.certificateDetails["SHA-256 fingerprint"], first.certDER.sha256().hexString)

        // The issuer, serial and signing key all match. Only the signed reference disagrees.
        let mismatch = try signerInfo(first, content: content, reference: sameName.certDER)
        assertUnattributed(verify(envelope([first.certDER], [mismatch])))
    }

    func testSubjectKeyIdentifierSelectsOnlyTheMatchingCertificate() throws {
        // TestIdentity normally has no extensions. Add an explicit SKI to a copy
        // and sign it with the same test key so the RSA key alone cannot select it.
        let keyID = Data((1...20).map { UInt8($0) })
        let outer = try DER.element(first.certDER, at: 0)
        let tbs = try DER.element(first.certDER, at: outer.content.lowerBound)
        let ski = DER.seq(DER.tlv(0x06, Data([0x55, 0x1D, 0x0E])) + DER.tlv(0x04, DER.tlv(0x04, keyID)))
        let updated = DER.seq(first.certDER.subdata(in: tbs.content) + DER.tlv(0xA3, DER.seq(ski)))
        let bits = DER.tlv(0x03, Data([0]) + sign(updated, with: first))
        let certificate = DER.seq(updated + signatureAlgorithm + bits)
        let info = try signerInfo(first, content: content, keyID: keyID)
        let report = verify(envelope([first.certDER, certificate], [info], version: 3))
        XCTAssertTrue(report.signatureValid)
        XCTAssertTrue(report.contentIntact)
        XCTAssertEqual(report.certificateDetails["SHA-256 fingerprint"], certificate.sha256().hexString)
        let missing = try signerInfo(first, content: content, keyID: Data(repeating: 0, count: 20))
        assertUnattributed(verify(envelope([certificate], [missing], version: 3)))
    }

    func testOnePDFByteRangeReportsBothSignersInSignerInfoOrder() throws {
        let second = try TestIdentity(commonName: "TEST SECOND")
        var pdf = try PAdESSigner().signPDF(Fixtures.data("unsigned.pdf"), certDER: first.certDER,
                                           tsaUnsignedAttr: Data()) { first.sign(digestInfo: $0) }
        let start = try XCTUnwrap(pdf.range(of: Data("/Contents<".utf8), options: .backwards)).upperBound
        let end = start + PAdESSigner.placeholderHexLen
        let covered = Data(pdf.prefix(start - 1)) + Data(pdf.dropFirst(end + 1))
        let a = try signerInfo(first, content: covered, reference: first.certDER)
        let b = try signerInfo(second, content: covered, reference: second.certDER)
        let hex = envelope([second.certDER, first.certDER], [a, b]).hexString
        let padded = hex.padding(toLength: end - start, withPad: "0", startingAt: 0)
        pdf.replaceSubrange(start..<end, with: padded.utf8)

        let reports = Validator.validatePDF(pdf)
        XCTAssertEqual(reports.map(\.signer), ["TEST SEMNATAR", "TEST SECOND"])
        XCTAssertEqual(reports.compactMap { $0.certificateDetails["SHA-256 fingerprint"] },
                       [first.certDER.sha256().hexString, second.certDER.sha256().hexString])
        XCTAssertTrue(reports.allSatisfy { $0.signatureValid && $0.contentIntact && !$0.chainTrusted })
    }
}
#endif
