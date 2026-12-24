import XCTest
@testable import MoldSignKit

/// What `Validator.validatePDF` requires of a signature's `/ByteRange` before it calls the content intact
/// (docs/05-offline-validation.md): it starts at the beginning of the file, lies inside it, leaves out exactly
/// one hexadecimal string that follows a `/Contents` key and holds the signature, and the signature that
/// reaches furthest ends at the end of the file.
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
        // Padded by hand: "%010d" takes 32 bits and would write another number for one above them.
        let padded: [String] = changed.dropFirst().map { number in
            let digits = String(number)
            return String(repeating: "0", count: max(0, 10 - digits.count)) + digits
        }
        let written: String = "\(changed[0]) " + padded.joined(separator: " ") + " "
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
        XCTAssertTrue(Validator.followsContentsKey(Data("<< /Contents \n <30>".utf8), at: 15), "white space, as iText writes it")
        XCTAssertFalse(Validator.followsContentsKey(Data("<< /Reason <30>".utf8), at: 11))
        XCTAssertFalse(Validator.followsContentsKey(Data("<30>".utf8), at: 0))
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
        // Numbers written after the file, in a comment. Each is a report that is not valid, and none of them
        // becomes "the signature that reaches furthest": the real one still answers for the bytes after it.
        let text = try XCTUnwrap(String(data: signed, encoding: .isoLatin1))
        let tails: [(String, String)] = [
            ("\n% /ByteRange [0 99999999999999999999999999 5 5]\n", "cannot be read"),            // no integer holds it
            ("\n% /ByteRange [0 5 10 9223372036854775807]\n", "does not fit the file"),          // adding it would overflow
            ("\n% /ByteRange [0 5 9223372036854775807 9223372036854775807]\n", "does not fit the file"),
        ]
        for (tail, reason) in tails {
            let reports = Validator.validatePDF(try XCTUnwrap((text + tail).data(using: .isoLatin1)))
            XCTAssertEqual(reports.count, 2, tail)
            XCTAssertFalse(reports[0].contentIntact, "the bytes after the signature are not covered")
            XCTAssertTrue(reports[0].details.contains { $0.contains("\(tail.utf8.count) bytes after the signed range are not covered") }, reports[0].summary)
            XCTAssertFalse(reports[1].contentIntact)
            XCTAssertFalse(reports[1].signatureValid)
            XCTAssertTrue(reports[1].details.contains { $0.contains(reason) }, reports[1].summary)
        }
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
