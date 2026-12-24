import XCTest
@testable import MoldSignKit

final class XMLSignatureValidatorTests: XCTestCase {
    private let ns = XAdESSigner.nsDS

    func testCanonicalSubsetUsesInScopeNamespacesAndPreservesText() throws {
        let xml = """
        <ds:Signature xmlns:ds='\(ns)'><ds:Object Id='a&amp;b' Encoding='UTF-8'>a&lt;b<ds:Child/>tail</ds:Object></ds:Signature>
        """
        let object = try XCTUnwrap(XAdESDocument.parse(xml)?.only("ds:Object"))
        let canonical = """
        <ds:Object xmlns:ds="\(ns)" Encoding="UTF-8" Id="a&amp;b">a&lt;b<ds:Child></ds:Child>tail</ds:Object>
        """
        XCTAssertEqual(object.canonical(), Data(canonical.utf8))
    }

    func testParserRefusesDuplicateIDsWrongNamespacesAndUnsupportedMarkup() {
        let start = "<ds:Signature xmlns:ds='\(ns)' Id='sig'>"
        let end = "</ds:Signature>"
        for xml in [
            start + "<ds:Object Id='sig'/>" + end,
            start + "<ds:Object Id='x'/><ds:Object Id='x'/>" + end,
            start + "<ds:Object><ds:Object/></ds:Object>" + end,
            start + "<ds:Object xmlns:ds='urn:other'/>" + end,
            start + "<ds:Signature/>" + end,
            start + "<!-- comment -->" + end,
            start + "<![CDATA[text]]>" + end,
            "<!DOCTYPE ds:Signature>" + start + end
        ] {
            XCTAssertNil(XAdESDocument.parse(xml))
        }
    }

    #if canImport(Security)
    private func signed(_ names: [String] = ["one.xml"], type: XAdESSigner.SigType = .enveloping,
                        format: XAdESSigner.Format = .bes,
                        digest: XAdESSigner.DigestAlgorithm = .sha256) throws -> String {
        let identity = TestIdentity.shared
        let documents: [(url: URL, contents: Data?)] = names.map {
            (URL(fileURLWithPath: "/fixture/" + $0), Data($0.utf8))
        }
        let xml = try XAdESSigner().sign(documents: documents, format: format, type: type, digest: digest,
            certDER: identity.certDER, chainDER: [],
            signBlock: { identity.sign(digestInfo: digest.digestInfo(of: $0)) },
            tsaBlock: { _ in Data([1]) }, ocspDerBlock: { _, _ in nil })
        return String(decoding: xml, as: UTF8.self)
    }

    private func validate(_ xml: String, files: [String: Data] = [:]) throws -> Validator.Report {
        try XCTUnwrap(Validator.validateXAdES(Data(xml.utf8), referencedFiles: files).first)
    }

    func testEmbeddedObjectsHaveUniqueIDsAndAllAreChecked() throws {
        let xml = try signed(["one.xml", "two.xml"])
        let report = try validate(xml)
        XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
        let objects = try XCTUnwrap(XAdESDocument.parse(xml)).children.filter { $0.name == "ds:Object" }
        let ids = objects.compactMap { $0.attributes["Id"] }
        XCTAssertEqual(Set(ids).count, 2)
        for name in ["one.xml", "two.xml"] {
            let changed = xml.replacingOccurrences(of: Data(name.utf8).base64EncodedString(), with: "YQ==")
            XCTAssertFalse(try validate(changed).contentIntact)
        }

        let extra = "<ds:Object Encoding='UTF-8' Id='FileObject-extra'>YQ==</ds:Object>"
        let appended = xml.replacingOccurrences(of: "</ds:Signature>", with: extra + "</ds:Signature>")
        XCTAssertFalse(try validate(appended).contentIntact)
        let duplicate = appended.replacingOccurrences(of: "FileObject-extra", with: try XCTUnwrap(ids.first))
        XCTAssertFalse(try validate(duplicate).contentIntact)
    }

    func testAttributeOrderAndQuotationDoNotChangeSignedContent() throws {
        let xml = try signed()
        let object = try XCTUnwrap(XAdESDocument.parse(xml)?.children.first { $0.attributes["Encoding"] == "UTF-8" })
        let id = try XCTUnwrap(object.attributes["Id"])
        let equivalent = xml.replacingOccurrences(of: "Encoding=\"UTF-8\" Id=\"\(id)\"", with: "Id='\(id)' Encoding='UTF-8'")
        XCTAssertNotEqual(xml, equivalent)
        let report = try validate(equivalent)
        XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
    }

