import XCTest
@testable import MoldSignKit

/// Numbers and references a file can put where the reader does arithmetic or follows them. Each of these ended
/// the process before (an integer overflow, a call that never returned); now the file is read another way or
/// refused as damaged. `spec/pdf/corpus` holds well-formed and plainly broken files; these are made to break a reader.
final class PDFHostileInputTests: XCTestCase {
    private static let largest = "9223372036854775807"

    private static func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

    /// zlib data made of one stored block: no compressor is needed to write it.
    private static func stored(_ data: [UInt8]) -> [UInt8] {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        let length = UInt16(data.count)
        var out: [UInt8] = [0x78, 0x01, 0x01, UInt8(length & 0xFF), UInt8(length >> 8), UInt8(~length & 0xFF), UInt8(~length >> 8)]
        out += data
        out += [UInt8(b >> 8), UInt8(b & 0xFF), UInt8(a >> 8), UInt8(a & 0xFF)]
        return out
    }

    private static let catalog = "<< /Type /Catalog /Pages 2 0 R >>"
    private static let pages = "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
    private static let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>"

    /// Three plain objects and a cross-reference stream (object 4) for them. `parameters` goes into the stream's
    /// dictionary; with `rows` each entry is written as a PNG row of kind "None", as a predictor expects.
    private static func withCrossReferenceStream(_ parameters: String, rows: Bool, length: String? = nil) -> Data {
        var out = bytes("%PDF-1.7\n")
        var offsets: [Int] = [0]
        for (number, body) in [(1, catalog), (2, pages), (3, page)] {
            offsets.append(out.count)
            out += bytes("\(number) 0 obj\n\(body)\nendobj\n")
        }
        offsets.append(out.count)
        var table: [UInt8] = []
        for (number, offset) in offsets.enumerated() {
            if rows { table.append(0) }
            table.append(number == 0 ? 0 : 1)
            table += [UInt8(offset >> 24 & 0xFF), UInt8(offset >> 16 & 0xFF), UInt8(offset >> 8 & 0xFF), UInt8(offset & 0xFF)]
            table += number == 0 ? [0xFF, 0xFF] : [0, 0]
        }
        let data = stored(table)
        out += bytes("4 0 obj\n<< /Type /XRef /Size 5 /W [1 4 2] /Root 1 0 R /Length \(length ?? String(data.count)) "
                     + "/Filter /FlateDecode \(parameters) >>\nstream\n")
        out += data
        out += bytes("\nendstream\nendobj\nstartxref\n\(offsets[4])\n%%EOF\n")
        return Data(out)
    }

    func testAnOrdinaryPredictorIsRead() throws {
        let plain = try PDFStructure(Self.withCrossReferenceStream("", rows: false))
        XCTAssertFalse(plain.rebuilt)
        XCTAssertTrue(plain.usesXRefStream)
        let predicted = try PDFStructure(Self.withCrossReferenceStream("/DecodeParms << /Predictor 12 /Columns 7 >>", rows: true))
        XCTAssertFalse(predicted.rebuilt, "the test's own file must be a valid one, or the cases below prove nothing")
        XCTAssertEqual(try predicted.object(3).dictValue?["/Type"]?.nameValue, "/Page")
    }

    func testPredictorNumbersThatDoNotFitAreNotMultiplied() throws {
        for parameters in [
            "/Predictor 12 /Columns 4611686018427387904 /Colors 4",
            "/Predictor 12 /Columns \(Self.largest)",
            "/Predictor 12 /Columns 7 /Colors \(Self.largest) /BitsPerComponent \(Self.largest)",
            "/Predictor 15 /Columns 1000000 /Colors 32 /BitsPerComponent 16",
        ] {
            // The table is unusable; the objects are still found by reading the file.
            let document = try PDFStructure(Self.withCrossReferenceStream("/DecodeParms << \(parameters) >>", rows: true))
            XCTAssertTrue(document.rebuilt, parameters)
            XCTAssertEqual(try document.object(3).dictValue?["/Type"]?.nameValue, "/Page", parameters)
        }
    }

