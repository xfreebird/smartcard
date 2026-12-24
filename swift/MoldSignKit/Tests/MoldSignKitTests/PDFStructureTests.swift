import XCTest
@testable import MoldSignKit

/// Signs each PDF embedded in spec/pdf/corpus/manifest.json and checks the expected result.
/// The Kotlin and C# cores run the same corpus.
///
/// `MSIGN_PDF_CORPUS_OUT=<folder>` keeps the signed files for scripts/pdf-corpus-verify.py, which reads them
/// with independent PDF libraries. `MSIGN_PDF_EXTRA=<folder>` signs further local PDFs into that folder too.
final class PDFCorpusTests: XCTestCase {
    private struct Manifest: Decodable {
        let files: [String: Expectation]
    }

    private struct Expectation: Decodable {
        let pdfBase64: String
        let sha256: String
        let result: String
        let pages: Int
        let field: String
        let xref: String
        let stamp: Bool
    }

    private var output: URL? {
        ProcessInfo.processInfo.environment["MSIGN_PDF_CORPUS_OUT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func keep(_ data: Data, _ name: String) throws {
        guard let output else { return }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try data.write(to: output.appendingPathComponent(name))
    }

    private func timestamp() throws -> Data {
        let oid = DER.tlv(0x06, Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x02, 0x0E]))
        return DER.seq(oid + DER.tlv(0x31, try Fixtures.data("tstoken.der")))
    }

    /// A real key where the platform has one for tests, so the files also verify outside this package.
    private func sign(_ pdf: Data, appearance: PDFStampPlacement? = nil, reason: PDFSignatureReason = .standard) throws -> Data {
        #if canImport(Security)
        let identity = TestIdentity.shared
        return try PAdESSigner().signPDF(pdf, certDER: identity.certDER, tsaUnsignedAttr: timestamp(), appearance: appearance,
                                         reason: reason) { identity.sign(digestInfo: $0) }
        #else
        return try PAdESSigner().signPDF(pdf, certDER: Fixtures.dummySignerCert, tsaUnsignedAttr: timestamp(), appearance: appearance,
                                         reason: reason) { _ in Data(repeating: 0xAB, count: 512) }
        #endif
    }

    /// Field names of the document's form, read the way a viewer would: through the cross-reference data.
    private func fieldNames(_ document: PDFStructure) throws -> [String] {
        var form = try document.resolve(document.catalog()["/AcroForm"])?.dictValue
        if form == nil { form = try document.resolve(document.catalog()["/Acro#46orm"])?.dictValue }
        var names: [String] = []
        var pending = try document.resolve(form?["/Fields"])?.arrayValue ?? []
        var steps = 0
        while let item = pending.popLast(), steps < 1000 {
            steps += 1
            guard let field = try document.resolve(item)?.dictValue else { continue }
            if let name = try document.resolve(field["/T"])?.textValue { names.append(name) }
            pending += try document.resolve(field["/Kids"])?.arrayValue ?? []
        }
        return names
    }

    private func check(_ signed: Data, original: Data, name: String, expectation: Expectation, field: String,
                       signatures: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(signed.prefix(original.count), original, "\(name): the original bytes must stay", file: file, line: line)
        let document = try PDFStructure(signed)
        XCTAssertFalse(document.rebuilt, "\(name): the signed file must have sound cross-references", file: file, line: line)
        XCTAssertFalse(document.isEncrypted, file: file, line: line)
        let names = try fieldNames(document)
        XCTAssertTrue(names.contains(field), "\(name): field \(field) in \(names)", file: file, line: line)
        if expectation.stamp {
            XCTAssertEqual(StampPDF.pageCount(signed), expectation.pages, "\(name): pages", file: file, line: line)
        }
        let reports = Validator.validatePDF(signed)
        XCTAssertEqual(reports.count, signatures, "\(name): signatures found", file: file, line: line)
        XCTAssertTrue(reports.allSatisfy(\.contentIntact), "\(name): \(reports.map(\.summary))", file: file, line: line)
        #if canImport(Security)
        XCTAssertTrue(reports.allSatisfy(\.signatureValid), "\(name): \(reports.map(\.summary))", file: file, line: line)
        #endif
        // Every object the update wrote is where its cross-reference entry says.
        for (number, location) in document.locations {
            guard case .offset(let offset, _) = location, offset + document.origin >= original.count else { continue }
            var parser = PDFParser(document.bytes, at: offset)
            XCTAssertEqual(try parser.indirectObject().number, number, "\(name): object \(number)", file: file, line: line)
        }
    }

    func testEveryCorpusFileSignsOrFailsAsTheManifestSays() throws {
        let url = VectorTests.repoRoot.appendingPathComponent("spec/pdf/corpus/manifest.json")
        let files = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url)).files
        XCTAssertEqual(files.count, 44)
        for (name, expectation) in files.sorted(by: { $0.key < $1.key }) {
            // A corrupt fixture must fail even when the PDF is supposed to be damaged.
            let original = try XCTUnwrap(Data(base64Encoded: expectation.pdfBase64), name)
            guard original.base64EncodedString() == expectation.pdfBase64,
                  original.sha256().hexString.lowercased() == expectation.sha256 else {
                XCTFail("\(name): invalid PDF encoding or checksum")
                continue
            }
            switch expectation.result {
            case "signed":
                let signed: Data
                do { signed = try sign(original) } catch { XCTFail("\(name): \(error)"); continue }
                try keep(signed, "\(name).signed.pdf")
                try check(signed, original: original, name: name, expectation: expectation, field: expectation.field, signatures: 1)
                let appended = String(data: signed.dropFirst(original.count), encoding: .isoLatin1) ?? ""
                XCTAssertEqual(appended.contains("/Type/XRef") ? "stream" : "table", expectation.xref, "\(name): cross-reference form")
                XCTAssertTrue(appended.hasSuffix("%%EOF\n"), name)

                // A second signature keeps the first one valid and takes the next name.
                let next = "Signature\((Int(expectation.field.dropFirst(9)) ?? 0) + 1)"
                let twice = try sign(signed, reason: .approved)
                try keep(twice, "\(name).twice.pdf")
                try check(twice, original: signed, name: "\(name) twice", expectation: expectation, field: next, signatures: 2)

                let placement = PDFStampPlacement(allPages: true, language: .ro)
                XCTAssertEqual(StampPDF.canApply(placement, to: original), expectation.stamp, name)
                if expectation.stamp {
                    let stamped: Data
                    do { stamped = try sign(original, appearance: placement, reason: .endorsed) } catch { XCTFail("\(name) stamp: \(error)"); continue }
                    try keep(stamped, "\(name).stamped.pdf")
                    try check(stamped, original: original, name: "\(name) stamped", expectation: expectation, field: expectation.field, signatures: 1)
                    let document = try PDFStructure(stamped)
                    for page in try StampPDF.pages(document, catalog: document.catalog()) {
                        XCTAssertFalse((try document.resolve(page.dict["/Annots"])?.arrayValue ?? []).isEmpty, "\(name): page \(page.number) has the stamp")
                    }
                } else {
                    XCTAssertThrowsError(try sign(original, appearance: placement), name)
                }
            case "encrypted", "damaged":
                let message = expectation.result == "encrypted" ? PDFSigningFailure.encrypted : PDFSigningFailure.damaged
                XCTAssertThrowsError(try PAdESSigner().signPDF(original, certDER: Fixtures.dummySignerCert, tsaUnsignedAttr: Data()) { _ in
                    XCTFail("\(name): nothing may be signed")
                    return Data(repeating: 0xAB, count: 512)
                }, name) { error in
                    guard case CardError.signFailed(let text) = error else { return XCTFail("\(name): \(error)") }
                    XCTAssertEqual(text, message, name)
                }
                XCTAssertFalse(StampPDF.canApply(.init(), to: original), name)
            default:
                XCTFail("\(name): unknown result \(expectation.result)")
            }
        }
    }

    func testMixedPageStampKeepsItsProportionsAfterSigning() throws {
        let url = VectorTests.repoRoot.appendingPathComponent("spec/pdf/corpus/manifest.json")
        let files = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url)).files
        let name = "pages-nested-rotated"
        let fixture = try XCTUnwrap(files[name])
        let original = try XCTUnwrap(Data(base64Encoded: fixture.pdfBase64))
        var placement = PDFStampPlacement(allPages: true, language: .en)
        placement.preservesArtworkAspectRatio = true
        let signed = try sign(original, appearance: placement.bound(to: original))
        try check(signed, original: original, name: name, expectation: fixture, field: fixture.field, signatures: 1)
        let document = try PDFStructure(signed)
        for page in try StampPDF.pages(document, catalog: document.catalog()) {
            let annotations = try XCTUnwrap(document.resolve(page.dict["/Annots"])?.arrayValue)
            let annotation = try XCTUnwrap(document.resolve(annotations.first)?.dictValue)
            let rect = try XCTUnwrap(document.resolve(annotation["/Rect"])?.arrayValue).compactMap { $0.doubleValue }
            guard rect.count == 4 else { return XCTFail("Missing stamp rectangle") }
            let w = rect[2] - rect[0], h = rect[3] - rect[1]
            XCTAssertEqual(page.rotation % 180 == 0 ? w / h : h / w, 2.5, accuracy: 0.00001)
        }
        try keep(signed, "mixed-page-layout.stamped.pdf")
    }

    /// Local files that cannot be committed (documents of third parties): they must sign and keep their pages.
    func testExtraLocalFilesSign() throws {
        guard let extra = ProcessInfo.processInfo.environment["MSIGN_PDF_EXTRA"] else { throw XCTSkip("no MSIGN_PDF_EXTRA folder") }
        let folder = URL(fileURLWithPath: extra, isDirectory: true)
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where url.pathExtension.lowercased() == "pdf" {
            let original = try Data(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            let signed = try sign(original)
            try keep(signed, "extra-\(name).signed.pdf")
            let reports = Validator.validatePDF(signed)
            XCTAssertTrue(reports.last?.contentIntact == true, "\(name): \(reports.map(\.summary))")
            XCTAssertFalse(try PDFStructure(signed).rebuilt, name)
            if StampPDF.canApply(.init(), to: original) {
                try keep(try sign(original, appearance: .init(language: .ro), reason: .approved), "extra-\(name).stamped.pdf")
            }
        }
    }
}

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
