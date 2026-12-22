import XCTest
@testable import MoldSignKit

/// Signs every file of spec/pdf/corpus (written by scripts/pdf-corpus.py) and compares with its manifest.
/// The Kotlin and C# cores run the same corpus.
///
/// `MSIGN_PDF_CORPUS_OUT=<folder>` keeps the signed files for scripts/pdf-corpus-verify.py, which reads them
/// with independent PDF libraries. `MSIGN_PDF_EXTRA=<folder>` signs further local PDFs into that folder too.
final class PDFCorpusTests: XCTestCase {
    private struct Expectation {
        let result: String
        let pages: Int
        let field: String
        let xref: String
        let stamp: Bool
    }

    private static let folder = VectorTests.repoRoot.appendingPathComponent("spec/pdf/corpus")

    private func manifest() throws -> [(name: String, expectation: Expectation)] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.folder.appendingPathComponent("manifest.json")))
        let files = try XCTUnwrap((json as? [String: Any])?["files"] as? [String: [String: Any]])
        return try files.keys.sorted().map { name in
            let entry = try XCTUnwrap(files[name])
            return (name, Expectation(result: entry["result"] as? String ?? "", pages: entry["pages"] as? Int ?? 0,
                                      field: entry["field"] as? String ?? "", xref: entry["xref"] as? String ?? "",
                                      stamp: entry["stamp"] as? Bool ?? false))
        }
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
        let files = try manifest()
        XCTAssertGreaterThanOrEqual(files.count, 40)
        for (name, expectation) in files {
            let original = try Data(contentsOf: Self.folder.appendingPathComponent("\(name).pdf"))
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
