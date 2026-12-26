#if os(macOS) || os(Linux)
import XCTest
@testable import MoldSignKit

final class MCPVerificationTests: XCTestCase {
    private typealias Fields = [String: Any]

    private func report(name: String) -> Validator.Report {
        var item = Validator.Report(kind: "PAdES", name: "untrusted field", signer: "untrusted fallback",
                                    contentIntact: true, signatureValid: true, chainTrusted: true,
                                    signingTime: "localized", timestampTime: nil, level: "PAdES-B-T")
        item.certificateDetails = ["Subject · Name": name, "Issuer · Name": "Example issuer",
                                   "Subject · Personal identifier": "1234567890123",
                                   "Subject · Telephone": "private", "Certificate notes": "private"]
        item.details = ["private"]
        return item
    }

    private func entry(_ item: Validator.Report) throws -> Fields {
        let output = MCPVerification(reports: [item], digest: "fixture").fields
        XCTAssertTrue(JSONSerialization.isValidJSONObject(output))
        return try XCTUnwrap((output["signatures"] as? [Fields])?.first)
    }

    func testAllowlistNeverFallsBackToRawSubjectOrDiagnosticText() throws {
        let row = try entry(report(name: "  Ștefan\u{202E}\n Test  "))
        XCTAssertEqual(row["signer_name"] as? String, "Ștefan Test")
        XCTAssertEqual(row["certificate"] as? [String: String], ["issuer": "Example issuer"])
        XCTAssertFalse(String(describing: row).contains("private"))
        XCTAssertFalse(String(describing: row).contains("untrusted"))
        XCTAssertFalse(String(describing: row).contains("1234567890123"))
        for cn in ["", "?", "Ana; Another", "a@b.example", "CN=A", "#060305", "123456\u{200B}7890123"] {
            let hidden = try entry(report(name: cn))
            XCTAssertNil(hidden["signer_name"])
        }
        let long = try entry(report(name: String(repeating: "Ș", count: 215)))
        XCTAssertEqual((long["signer_name"] as? String)?.count, 200)
    }

    func testUTCWithoutLocalizedDateFallback() throws {
        var item = report(name: "Example")
        item.cmsSigningTime = "491231235959Z"
        item.cmsTimestampTime = "20500101000000.123Z"
        let row = try entry(item)
        XCTAssertEqual(row["signing_time"] as? String, "2049-12-31T23:59:59Z")
        XCTAssertEqual(row["timestamp_time"] as? String, "2050-01-01T00:00:00Z")
        item.cmsSigningTime = "500101000000Z"
        XCTAssertEqual(try entry(item)["signing_time"] as? String, "1950-01-01T00:00:00Z")
        for invalid in ["20260230000000Z", "0000", "20261224000000", "20261224000000..2Z", "not a date"] {
            item.cmsSigningTime = invalid
            XCTAssertNil(try entry(item)["signing_time"])
        }
    }

    func testAggregateIncludesSignaturesBeyondDisplayLimit() throws {
        var items = Array(repeating: report(name: "Test"), count: 101)
        items[100].contentIntact = false
        let result = MCPVerification(reports: items, digest: "fixture").fields
        XCTAssertEqual(result["signatures_truncated"] as? Bool, true)
        XCTAssertEqual((result["signatures"] as? [Fields])?.count, 100)
        XCTAssertEqual(result["signature_count"] as? String, "101")
        XCTAssertEqual(result["status"] as? String, "invalid")
    }

    func testTimestampDetectionOnlyRecognizesTopLevelUnsignedAttributes() throws {
        let token = try Fixtures.data("tstoken.der")
        let oid = DER.tlv(0x06, PAdESSigner.oidTimeStampToken)
        let stamp = DER.seq(oid + DER.tlv(0x31, token))
        let unrelated = DER.seq(DER.tlv(0x06, Data([0x55, 0x04, 0x03])) + DER.tlv(0x31, stamp))
        XCTAssertFalse(CMSSigners.hasTimestampAttribute(unrelated))
        XCTAssertTrue(CMSSigners.hasTimestampAttribute(unrelated + stamp))
        for size in [0, 1, 4, 51, 77, token.count - 1] {
            let truncated = DER.seq(oid + DER.tlv(0x31, Data(token.prefix(size))))
            XCTAssertTrue(CMSSigners.hasTimestampAttribute(truncated))
        }
    }

    #if canImport(Security)
    func testTwoSignaturesHaveIndependentNamesTimesAndCertificateReceipts() throws {
        let first = try TestIdentity(commonName: "Example One", subjectSerialNumber: "1234567890123")
        let second = try TestIdentity(commonName: "Example Two")
        let oid = DER.tlv(0x06, Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x02, 0x0E]))
        let stamp = DER.seq(oid + DER.tlv(0x31, try Fixtures.data("tstoken.der")))
        var pdf = try Fixtures.data("unsigned.pdf")
        for identity in [first, second] {
            pdf = try PAdESSigner().signPDF(pdf, certDER: identity.certDER, tsaUnsignedAttr: stamp) {
                identity.sign(digestInfo: $0)
            }
        }
        let fields = MCPVerification(pdf: pdf).fields
        XCTAssertEqual(fields["status"] as? String, "unconfirmed")
        XCTAssertEqual(fields["signature_count"] as? String, "2")
        XCTAssertEqual(fields["input_sha256"] as? String, pdf.sha256().hexString)
        XCTAssertEqual(fields["timestamp_signature_checked"] as? Bool, false)
        XCTAssertEqual(fields["revocation_checked"] as? Bool, false)
        let signatures = try XCTUnwrap(fields["signatures"] as? [Fields])
        XCTAssertEqual(signatures.compactMap { $0["signer_name"] as? String }, ["Example One", "Example Two"])
        for (index, row) in signatures.enumerated() {
            XCTAssertEqual(row["index"] as? Int, index + 1)
            XCTAssertEqual(row["covers_prior_revision"] as? Bool ?? false, index == 0)
            XCTAssertEqual(row["signature_valid"] as? Bool, true)
            XCTAssertEqual(row["content_intact"] as? Bool, true)
            XCTAssertEqual(row["chain_trusted"] as? Bool, false)
            XCTAssertEqual(row["status"] as? String, "unconfirmed")
            XCTAssertEqual(row["level"] as? String, "PAdES-B-B")
            XCTAssertNotNil(ISO8601DateFormatter().date(from: try XCTUnwrap(row["signing_time"] as? String)))
            XCTAssertNil(row["timestamp_time"], "A reused fixture token cannot establish a time for either signer")
            let cert = try XCTUnwrap(row["certificate"] as? [String: String])
            XCTAssertEqual(cert["serial_number"], "74565")
            XCTAssertEqual(cert["sha256"], [first, second][index].certDER.sha256().hexString.uppercased())
            XCTAssertEqual(cert["valid_from"], "2025-01-01T00:00:00Z")
            XCTAssertEqual(cert["valid_until"], "2035-01-01T00:00:00Z")
        }
        XCTAssertFalse(String(describing: fields).contains("1234567890123"))
    }
    #endif
}
#endif
