import XCTest
@testable import MoldSignKit

/// What `Validator.validatePDF` requires of a signature's `/ByteRange` before it calls the content intact
/// (docs/05-offline-validation.md): it starts at the beginning of the file, lies inside it, leaves out exactly
/// the signature's own `/Contents` string, and the signature that reaches furthest ends at the end of the file.
/// The Kotlin and C# validators had these checks and their tests (`OfflineValidatorTest`, `SigningCoreTests`);
/// the Swift one hashed the two ranges and asked nothing else.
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
        let written = "\(changed[0]) " + changed.dropFirst().map { String(format: "%010d", $0) }.joined(separator: " ") + " "
        XCTAssertEqual(written.count, text.distance(from: start.upperBound, to: end.lowerBound), "the file keeps its length")
        return try XCTUnwrap(text.replacingCharacters(in: start.upperBound..<end.lowerBound, with: written).data(using: .isoLatin1))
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
        assertSignatureItselfVerifies(report)   // the signature is untouched: only the coverage fails
        // Not even a line end: the signed range ends where the file ends.
        XCTAssertFalse(try XCTUnwrap(Validator.validatePDF(signed + Data("\n".utf8)).first).contentIntact)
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
        let moved = try rewritingByteRange(signed) { [1, $0[1] - 1, $0[2], $0[3]] }   // the same end, one byte later
        let report = try XCTUnwrap(Validator.validatePDF(moved).first)
        XCTAssertFalse(report.contentIntact)
        XCTAssertFalse(report.signatureValid, "nothing of an unreadable signature is called valid")
        XCTAssertTrue(report.details.contains { $0.contains("does not start at the beginning") }, report.summary)
    }

    func testAGapThatIsNotExactlyTheContentsStringIsRefused() throws {
        let signed = try sign(try Fixtures.data("unsigned.pdf"))
        // One byte before the string's "<" joins the gap; then one byte after its ">".
        for change in [{ (n: [Int]) in [n[0], n[1] - 1, n[2], n[3]] }, { (n: [Int]) in [n[0], n[1], n[2] + 1, n[3] - 1] }] {
            let report = try XCTUnwrap(Validator.validatePDF(try rewritingByteRange(signed, change)).first)
            XCTAssertFalse(report.contentIntact)
            XCTAssertFalse(report.signatureValid)
            XCTAssertTrue(report.details.contains { $0.contains("does not enclose a /Contents string") }, report.summary)
        }
        XCTAssertNil(Validator.signatureBytes(inGap: Data("<30 82 zz>".utf8)))
        XCTAssertNil(Validator.signatureBytes(inGap: Data("<308>".utf8)))
        XCTAssertNil(Validator.signatureBytes(inGap: Data(" <3082>".utf8)))
        XCTAssertEqual(Validator.signatureBytes(inGap: Data("<30 82\n01>".utf8)), Data([0x30, 0x82, 0x01]))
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
            let report = try XCTUnwrap(Validator.validatePDF(try rewritingByteRange(signed, change)).first)
            XCTAssertFalse(report.contentIntact)
            XCTAssertFalse(report.signatureValid)
            XCTAssertTrue(report.details.contains { $0.contains("does not fit the file") }, report.summary)
        }
        // Digits no integer holds: still one report, and it is not a valid one.
        let text = try XCTUnwrap(String(data: signed, encoding: .isoLatin1))
        let huge = text + "\n% /ByteRange [0 99999999999999999999999999 5 5]\n"
        let reports = Validator.validatePDF(try XCTUnwrap(huge.data(using: .isoLatin1)))
        XCTAssertEqual(reports.count, 2)
        XCTAssertFalse(reports.contains { $0.contentIntact && $0.signatureValid })
    }
}