    func testAStreamLengthThatDoesNotFitIsNotAddedToAnOffset() throws {
        // In the cross-reference stream itself: the data then ends at "endstream".
        let document = try PDFStructure(Self.withCrossReferenceStream("", rows: false, length: Self.largest))
        XCTAssertEqual(try document.object(3).dictValue?["/Type"]?.nameValue, "/Page")

        // In any stream of a file whose table is gone, where every object header is looked at.
        var pdf = TestPDF.build([(1, Self.catalog), (2, Self.pages), (3, Self.page),
                                 (4, "<< /Length \(Self.largest) >>\nstream\nabc\nendstream")], root: 1)
        let keyword = try XCTUnwrap(pdf.range(of: Data("startxref\n".utf8), options: .backwards))
        pdf.replaceSubrange(keyword.upperBound..<pdf.endIndex, with: Data("7\n%%EOF\n".utf8))
        let scanned = try PDFStructure(pdf)
        XCTAssertTrue(scanned.rebuilt)
        XCTAssertEqual(try scanned.object(3).dictValue?["/Type"]?.nameValue, "/Page")
    }

    func testObjectNumbersThatDoNotFitAreNotBelieved() throws {
        let good = TestPDF.build([(1, Self.catalog), (2, Self.pages), (3, Self.page)], root: 1)
        let text = try XCTUnwrap(String(data: good, encoding: .isoLatin1))

        // A table that starts at the largest number: the next entry's number would not fit.
        let table = try XCTUnwrap(text.replacingOccurrences(of: "xref\n0 4\n", with: "xref\n\(Self.largest) 4\n").data(using: .isoLatin1))
        XCTAssertNotEqual(table, good)
        let rebuilt = try PDFStructure(table)
        XCTAssertTrue(rebuilt.rebuilt)
        XCTAssertEqual(rebuilt.nextObjectNumber, 4)

        // A size that leaves no number for the signature's objects.
        let size = try XCTUnwrap(text.replacingOccurrences(of: "/Size 4 ", with: "/Size \(Self.largest) ").data(using: .isoLatin1))
        XCTAssertNotEqual(size, good)
        XCTAssertEqual(try PDFStructure(size).nextObjectNumber, 4)
        let signed = try TestPDF.sign(size)   // offline: a timestamp token from the fixtures
        XCTAssertEqual(Validator.validatePDF(signed).first?.contentIntact, true)

        // An object header with such a number in a file that has to be scanned.
        var scanned = good
        let keyword = try XCTUnwrap(scanned.range(of: Data("startxref\n".utf8), options: .backwards))
        scanned.replaceSubrange(keyword.upperBound..<scanned.endIndex, with: Data("7\n%%EOF\n\(Self.largest) 0 obj\n<< >>\nendobj\n".utf8))
        XCTAssertEqual(try PDFStructure(scanned).nextObjectNumber, 4)
    }

    func testNumbersAtTheLimitLeaveNoRoomAndAreRefused() throws {
        let good = TestPDF.build([(1, Self.catalog), (2, Self.pages), (3, Self.page)], root: 1)
        let text = try XCTUnwrap(String(data: good, encoding: .isoLatin1))
        // A size that is believed and leaves no number below the limit for the signature's objects.
        let full = try XCTUnwrap(text.replacingOccurrences(of: "/Size 4 ", with: "/Size \(PDFStructure.objectNumberLimit) ").data(using: .isoLatin1))
        XCTAssertNotEqual(full, good)
        XCTAssertThrowsError(try TestPDF.sign(full)) { error in
            XCTAssertEqual((error as? CardError)?.errorDescription, CardError.signFailed(PDFSigningFailure.damaged).errorDescription)
        }
    }

    func testAFieldNumberWithoutASuccessorIsNotContinued() throws {
        let pdf = TestPDF.build([
            (1, "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 5 0 R] /SigFlags 3 >> >>"), (2, Self.pages), (3, Self.page),
            (4, "<< /FT /Sig /T (Signature\(Self.largest)) /Type /Annot /Subtype /Widget /Rect [0 0 0 0] /P 3 0 R >>"),
            (5, "<< /FT /Sig /T (Signature7) /Type /Annot /Subtype /Widget /Rect [0 0 0 0] /P 3 0 R >>"),
        ], root: 1)
        let signed = try TestPDF.sign(pdf)
        XCTAssertTrue(TestPDF.update(signed, after: pdf).contains("/T(Signature8)"))
    }