    func testSigningTimeComesOnlyFromAuthenticatedProperties() throws {
        let xml = try signed(format: .t)
        let original = try validate(xml)
        XCTAssertNotEqual(original.signingTime, "-")
        XCTAssertTrue(original.hasUnverifiedTimestamp)
        XCTAssertNil(original.timestampTime)
        XCTAssertEqual(original.level, "XAdES-BES")

        let other = "<xades:SigningTime>2001-01-01T01:01:01Z</xades:SigningTime>"
        let extra = xml.replacingOccurrences(of: "<xades:SignedProperties ", with: other + "<xades:SignedProperties ")
        let withExtra = try validate(extra)
        XCTAssertTrue(withExtra.contentIntact)
        XCTAssertEqual(withExtra.signingTime, original.signingTime)

        let changed = xml.replacingOccurrences(of: "<xades:SigningTime>", with: "<xades:SigningTime>changed")
        let invalid = try validate(changed)
        XCTAssertTrue(invalid.signatureValid)
        XCTAssertFalse(invalid.contentIntact)
        XCTAssertEqual(invalid.signingTime, "-")
        let wrongSignature = xml.replacingOccurrences(of: "</ds:SignatureValue>", with: "AAAA</ds:SignatureValue>")
        XCTAssertEqual(try validate(wrongSignature).signingTime, "-")
    }

    func testDetachedEscapingAndDuplicateBasenames() throws {
        let name = "a&b\"c.txt"
        let xml = try signed([name], type: .detached)
        let report = try validate(xml, files: [name: Data(name.utf8)])
        XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
        XCTAssertThrowsError(try signed([name, name], type: .detached))
    }

    func testLegacyProfileVerifiesButCannotConfirmTrust() throws {
        for digest in [XAdESSigner.DigestAlgorithm.sha1, .sha256] {
            let xml = try signed(["one.xml", "two.xml"], digest: digest)
            var report = try validate(xml)
            XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
            XCTAssertEqual(report.usesLegacySHA1, digest == .sha1)
            XCTAssertEqual(report.details.joined().contains("Legacy SHA-1"), digest == .sha1)
            // The CLI process checks can reuse this self-contained, synthetic provider fixture.
            if digest == .sha1, let directory = ProcessInfo.processInfo.environment["MSIGN_TEST_EXPORT_DIRECTORY"] {
                let output = URL(fileURLWithPath: directory, isDirectory: true)
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                try Data(xml.utf8).write(to: output.appendingPathComponent("legacy-signature.xml"))
            }
            // Isolate the policy from the self-signed test identity's chain result.
            report.chainTrusted = true
            XCTAssertEqual(report.trustConfirmed, digest == .sha256)
            XCTAssertTrue(report.summary.contains(digest == .sha1 ? ": UNCONFIRMED" : ": VALID"))
            let changed = xml.replacingOccurrences(of: Data("two.xml".utf8).base64EncodedString(), with: "Yg==")
            let invalid = try validate(changed)
            XCTAssertTrue(invalid.signatureValid)
            XCTAssertFalse(invalid.contentIntact)
            XCTAssertTrue(invalid.summary.contains(": INVALID"))
            let changedProperties = xml.replacingOccurrences(of: "<xades:SigningTime>", with: "<xades:SigningTime>changed")
            XCTAssertEqual(try validate(changedProperties).signingTime, "-")
            let wrongSignature = xml.replacingOccurrences(of: "</ds:SignatureValue>", with: "AAAA</ds:SignatureValue>")
            XCTAssertFalse(try validate(wrongSignature).signatureValid)
        }
    }

    func testLegacyDetachedSignatureChecksEveryOriginal() throws {
        let xml = try signed(["one.xml", "two.xml"], type: .detached, digest: .sha1)
        var files = ["one.xml": Data("one.xml".utf8)]
        let incomplete = try validate(xml, files: files)
        XCTAssertTrue(incomplete.signatureValid)
        XCTAssertEqual(incomplete.missingDetachedReferences, ["two.xml"])
        XCTAssertTrue(incomplete.summary.contains(": INCOMPLETE"))
        files["two.xml"] = Data("two.xml".utf8)
        let complete = try validate(xml, files: files)
        XCTAssertTrue(complete.signatureValid && complete.contentIntact, complete.summary)
        XCTAssertTrue(complete.summary.contains(": UNCONFIRMED"))
        files["one.xml"] = Data("changed".utf8)
        XCTAssertTrue(try validate(xml, files: files).summary.contains(": INVALID"))
    }

    func testReferenceAlgorithmsMustBeExplicitAndMatchTheSignatureProfile() throws {
        let xml = try signed()
        for algorithm in [XAdESSigner.DigestAlgorithm.sha1.digestURI, "urn:unknown"] {
            let changed = xml.replacingOccurrences(of: XAdESSigner.algSHA256, with: algorithm)
            let report = try validate(changed)
            XCTAssertFalse(report.signatureValid)
            XCTAssertFalse(report.contentIntact)
            XCTAssertFalse(report.usesLegacySHA1)
        }
        let legacy = try signed(digest: .sha1)
        let unknown = legacy.replacingOccurrences(of: XAdESSigner.DigestAlgorithm.sha1.signatureURI, with: "urn:unknown")
        XCTAssertFalse(try validate(unknown).signatureValid)
        let mixed = legacy.replacingOccurrences(of: XAdESSigner.DigestAlgorithm.sha1.digestURI, with: XAdESSigner.algSHA256)
        XCTAssertFalse(try validate(mixed).signatureValid)
    }
    #endif
}
