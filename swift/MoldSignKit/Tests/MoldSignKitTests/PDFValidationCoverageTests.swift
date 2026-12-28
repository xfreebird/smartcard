import XCTest
@testable import MoldSignKit

/// Only the signature dictionary of an actual field can supply the signed ranges and /Contents.
final class PDFValidationCoverageTests: XCTestCase {
    /// A real key where the platform has one for tests, so the signature itself verifies too.
    private func sign(_ pdf: Data) throws -> Data {
        #if canImport(Security)
        let identity = TestIdentity.shared
        let oid = DER.tlv(0x06, Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x02, 0x0E]))
        let timestamp = DER.seq(oid + DER.tlv(0x31, try Fixtures.data("tstoken.der")))
        return try PAdESSigner().signPDF(pdf, certDER: identity.certDER, tsaUnsignedAttr: timestamp) { identity.sign(digestInfo: $0) }
        #else
        return try TestPDF.sign(pdf)
        #endif
    }

    private func assertSignatureItselfVerifies(_ report: Validator.Report, file: StaticString = #filePath, line: UInt = #line) {
        #if canImport(Security)
        XCTAssertTrue(report.signatureValid, report.summary, file: file, line: line)
        #endif
    }

    /// The numbers of the last `/ByteRange`, rewritten in place in the widths the signer writes (one digit, then
    /// three times ten), so that nothing else in the file moves.
    private func rewritingByteRange(_ pdf: Data, _ change: ([Int]) -> [Int]) throws -> Data {
        let text = try XCTUnwrap(String(data: pdf, encoding: .isoLatin1))
        let start = try XCTUnwrap(text.range(of: "/ByteRange [", options: .backwards))
        let end = try XCTUnwrap(text.range(of: "]", range: start.upperBound..<text.endIndex))
        let numbers = text[start.upperBound..<end.lowerBound].split(separator: " ").compactMap { Int($0) }
        XCTAssertEqual(numbers.count, 4)
        let changed = change(numbers)
        // Padded by hand: "%010d" takes 32 bits and would write another number for one above them.
        let padded: [String] = changed.dropFirst().map { number in
            let digits = String(number)
            return String(repeating: "0", count: max(0, 10 - digits.count)) + digits
        }
        let written: String = "\(changed[0]) " + padded.joined(separator: " ") + " "
        XCTAssertEqual(written.count, text.distance(from: start.upperBound, to: end.lowerBound), "the file keeps its length")
        return try XCTUnwrap(text.replacingCharacters(in: start.upperBound..<end.lowerBound, with: written).data(using: .isoLatin1))
    }

    func testQueueInspectionDoesNotCallUnreadableBytesUnsigned() throws {
        XCTAssertThrowsError(try PDFSignatureInspection.inspect(Data("not a PDF".utf8)))
        XCTAssertThrowsError(try PDFSignatureInspection.inspect(Data("%PDF-1.7\n%%EOF".utf8)))
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        XCTAssertEqual(try PDFSignatureInspection.inspect(signed).count, 1)
        XCTAssertEqual(try PDFSignatureInspection.inspect(try extending(Fixtures.data("unsigned.pdf"), store: false)).count, 0)
    }

    func testASignedFileIsIntactToItsLastByte() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertEqual(Validator.validatePDF(signed).count, 1)
        XCTAssertTrue(report.contentIntact, report.summary)
        XCTAssertTrue(report.details.isEmpty, report.summary)
        assertSignatureItselfVerifies(report)
        // A slice of a larger buffer is read from its own first byte.
        let padded = Data([0x25, 0x25]) + signed
        XCTAssertTrue(try XCTUnwrap(Validator.validatePDF(padded.dropFirst(2)).first).contentIntact)
    }

    func testBytesAddedAfterTheSignatureAreNotCovered() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        let extended = signed + Data("1 0 obj\n<<>>\nendobj\n".utf8)
        let report = try XCTUnwrap(Validator.validatePDF(extended).first)
        XCTAssertEqual(Validator.validatePDF(extended).count, 1)
        XCTAssertFalse(report.contentIntact, "the file is longer than what was signed")
        XCTAssertTrue(report.details.contains { $0.contains("20 bytes after the signed range are not covered") }, report.summary)
        XCTAssertTrue(report.summary.contains(": INVALID"), report.summary)
        let preview = try XCTUnwrap(PDFSignatureInspection.inspect(extended).first)
        XCTAssertFalse(preview.contentIntact)
        XCTAssertEqual(preview.signer, report.signer)
        assertSignatureItselfVerifies(report)   // the signature is untouched: only the coverage fails
        // Not even a line end: the signed range ends where the file ends.
        XCTAssertFalse(try XCTUnwrap(Validator.validatePDF(signed + Data("\n".utf8)).first).contentIntact)
    }

    /// Appends objects to a signed file the way the vendor's application adds certificates and revocation data.
    private func extending(_ pdf: Data, catalog: String = "", store: Bool = true,
                           _ change: (inout PDFIncrement, PDFStructure) throws -> Void = { _, _ in }) throws -> Data {
        let document = try PDFStructure(pdf)
        var increment = PDFIncrement(document), root = try document.catalog()
        if store {
            let certificate = try increment.allocate(), list = try increment.allocate(), dss = try increment.allocate()
            for number in [certificate, list] { increment.put(number, "<</Length 2>>\nstream\n0\0\nendstream") }
            increment.put(dss, "<</Certs [\(certificate) 0 R] /OCSPs [] /CRLs [\(list) 0 R]>>")
            root["/DSS"] = .ref(dss, 0)
        }
        try change(&increment, document)
        let body = PDFValue.dict(root).serialized
        increment.put(try document.root().number, String(body.dropLast(2)) + catalog + ">>")
        return try pdf + Data(increment.finish(appendOffset: pdf.count))
    }

    func testValidationDataAddedAfterTheSignatureIsRecognizedAndStillNotCovered() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        XCTAssertNil(try XCTUnwrap(Validator.validatePDF(signed).first).unsignedAddition)
        for file in [try extending(signed), try extending(try extending(signed, store: false))] {
            let report = try XCTUnwrap(Validator.validatePDF(file).first)
            XCTAssertFalse(report.contentIntact, "nobody signed the addition")
            XCTAssertEqual(report.unsignedAddition, .validationData, report.summary)
        }
        let twice = Validator.validatePDF(try extending(try sign(try extending(signed))))
        XCTAssertEqual(twice.map(\.unsignedAddition), [nil, .validationData])
        XCTAssertEqual(twice.map(\.contentIntact), [true, false])
    }

    func testAnyOtherAdditionIsNotValidationData() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        let document = try PDFStructure(signed, allowRebuild: false)
        let pages = try XCTUnwrap(document.catalog()["/Pages"]?.refValue).number
        let files: [(String, Data)] = [
            ("text after the file", signed + Data("unsigned data".utf8)),
            ("a new catalog entry", try extending(signed, catalog: " /OpenAction [\(pages) 0 R /Fit]")),
            ("a second store", try extending(signed, catalog: " /DSS <<>>")),
            ("a replaced signed object", try extending(signed) { increment, document in
                increment.put(pages, try document.object(pages).serialized)
            }),
            ("an object outside the store", try extending(signed) { increment, _ in
                increment.put(try increment.allocate(), "<</Type /Page>>")
            }),
            ("an unknown store entry", try extending(signed, catalog: " /DSS <</Other []>>", store: false))
        ]
        for (name, file) in files {
            let report = try XCTUnwrap(Validator.validatePDF(file).first, name)
            XCTAssertFalse(report.contentIntact, name)
            XCTAssertEqual(report.unsignedAddition, .other, name)
        }
        var changed = try extending(signed)
        changed[20] ^= 0x01
        XCTAssertNil(try XCTUnwrap(Validator.validatePDF(changed).first).unsignedAddition, "the signed bytes changed too")
    }

    func testDuplicateValidationStoreKeysAreNotClassifiedAsValidationData() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        let file = try extending(signed, catalog: " /DSS << /Certs [] /C#65rts [] >>", store: false)
        let report = try XCTUnwrap(Validator.validatePDF(file).first)
        XCTAssertFalse(report.contentIntact)
        XCTAssertEqual(report.unsignedAddition, .other)
    }

    func testASignedReferenceToAMissingObjectCannotBeFilledByTheStore() throws {
        let original = try Fixtures.data("unsigned.pdf")
        // Signing takes the next numbers. Point past them, at the first object of the addition.
        let first = try PDFStructure(try sign(try extending(original, catalog: " /Shown 99999 0 R", store: false))).nextObjectNumber
        let signed = try sign(try extending(original, catalog: " /Shown \(first) 0 R", store: false))
        XCTAssertEqual(try PDFStructure(signed).nextObjectNumber, first)
        let report = try XCTUnwrap(Validator.validatePDF(try extending(signed)).first)
        XCTAssertEqual(report.unsignedAddition, .other)
    }

    func testChangingASignedByteBreaksIntegrity() throws {
        var signed = try sign(try Fixtures.data("unsigned.pdf"))
        signed[20] ^= 0x01
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertFalse(report.contentIntact)
        assertSignatureItselfVerifies(report)
    }

    func testACounterSignedFileKeepsBothSignaturesAndSaysWhatTheFirstCovers() throws {
        let once = try sign(try Fixtures.data("unsigned.pdf"))
        let twice = try sign(once)
        let reports = Validator.validatePDF(twice)
        XCTAssertEqual(reports.count, 2)
        XCTAssertTrue(reports.allSatisfy(\.contentIntact), reports.map(\.summary).joined(separator: "\n"))
        reports.forEach { assertSignatureItselfVerifies($0) }
        XCTAssertTrue(reports[0].details.contains { $0.contains("the first \(once.count) of \(twice.count) bytes") }, reports[0].summary)
        XCTAssertTrue(reports[1].details.isEmpty, reports[1].summary)
        XCTAssertEqual(reports.map(\.name), ["Signature1", "Signature2"])
        XCTAssertEqual(reports.map(\.coversPriorRevision), [true, false])
        #if canImport(Security)
        XCTAssertTrue(reports[0].summary.contains(": PRIOR REVISION"))
        XCTAssertTrue(reports[1].summary.contains(": VALID"))
        #endif
    }

    func testBytesAddedAfterACounterSignedFileFailTheSignatureThatReachesFurthest() throws {
        let twice = try sign(try sign(try Fixtures.data("unsigned.pdf")))
        let reports = Validator.validatePDF(twice + Data("unsigned data".utf8))
        XCTAssertEqual(reports.count, 2)
        XCTAssertTrue(reports[0].contentIntact, "the first signature still covers the document as it was")
        XCTAssertFalse(reports[1].contentIntact, reports[1].summary)
        XCTAssertTrue(reports[1].details.contains { $0.contains("not covered") })
    }

    func testARangeThatDoesNotStartAtTheBeginningIsRefused() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        let later: ([Int]) -> [Int] = { [1, $0[1] - 1, $0[2], $0[3]] }   // the same end, one byte later
        let moved = try rewritingByteRange(signed, later)
        let report = try XCTUnwrap(Validator.validatePDF(moved).first)
        XCTAssertFalse(report.contentIntact)
        XCTAssertFalse(report.signatureValid, "nothing of an unreadable signature is called valid")
        XCTAssertTrue(report.details.contains { $0.contains("does not start at the beginning") }, report.summary)
    }

    func testAGapThatIsNotExactlyTheContentsStringIsRefused() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        // One byte before the string's "<" joins the gap; then one byte after its ">".
        let earlier: ([Int]) -> [Int] = { [$0[0], $0[1] - 1, $0[2], $0[3]] }
        let later: ([Int]) -> [Int] = { [$0[0], $0[1], $0[2] + 1, $0[3] - 1] }
        for change in [earlier, later] {
            let changed = try rewritingByteRange(signed, change)
            let report = try XCTUnwrap(Validator.validatePDF(changed).first)
            XCTAssertFalse(report.contentIntact)
            XCTAssertFalse(report.signatureValid)
            XCTAssertTrue(report.details.contains { $0.contains("does not enclose a /Contents string") }, report.summary)
        }
        // A hexadecimal string that is not the value of a /Contents key.
        let text = try XCTUnwrap(String(data: signed, encoding: .isoLatin1))
        XCTAssertEqual(text.components(separatedBy: "/Contents<").count, 2, "the signer writes the key once, right before the string")
        let renamed = try XCTUnwrap(text.replacingOccurrences(of: "/Contents<", with: "/Contentz<").data(using: .isoLatin1))
        let report = try XCTUnwrap(Validator.validatePDF(renamed).first)
        XCTAssertFalse(report.contentIntact)
        XCTAssertFalse(report.signatureValid)
        XCTAssertTrue(report.details.contains { $0.contains("does not enclose a /Contents string") }, report.summary)
        XCTAssertNil(Validator.signatureBytes(inGap: Data("<30 82 zz>".utf8)))
        XCTAssertNil(Validator.signatureBytes(inGap: Data("<308>".utf8)))
        XCTAssertNil(Validator.signatureBytes(inGap: Data(" <3082>".utf8)))
        XCTAssertEqual(Validator.signatureBytes(inGap: Data("<30 82\n01>".utf8)), Data([0x30, 0x82, 0x01]))
    }

    /// The string the range leaves out holds the signature and the zeros of the space reserved for it.
    func testBytesAfterTheSignatureInsideItsStringAreRefused() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        var text = try XCTUnwrap(String(data: signed, encoding: .isoLatin1))
        let close = try XCTUnwrap(text.range(of: "00>", options: .backwards), "the signer pads the string with zeros")
        text.replaceSubrange(close, with: "41>")   // one byte of the padding, outside every signed range
        let changed = try XCTUnwrap(text.data(using: .isoLatin1))
        XCTAssertEqual(changed.count, signed.count)
        let report = try XCTUnwrap(Validator.validatePDF(changed).first)
        XCTAssertFalse(report.contentIntact)
        XCTAssertFalse(report.signatureValid)
        XCTAssertTrue(report.details.contains { $0.contains("holds more than the signature") }, report.summary)
        XCTAssertTrue(try XCTUnwrap(Validator.validatePDF(signed).first).contentIntact, "the zeros themselves are what a signer writes")
    }

    func testNumbersOutsideTheFileAreRefusedAndNothingIsRead() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        let changes: [([Int]) -> [Int]] = [
            { [$0[0], $0[1], $0[2], 9_999_999_999] },          // ends far beyond the file
            { [$0[0], $0[1], 9_999_999_999, $0[3]] },          // second range starts beyond it
            { [$0[0], $0[2], $0[1], $0[3]] },                  // ranges in the wrong order
            { [$0[0], 0, $0[2], $0[3]] },                      // an empty first range
        ]
        for change in changes {
            let changed = try rewritingByteRange(signed, change)
            let report = try XCTUnwrap(Validator.validatePDF(changed).first)
            XCTAssertFalse(report.contentIntact)
            XCTAssertFalse(report.signatureValid)
            XCTAssertTrue(report.details.contains { $0.contains("does not fit the file") }, report.summary)
        }
        let ranges = [
            ("0 99999999999999999999999999 5 5", "cannot be read"),
            ("0 5 10 9223372036854775807", "does not fit the file"),
            ("0 5 9223372036854775807 9223372036854775807", "does not fit the file"),
            ("0 5 10 -1", "does not fit the file"),
            ("0 1 2 3 4 5", "cannot be read"),
        ]
        for (range, reason) in ranges {
            let invalid = fieldPDF("/ByteRange [\(range)] /Contents <3000>")
            let report = try XCTUnwrap(Validator.validatePDF(invalid).first)
            XCTAssertFalse(report.contentIntact)
            XCTAssertFalse(report.signatureValid)
            XCTAssertTrue(report.details.contains { $0.contains(reason) }, report.summary)
        }
        let tail = Data("\n% /ByteRange [0 5 10 9223372036854775807]\n".utf8)
        let reports = Validator.validatePDF(signed + tail)
        XCTAssertEqual(reports.count, 1, "a comment is not a second signature")
        let report = try XCTUnwrap(reports.first)
        XCTAssertFalse(report.contentIntact)
        XCTAssertTrue(report.details.contains { $0.contains("\(tail.count) bytes after the signed range are not covered") })
    }

    private func fieldPDF(_ entries: String, field: String = "/V 4 0 R") -> Data {
        TestPDF.build([
            (1, "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields 5 0 R >> >>"),
            (2, "<< /Type /Pages /Kids [] /Count 0 >>"),
            (3, "<< /FT /Sig /Kids [6 0 R] >>"),
            (4, "<< /Type /Sig \(entries) >>"),
            (5, "[3 0 R]"),
            (6, "<< /Parent 3 0 R /T (Review) \(field) >>"),
        ], root: 1)
    }

    func testOnlyTheFieldsOwnContentsTokenIsEligible() throws {
        let range = "/ByteRange [0 0000000000 0000000000 0000000000 ]"
        let pdf = fieldPDF("\(range) /Other << /Contents <3000> >> /Cont#65nts \n <30 01>")
        let document = try PDFStructure(pdf, allowRebuild: false)
        let field = try XCTUnwrap(document.signatureFields().first)
        XCTAssertEqual(field.name, "Review", "the parent supplies the inherited field type")
        let value = try document.signatureDictionary(field)
        XCTAssertEqual(value.contents, pdf.range(of: Data("<30 01>".utf8)))
        let other = try XCTUnwrap(pdf.range(of: Data("<3000>".utf8)))
        let changed = try rewritingByteRange(pdf) { _ in [0, other.lowerBound, other.upperBound, pdf.count - other.upperBound] }
        let report = try XCTUnwrap(Validator.validatePDF(changed).first)
        XCTAssertFalse(report.signatureValid)
        XCTAssertTrue(report.details.contains { $0.contains("in its signature dictionary") })
    }

    func testAmbiguousOrCyclicFieldsAreRefusedAndEmptyFieldsAreIgnored() throws {
        let entries = "/ByteRange [0 5 10 15] /Contents <3000>"
        XCTAssertTrue(Validator.validatePDF(fieldPDF(entries, field: "")).isEmpty, "an unreferenced signature object is ignored")
        for pdf in [fieldPDF(entries + " /Cont#65nts <3001>"),
                    fieldPDF(entries + " /Byte#52ange [0 5 10 15]"),
                    fieldPDF(entries, field: "/V 4 0 R /V 4 0 R"),
                    fieldPDF(entries, field: "/V 4 1 R"),
                    fieldPDF(entries, field: "/Kids [3 0 R]")] {
            let report = try XCTUnwrap(Validator.validatePDF(pdf).first)
            XCTAssertFalse(report.signatureValid)
            XCTAssertFalse(report.contentIntact)
            XCTAssertTrue(report.details.contains { $0.contains("cannot be read unambiguously") })
        }
    }

    func testVerificationRequiresAnAuthoritativeCrossReferenceTable() throws {
        var signed = try sign(Fixtures.data("unsigned.pdf"))
        let marker = try XCTUnwrap(signed.range(of: Data("startxref\n".utf8), options: .backwards))
        signed.replaceSubrange(marker.upperBound..<signed.endIndex, with: Data("7\n%%EOF\n".utf8))
        XCTAssertTrue(try PDFStructure(signed).rebuilt, "recovery remains available for signing")
        XCTAssertThrowsError(try PDFStructure(signed, allowRebuild: false))
        XCTAssertTrue(Validator.validatePDF(signed).isEmpty)
    }

    func testPriorSignatureMustBelongToTheFieldInItsSignedRevision() throws {
        let signed = try sign(Fixtures.data("unsigned.pdf"))
        let document = try PDFStructure(signed)
        let field = try XCTUnwrap(document.signatureFields().first)
        var revision = PDFIncrement(document)
        let number = try XCTUnwrap(field.fieldNumber)
        var dictionary = try XCTUnwrap(document.object(number).dictValue)
        dictionary["/T"] = .text("Renamed")
        revision.put(number, dictionary.serialized)
        let renamed = signed + Data(try revision.finish(appendOffset: signed.count))
        let reports = Validator.validatePDF(try sign(renamed))
        let earlier = try XCTUnwrap(reports.first)
        XCTAssertEqual(reports.count, 2)
        XCTAssertFalse(earlier.contentIntact)
        XCTAssertFalse(earlier.signatureValid)
        XCTAssertTrue(earlier.details.contains { $0.contains("complete revision") })
        XCTAssertEqual(reports.last?.contentIntact, true)
    }

    func testUnrelatedSignatureTextInPageStreamIsIgnored() throws {
        let data = "% /ByteRange [0 1 3 5] /Contents <3000> /Root 99 0 R /AcroForm 88 0 R\n"
            + "% 1 0 obj << /Type /Catalog /Pages 99 0 R >> endobj\n"
            + "% 3 0 obj << /Type /Page /MediaBox [0 0 1 1] >> endobj\n"
        let original = TestPDF.build([
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Contents 4 0 R >>"),
            (4, "<< /Length \(data.utf8.count) >>\nstream\n\(data)endstream"),
        ], root: 1)
        XCTAssertTrue(Validator.validatePDF(original).isEmpty)
        let signed = try PAdESSigner().signPDF(original, certDER: Fixtures.dummySignerCert,
                                               tsaUnsignedAttr: Data(), appearance: .init()) { _ in
            Data(repeating: 0xAB, count: 512)
        }
        let reports = Validator.validatePDF(signed)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.contentIntact, true)
        let document = try PDFStructure(signed)
        XCTAssertEqual(try document.root().number, 1)
        let catalog = try document.catalog()
        XCTAssertEqual(catalog["/Pages"]?.refValue?.number, 2)
        let pages = try StampPDF.pages(document, catalog: catalog)
        XCTAssertEqual(pages.count, 1)
        let page = try XCTUnwrap(pages.first)
        XCTAssertEqual(page.number, 3)
        XCTAssertEqual(page.box, [0, 0, 600, 800])
        XCTAssertEqual(page.dict["/Contents"]?.refValue?.number, 4)
        XCTAssertEqual(page.dict["/Annots"]?.arrayValue?.count, 1)
    }

    /// What every screen and command asks: the service's reports for a file, all of them.
    func testTheServiceReportsAnExtendedFileAsNotIntact() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        XCTAssertTrue(SigningService().verify(signed, isPDF: true).allSatisfy(\.contentIntact))
        let reports = SigningService().verify(signed + Data("\n%%EOF\n".utf8), isPDF: true)
        XCTAssertEqual(reports.count, 1)
        XCTAssertFalse(reports.allSatisfy { $0.contentIntact && $0.signatureValid }, "the rule the CLI, the bridge and the apps apply")
    }

    /// The line the CLI prints and the apps show under "technical details", piece by piece.
    func testTheSummaryLineKeepsItsForm() {
        var report = Validator.Report(kind: "PAdES", name: "Signature1", signer: "ION EXEMPLU", contentIntact: true,
                                      signatureValid: true, chainTrusted: true, signingTime: "22 Dec 2026", timestampTime: nil,
                                      level: "PAdES-B-B")
        XCTAssertEqual(report.summary, "Signature1: VALID — ION EXEMPLU, PAdES-B-B, signed 22 Dec 2026, chain trusted")
        report.timestampTime = "23 Dec 2026"
        report.level = "PAdES-B-T"
        report.chainTrusted = false
        XCTAssertEqual(report.summary, "Signature1: VALID — ION EXEMPLU, PAdES-B-T, signed 22 Dec 2026, tst 23 Dec 2026, chain untrusted")
        report.contentIntact = false
        report.signatureValid = false
        report.details = ["20 bytes after the signed range are not covered", "second"]
        XCTAssertEqual(report.summary, "Signature1: INVALID — ION EXEMPLU, PAdES-B-T, signed 22 Dec 2026, tst 23 Dec 2026, chain untrusted"
                       + ", content modified!, bad signature! (20 bytes after the signed range are not covered; second)")
        report.missingDetachedReferences = ["a.txt"]
        report.details = []
        report.signatureValid = true
        XCTAssertEqual(report.summary, "Signature1: INCOMPLETE — ION EXEMPLU, PAdES-B-T, signed 22 Dec 2026, tst 23 Dec 2026, chain untrusted"
                       + ", original document unavailable")
    }
}