    /// A name and a literal /ID with bytes above 0x7F come back as the bytes they were. Written as UTF-8 text
    /// each of them became two, which renamed the catalog's entry and changed the file's identifier.
    func testBytesAboveASCIIAreWrittenBackUnchanged() throws {
        let identifier = "(\u{80}\u{81}\u{FE}\u{FF} abc)"
        let pdf = TestPDF.build([(1, "<< /Type /Catalog /Pages 2 0 R /Caf\u{E9} (\u{E9}t\u{E9}) >>"), (2, Self.pages), (3, Self.page)],
                                root: 1, trailerExtra: "/ID [\(identifier)\(identifier)]")
        XCTAssertNotNil(pdf.range(of: Data([0x2F, 0x43, 0x61, 0x66, 0xE9, 0x20])), "the test file must hold the single byte")
        XCTAssertNil(pdf.range(of: Data([0xC2, 0x80])), "also in its trailer")
        let signed = try TestPDF.sign(pdf)
        let update = signed.dropFirst(pdf.count)
        XCTAssertNotNil(update.range(of: Data([0x2F, 0x43, 0x61, 0x66, 0xE9])), "/Caf\\xE9 in the rewritten catalog")
        XCTAssertNotNil(update.range(of: Data([0x28, 0xE9, 0x74, 0xE9, 0x29])), "its string value")
        XCTAssertNotNil(update.range(of: Data([0x28, 0x80, 0x81, 0xFE, 0xFF, 0x20, 0x61, 0x62, 0x63, 0x29])), "/ID in the new trailer")
        XCTAssertNil(update.range(of: Data([0xC3, 0xA9])), "no byte became two")
        XCTAssertNil(update.range(of: Data([0xC2, 0x80])))
        XCTAssertEqual(Validator.validatePDF(signed).first?.contentIntact, true)
    }

    func testADrawingWhoseArcCannotBeComputedIsRefused() {
        for path in ["M0 0 A 1 1 0 0 1 1e308 1e308", "M0 0 A 1e308 1e308 0 0 1 5 5", "M-1e308 -1e308 A 1 1 0 1 1 1e308 1e308"] {
            let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10'><path d='\(path)'/></svg>".utf8)
            // Refused or drawn: either way the converter returns.
            if let form = try? SVGEmblem.convert(svg) { XCTAssertFalse(form.content.contains("nan"), path) }
        }
        let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10'><path d='M0 0 A 1 1 0 0 1 1e308 1e308'/></svg>".utf8)
        XCTAssertThrowsError(try SVGEmblem.convert(svg))
        XCTAssertFalse(PDFStampEmblem.canUse(svg: svg))
    }

    /// The catalog lives in object stream 5, and so does object 6, which the stream names as its own /Filter:
    /// to read the stream the reader needs object 6, and to read object 6 it needs the stream.
    func testAFilterKeptInsideItsOwnObjectStreamEnds() {
        let members: [(Int, String)] = [(1, Self.catalog), (2, Self.pages), (3, Self.page), (6, "/FlateDecode")]
        var header = "", body = ""
        for (number, text) in members {
            header += "\(number) \(body.utf8.count) "
            body += text + " "
        }
        var out = Self.bytes("%PDF-1.7\n")
        let streamAt = out.count
        out += Self.bytes("5 0 obj\n<< /Type /ObjStm /N \(members.count) /First \(header.utf8.count) "
                          + "/Length \(header.utf8.count + body.utf8.count) /Filter 6 0 R >>\nstream\n\(header)\(body)\nendstream\nendobj\n")
        let tableAt = out.count
        func entry(_ kind: UInt8, _ second: Int, _ third: Int) -> [UInt8] {
            [kind, UInt8(second >> 24 & 0xFF), UInt8(second >> 16 & 0xFF), UInt8(second >> 8 & 0xFF), UInt8(second & 0xFF),
             UInt8(third >> 8 & 0xFF), UInt8(third & 0xFF)]
        }
        let table = entry(0, 0, 65535) + entry(2, 5, 0) + entry(2, 5, 1) + entry(2, 5, 2) + entry(0, 0, 0)
            + entry(1, streamAt, 0) + entry(2, 5, 3) + entry(1, tableAt, 0)
        out += Self.bytes("7 0 obj\n<< /Type /XRef /Size 8 /W [1 4 2] /Root 1 0 R /Length \(table.count) >>\nstream\n")
        out += table
        out += Self.bytes("\nendstream\nendobj\nstartxref\n\(tableAt)\n%%EOF\n")

        // Reaching this line is the test: the reader refused the file or read it another way, and returned.
        if let document = try? PDFStructure(Data(out)) {
            XCTAssertEqual(try? document.object(1).dictValue?["/Type"]?.nameValue, "/Catalog")
        }
    }
}
