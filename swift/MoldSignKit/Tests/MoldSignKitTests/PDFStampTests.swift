import XCTest
@testable import MoldSignKit

final class PDFStampTests: XCTestCase {
    /// Runs the stamp code against `source` the way the signer does; returns the field and the further objects.
    private func stamp(_ placement: PDFStampPlacement, holder: String = "Ion Popescu", reason: String = PDFSignatureReason.standardText,
                       source: Data? = nil, date: Date = Date(timeIntervalSince1970: 0)) throws -> (field: String, chunks: [(Int, String)]) {
        let document = try PDFStructure(source ?? pdf)
        var update = PDFIncrement(document)
        let signature = try update.allocate(), field = try update.allocate()
        let result = try StampPDF.appearance(document: document, catalog: document.catalog(), update: &update, field: field,
            signature: signature, name: "Signature1", placement: placement, reason: reason, holder: holder, date: date)
        return (result.0, result.1)
    }

    private func text(_ chunks: [(Int, String)]) -> String {
        chunks.map { "\($0.0) 0 obj \($0.1)" }.joined(separator: "\n")
    }

    func testLocalizedStampUsesSupportedFontAndKeepsLanguageWhenCopied() throws {
        XCTAssertEqual(PDFStampLanguage(localeIdentifier: "ru-RU"), .ru)
        XCTAssertEqual(PDFStampLanguage(localeIdentifier: "en_US"), .en)
        XCTAssertEqual(PDFStampLanguage(localeIdentifier: "fr-FR"), .ro)
        let date = Date(timeIntervalSince1970: 0)
        for language in PDFStampLanguage.allCases {
            let placement = PDFStampPlacement(language: language)
            XCTAssertEqual(placement.resized(corner: 3, dx: 0.1, dy: 0).bound(to: Data()).language, language)
            let lines = language.lines(holder: "Ștefan Иванов", date: date)
            XCTAssertEqual(lines.count, 6)
            XCTAssertTrue(lines[0].contains("Ștefan Иванов"))
            XCTAssertTrue(lines[2].contains("MoldSign Signature"))
            // Rendering all languages and every preset reason exercises the embedded font's glyph coverage.
            for reason in PDFSignatureReason.presets {
                let chunks = try stamp(placement, holder: "Ștefan Иванов", reason: reason.text(language)).chunks
                XCTAssertTrue(text(chunks).contains("/ToUnicode"))
            }
        }
        XCTAssertEqual(PDFStampLanguage.ro.lines(holder: "Ion", date: date).last, "Semnat cu eSemnBun")
        XCTAssertEqual(PDFStampLanguage.en.lines(holder: "Ion", date: date).last, "Signed with eSemnBun")
        XCTAssertEqual(PDFStampLanguage.ru.lines(holder: "Ion", date: date).last, "Подписано с eSemnBun")
    }

    func testReasonPresetsCustomTextAndStoredForm() {
        XCTAssertEqual(PDFSignatureReason.standard.text(.ro), "MoldSign Signature")
        XCTAssertEqual(PDFSignatureReason.approved.text(.ro), "Aprobat")
        XCTAssertEqual(PDFSignatureReason.endorsed.text(.ro), "Avizat")
        XCTAssertEqual(PDFSignatureReason.approved.text(.en), "Approved")
        XCTAssertEqual(PDFSignatureReason.endorsed.text(.ru), "Согласовано")
        XCTAssertEqual(PDFSignatureReason.custom("  Verificat\njuridic ").text(.en), "Verificat juridic")
        XCTAssertEqual(PDFSignatureReason.custom("   ").text(.ro), "MoldSign Signature")
        XCTAssertEqual(PDFSignatureReason.custom(String(repeating: "a", count: 200)).text(.ro).count, PDFSignatureReason.maximumLength)
        for reason in PDFSignatureReason.presets + [.custom("Verificat: da")] {
            XCTAssertEqual(PDFSignatureReason(storedValue: reason.storedValue), reason)
        }
        XCTAssertEqual(PDFSignatureReason(storedValue: nil), .standard)
        XCTAssertEqual(PDFSignatureReason(storedValue: "unknown"), .standard)
        let lines = PDFStampLanguage.ro.lines(holder: "Ion", date: Date(timeIntervalSince1970: 0), reason: "Aprobat", showsAppName: false)
        XCTAssertEqual(lines.count, 5)
        XCTAssertEqual(lines[2], "Motiv: Aprobat")
        XCTAssertEqual(lines.last, "MOLDOVA EUROPEANĂ")
    }

    func testPageListsParseLikeAPrintDialog() {
        XCTAssertEqual(PDFStampPages.parse("1, 3, 5-7", pageCount: 9), [0, 2, 4, 5, 6])
        XCTAssertEqual(PDFStampPages.parse("3;1;1", pageCount: 3), [0, 2])
        XCTAssertEqual(PDFStampPages.parse(" 2 – 3 ", pageCount: 3), [1, 2])
        for bad in ["", "0", "4", "2-1", "1-", "-2", "a", "1,,x", "1.5", "１"] {
            XCTAssertNil(PDFStampPages.parse(bad, pageCount: 3), bad)
        }
        XCTAssertEqual(PDFStampPages.text([6, 0, 2, 4, 5, 2]), "1, 3, 5-7")
        XCTAssertEqual(PDFStampPages.text([]), "")
        let placement = PDFStampPlacement(page: 4).selecting(pages: [6, 2, 4], preferred: 4)
        XCTAssertEqual(placement.page, 4)
        XCTAssertEqual(placement.otherPages, [2, 6])
        XCTAssertEqual(placement.stampedPages(pageCount: 9), [4, 2, 6])
        XCTAssertEqual(PDFStampPlacement(page: 4).selecting(pages: [6, 2], preferred: 4).page, 2)
        XCTAssertEqual(PDFStampPlacement(page: 1, allPages: true).stampedPages(pageCount: 3), [1, 0, 2])
    }

    func testCornerResizeKeepsOppositeCornerAndProportionsInsidePage() throws {
        let start = PDFStampPlacement(x: 0.2, y: 0.3, width: 0.4, height: 0.16)
        for corner in 0..<4 {
            for delta in [-100.0, -0.05, 0.05, 100.0] {
                let resized = start.resized(corner: corner, dx: delta, dy: delta)
                XCTAssertNoThrow(try resized.validate())
                XCTAssertEqual(resized.height / resized.width, 0.4, accuracy: 0.000001)
                XCTAssertEqual(corner % 2 == 1 ? resized.x : resized.x+resized.width,
                               corner % 2 == 1 ? start.x : start.x+start.width, accuracy: 0.000001)
                XCTAssertEqual(corner >= 2 ? resized.y : resized.y+resized.height,
                               corner >= 2 ? start.y : start.y+start.height, accuracy: 0.000001)
            }
        }
    }

    // Page order deliberately differs from object order; crop/rotation are inherited.
    private let pdf = TestPDF.build([
        (1, "<< /Type /Pages /Kids [3 0 R 2 0 R] /Count 2 /MediaBox [0 0 600 800] /CropBox [20 30 520 730] /Rotate 90 >>"),
        (2, "<< /Type /Page /Parent 1 0 R /Rotate 0 /Annots [] >>"),
        (3, "<< /Type /Page /Parent 1 0 R /Annots 7 0 R /Private (keep \\(text\\) /Annots [999 0 R]) >>"),
        (7, "[8 0 R]"),
        (8, "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] >>"),
        (9, "<< /Type /Catalog /Pages 1 0 R >>"),
    ], root: 9)

    func testPageTreeOrderAndInheritedGeometry() throws {
        let document = try PDFStructure(pdf)
        let pages = try StampPDF.pages(document, catalog: document.catalog())
        XCTAssertEqual(pages.map(\.number), [3, 2])
        XCTAssertEqual(pages.map(\.rotation), [90, 0])
        XCTAssertEqual(pages[0].box, [20, 30, 520, 730])
        XCTAssertEqual(StampPDF.pageCount(pdf), 2)
        XCTAssertTrue(StampPDF.canApply(.init(page: 1), to: pdf))
        XCTAssertFalse(StampPDF.canApply(.init(page: 2), to: pdf))
        XCTAssertFalse(StampPDF.canApply(.init(page: 0, otherPages: [5]), to: pdf))
    }

    func testAllPagesHasOneSignatureWidgetAndLinkBackFromCopies() throws {
        let chunks = try stamp(.init(allPages: true, x: 0.1, y: 0.2, width: 0.4, height: 0.1, emblem: .none),
                               holder: "Ștefan Țurcanu Иванов").chunks
        let update = text(chunks)
        let forms = TestPDF.hexStreams(update).filter { $0.hasPrefix("q 0.65 G") }.joined()
        XCTAssertFalse(forms.contains(" re f"), "The stamp must not paint an opaque background")
        XCTAssertTrue(forms.contains("0.5 10 174.00000 21 re S"))
        XCTAssertEqual(update.components(separatedBy: "/Subtype /Widget").count - 1, 1)
        XCTAssertEqual(update.components(separatedBy: "/Subtype /Stamp").count - 1, 1)
        XCTAssertTrue(update.contains("/Dest [3 0 R /FitR 120.00000 100.00000 170.00000 380.00000]"))
        XCTAssertTrue(update.contains("/Annots[8 0 R "))
        XCTAssertTrue(update.contains("/Private(keep \\(text\\) /Annots [999 0 R])"))
        XCTAssertTrue(update.contains("/Matrix [0 1 -1 0 96 0]"))
    }

    func testOnePageDoesNotTouchOtherPages() throws {
        let (field, chunks) = try stamp(.init(page: 1))
        XCTAssertTrue(field.contains("/V \(try PDFStructure(pdf).nextObjectNumber) 0 R"))
        XCTAssertTrue(chunks.contains { $0.0 == 2 })
        XCTAssertFalse(chunks.contains { $0.0 == 3 })
        XCTAssertFalse(text(chunks).contains("/Subtype /Stamp"))
    }

    func testChosenPagesGetCopiesAndTheOthersStayUntouched() throws {
        let pages = (0..<5).map { (10 + $0, "<< /Type /Page /Parent 1 0 R >>") }
        let source = TestPDF.build([(1, "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /Count 5 /MediaBox [0 0 600 800] >>")]
            + pages + [(20, "<< /Type /Catalog /Pages 1 0 R >>")], root: 20)
        let placement = PDFStampPlacement().selecting(pages: [4, 1, 3], preferred: 3)
        let chunks = try stamp(placement, source: source).chunks
        let update = text(chunks)
        XCTAssertEqual(Set(chunks.map(\.0)).intersection(10...14), [11, 13, 14])
        XCTAssertEqual(update.components(separatedBy: "/Subtype /Widget").count - 1, 1)
        XCTAssertEqual(update.components(separatedBy: "/Subtype /Stamp").count - 1, 2)
        XCTAssertEqual(update.components(separatedBy: "/Subtype /Link").count - 1, 2)
        XCTAssertTrue(update.contains("/Subtype /Widget /Parent"))
        XCTAssertTrue(update.contains("/Dest [13 0 R /FitR"), "copies link to the page that carries the signature")
    }

    func testEmblemAndAppLineAreOptional() throws {
        let plain = text(try stamp(.init(emblem: .none)).chunks)
        XCTAssertFalse(plain.contains("/XObject << /E"))
        XCTAssertEqual(TestPDF.hexStreams(plain).filter { $0.hasPrefix("q 0.65 G") }.first?.components(separatedBy: " Tj ET").count, 7)

        let arms = text(try stamp(.init()).chunks)
        XCTAssertTrue(arms.contains("/XObject << /E"))
        let content = try XCTUnwrap(TestPDF.hexStreams(arms).first { $0.hasPrefix("q 0.65 G") })
        XCTAssertTrue(content.contains("/E Do"))
        XCTAssertTrue(content.contains("0.5 10 168.00000 21 re S"), "the outlined label stops before the emblem")

        let short = text(try stamp(.init(emblem: .none, showsAppName: false)).chunks)
        XCTAssertEqual(TestPDF.hexStreams(short).filter { $0.hasPrefix("q 0.65 G") }.first?.components(separatedBy: " Tj ET").count, 6)

        let custom = Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 20'><rect width='10' height='20' fill='#ff0000'/></svg>".utf8)
        XCTAssertTrue(PDFStampEmblem.canUse(svg: custom))
        let own = text(try stamp(.init(emblem: .svg(custom))).chunks)
        XCTAssertTrue(own.contains("/BBox [0 0 10.00000 20.00000]"))
        XCTAssertTrue(own.contains("1 0 0 rg"))
        XCTAssertThrowsError(try stamp(.init(emblem: .svg(Data("<svg><text>x</text></svg>".utf8)))))
    }

    func testCommandLineOptionsBecomeAReasonAndAPlacement() throws {
        let pages = (0..<5).map { (10 + $0, "<< /Type /Page /Parent 1 0 R >>") }
        let source = TestPDF.build([(1, "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /Count 5 /MediaBox [0 0 600 800] >>")]
            + pages + [(20, "<< /Type /Catalog /Pages 1 0 R >>")], root: 20)
        func options(_ words: [String]) throws -> (PDFSigningOptions, [String]) {
            var arguments = ["esemnbun", "sign", "in.pdf"] + words
            let parsed = try PDFSigningOptions(arguments: &arguments, document: source) { name in
                guard name == "logo.svg" else { throw CocoaError(.fileNoSuchFile) }
                return Data("<svg viewBox='0 0 4 4'><circle cx='2' cy='2' r='2'/></svg>".utf8)
            }
            return (parsed, arguments)
        }
        var (parsed, rest) = try options(["out.pdf"])
        XCTAssertEqual(parsed.reason, .standard)
        XCTAssertNil(parsed.stamp)
        XCTAssertEqual(rest, ["esemnbun", "sign", "in.pdf", "out.pdf"])

        (parsed, rest) = try options(["--reason", "Approved", "--stamp", "2,4-5", "--stamp-at", "0.5, 0.1,0.3", "out.pdf",
                                      "--stamp-emblem", "logo.svg", "--stamp-language", "RU", "--stamp-no-app-name"])
        XCTAssertEqual(rest, ["esemnbun", "sign", "in.pdf", "out.pdf"])
        XCTAssertEqual(parsed.reason, .approved)
        let stamp = try XCTUnwrap(parsed.stamp)
        XCTAssertEqual(stamp.page, 1)
        XCTAssertEqual(stamp.otherPages, [3, 4])
        XCTAssertEqual([stamp.x, stamp.y, stamp.width], [0.5, 0.1, 0.3])
        XCTAssertEqual(stamp.height, 0.3 * 600 / 800 * 96 / 240, accuracy: 1e-9)
        XCTAssertEqual(stamp.language, .ru)
        XCTAssertFalse(stamp.showsAppName)
        guard case .svg = stamp.emblem else { return XCTFail("the file is the emblem") }
        XCTAssertNoThrow(try stamp.validate(document: source), "bound to the document it was made for")

        XCTAssertEqual(try options(["--reason", "Verificat juridic"]).0.reason, .custom("Verificat juridic"))
        XCTAssertTrue(try XCTUnwrap(options(["--stamp", "all", "--stamp-emblem", "none"]).0.stamp).allPages)
        XCTAssertEqual(try options(["--stamp", "last"]).0.stamp?.page, 4)
        for bad in [["--stamp", "6"], ["--stamp", "x"], ["--stamp"], ["--stamp-at", "0.1,0.1"], ["--stamp", "1", "--stamp-at", "2,0"],
                    ["--stamp", "1", "--stamp-at", "0.1"], ["--stamp", "1", "--stamp-emblem", "missing.svg"],
                    ["--stamp", "1", "--stamp-language", "fr"], ["--reason"], ["--stamp-no-app-name"]] {
            XCTAssertThrowsError(try options(bad), "\(bad)") { XCTAssertTrue($0 is PDFSigningOptions.Invalid, "\($0)") }
        }
        XCTAssertEqual(PDFStampDocument.pageSizes(pdf)?.map(\.width), [700, 500], "rotation swaps the first page's sides")
        XCTAssertNil(PDFStampDocument.pageSizes(Data("not a pdf".utf8)))
    }

    /// `--stamp-at`: every field is a number, and what was asked for is checked, never moved.
    func testAStampPositionWithAnEmptyFieldIsRefused() throws {
        let source = TestPDF.build([(1, "<< /Type /Pages /Kids [10 0 R] /Count 1 /MediaBox [0 0 600 800] >>"),
                                    (10, "<< /Type /Page /Parent 1 0 R >>"), (20, "<< /Type /Catalog /Pages 1 0 R >>")], root: 20)
        func stamp(at position: String) throws -> PDFStampPlacement? {
            var arguments = ["esemnbun", "sign", "in.pdf", "--stamp", "1", "--stamp-at", position]
            return try PDFSigningOptions(arguments: &arguments, document: source) { _ in Data() }.stamp
        }
        for bad in ["0.1,,0.3", ",0.1,0.3", "0.1,0.2,", ",", "0.1,", "0.1,0.2,0.3,0.4", "a,b", "0.1;0.2", " "] {
            XCTAssertThrowsError(try stamp(at: bad), "\"\(bad)\"") { XCTAssertTrue($0 is PDFSigningOptions.Invalid, "\($0)") }
        }
        let placed = try XCTUnwrap(stamp(at: " 0.1 , 0.2 "))
        XCTAssertEqual([placed.x, placed.y, placed.width], [0.1, 0.2, 0.4])
        // Asked for and outside the page: refused, not moved.
        XCTAssertThrowsError(try stamp(at: "0.1,0.95"))
        XCTAssertThrowsError(try stamp(at: "0.7,0.1"))
        XCTAssertThrowsError(try stamp(at: "-0.1,0.1"))
    }

    /// Without `--stamp-at` the stamp has to fit whatever the page: the default place passed the bottom edge of
    /// a 16:9 page (0.72 + 0.4 × 16/9 × 96/240 > 1) and `sign --stamp last` was refused.
    func testTheDefaultStampPlaceFitsAWidePage() throws {
        func stamp(width: Int, height: Int, extra: [String] = []) throws -> PDFStampPlacement {
            let source = TestPDF.build([(1, "<< /Type /Pages /Kids [10 0 R] /Count 1 /MediaBox [0 0 \(width) \(height)] >>"),
                                        (10, "<< /Type /Page /Parent 1 0 R >>"), (20, "<< /Type /Catalog /Pages 1 0 R >>")], root: 20)
            var arguments = ["esemnbun", "sign", "in.pdf", "--stamp", "last"] + extra
            let options = try PDFSigningOptions(arguments: &arguments, document: source) { _ in Data() }
            let placement = try XCTUnwrap(options.stamp)
            XCTAssertNoThrow(try placement.validate(document: source))
            XCTAssertNoThrow(try PAdESSigner().signPDF(source, certDER: Fixtures.dummySignerCert, tsaUnsignedAttr: Data(),
                                                       appearance: placement) { _ in Data(repeating: 0xAB, count: 512) },
                             "\(width)x\(height)")
            return placement
        }
        let upright = try stamp(width: 595, height: 842)
        XCTAssertEqual([upright.x, upright.y, upright.width], [0.06, 0.72, 0.4], "an upright page keeps the default place")
        XCTAssertEqual(upright.height, 0.4 * 595 / 842 * 96 / 240, accuracy: 1e-9)

        let slide = try stamp(width: 1920, height: 1080)
        XCTAssertEqual([slide.x, slide.width], [0.06, 0.4])
        XCTAssertEqual(slide.height, 0.4 * 16 / 9 * 96 / 240, accuracy: 1e-9)
        XCTAssertEqual(slide.y, 1 - slide.height - 0.06 * 16 / 9, accuracy: 1e-9, "as far from the bottom as from the left side")
        XCTAssertLessThanOrEqual(slide.y + slide.height, 1)

        let landscape = try stamp(width: 842, height: 595)
        XCTAssertLessThanOrEqual(landscape.y + landscape.height, 1)
        XCTAssertEqual(landscape.y, 0.72, "it fits: nothing moves")

        let banner = try stamp(width: 3000, height: 400)   // taller than the page at the default width
        XCTAssertEqual(banner.height, 1, accuracy: 1e-9)
        XCTAssertEqual(banner.y, 0, accuracy: 1e-9)
        XCTAssertEqual(banner.width, 400.0 / 3000 * 240 / 96, accuracy: 1e-9, "narrower, in the stamp's own shape")
        XCTAssertLessThanOrEqual(banner.x + banner.width, 1)

        // The same slide with a place asked for: checked as it is.
        XCTAssertThrowsError(try stamp(width: 1920, height: 1080, extra: ["--stamp-at", "0.06,0.72"]))
        XCTAssertEqual(try stamp(width: 1920, height: 1080, extra: ["--stamp-at", "0.06,0.5"]).y, 0.5)
    }

    func testInvalidPlacementAndUnsupportedTreesFailBeforeSignature() throws {
        for placement in [PDFStampPlacement(page: 8), .init(x: -.infinity), .init(x: 0.9, width: 0.4), .init(otherPages: [9]), .init(otherPages: [-1])] {
            XCTAssertThrowsError(try stamp(placement))
        }
        let loop = TestPDF.build([(1, "<< /Type /Pages /Kids [1 0 R] >>"), (2, "<< /Type /Catalog /Pages 1 0 R >>")], root: 2)
        XCTAssertNil(StampPDF.pageCount(loop))
        let certified = TestPDF.build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"),
            (3, "<< /Type /Page /Parent 1 0 R >>"), (2, "<< /Type /Catalog /Pages 1 0 R /Perms << >> >>")], root: 2)
        XCTAssertThrowsError(try stamp(.init(), source: certified))
    }
    func testBridgePreviewIsOptionalAndReusedOnlyWithinSiteCardBatch() throws {
        let server = MoldSignServer()
        let data = try Fixtures.data("unsigned.pdf")
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: "document.pdf",
                                    format: "PAdES-T", pinIncluded: false)
        XCTAssertNil(try server.stampPlacement(request, data, batch: "batch"))
        var prompts = 0
        server.previewPDF = { _, _ in prompts += 1; return .proceed(.init()) }
        XCTAssertNotNil(try server.stampPlacement(request, data, batch: "batch"))
        XCTAssertNotNil(try server.stampPlacement(request, data, batch: "batch"))
        XCTAssertEqual(prompts, 1)
        let other = BridgeRequest(origin: "https://other.gov.md", operation: .signData, documentName: "document.pdf",
                                  format: "PAdES-T", pinIncluded: false)
        _ = try server.stampPlacement(other, data, batch: "batch")
        XCTAssertEqual(prompts, 2)
        server.previewPDF = { _, _ in .cancel }
        XCTAssertThrowsError(try server.stampPlacement(request, data, batch: "another"))
    }

    func testDocumentBindingRejectsChangedBytes() throws {
        let data = Data("original".utf8)
        let placement = PDFStampPlacement().bound(to: data)
        XCTAssertNoThrow(try placement.validate(document: data))
        XCTAssertThrowsError(try placement.validate(document: Data("changed".utf8)))
    }


    /// The editor's preview is the stamp itself: one page of 240 × 96 drawn by the signing code.
    func testThePreviewIsAOnePagePDFOfTheStamp() throws {
        var placement = PDFStampPlacement()
        placement.language = .ro
        placement.reason = .approved
        let withArms = try StampPDF.preview(placement: placement, holder: "ION EXEMPLU", date: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(StampPDF.pageCount(withArms), 1)
        XCTAssertEqual(try StampPDF.pages(PDFStructure(withArms), catalog: PDFStructure(withArms).catalog())[0].box, [0, 0, 240, 96])
        XCTAssertTrue(String(decoding: withArms, as: UTF8.self).contains("/XObject << /E"))
        placement.emblem = .none
        placement.showsAppName = false
        let plain = try StampPDF.preview(placement: placement, holder: "ION EXEMPLU")
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("/XObject << /E"))
        XCTAssertLessThan(plain.count, withArms.count)
        placement.emblem = .svg(Data("<svg><text>no</text></svg>".utf8))
        XCTAssertThrowsError(try StampPDF.preview(placement: placement, holder: "ION EXEMPLU"))
        if let folder = ProcessInfo.processInfo.environment["MSIGN_PDF_CORPUS_OUT"] {
            // In a folder of its own: the folder itself holds signed files only, which the outside check expects.
            let preview = URL(fileURLWithPath: folder).appendingPathComponent("preview")
            try FileManager.default.createDirectory(at: preview, withIntermediateDirectories: true)
            try withArms.write(to: preview.appendingPathComponent("stamp-preview.pdf"))
        }
    }

    /// The same stamp on every queued file: a shorter document keeps the pages it has.
    func testAStampMadeOnOneDocumentFitsAnother() {
        var first = PDFStampPlacement(page: 4)
        first.documentSHA256 = "ab"
        let made = first.selecting(pages: [4, 5, 6], preferred: 4)
        let wide = made.fitted(pageCount: 10)
        XCTAssertEqual(wide.stampedPages(pageCount: 10), [4, 5, 6])
        XCTAssertNil(wide.documentSHA256, "not bound to the document it was made on")
        let short = made.fitted(pageCount: 6)
        XCTAssertEqual(short.stampedPages(pageCount: 6), [4, 5])
        // None of its pages exists: the last page takes the stamp.
        let two = made.fitted(pageCount: 2)
        XCTAssertEqual(two.page, 1)
        XCTAssertTrue(two.otherPages.isEmpty)
        XCTAssertFalse(two.allPages)
        // All pages stays all pages; the field moves onto a page that exists.
        var all = PDFStampPlacement(page: 7)
        all.allPages = true
        XCTAssertEqual(all.fitted(pageCount: 3).page, 2)
        XCTAssertTrue(all.fitted(pageCount: 3).allPages)
        XCTAssertEqual(all.fitted(pageCount: 3).stampedPages(pageCount: 3), [2, 0, 1])
        // Nothing to count: the stamp is kept, and signing says what is wrong with the file.
        XCTAssertEqual(made.fitted(pageCount: 0).stampedPages(pageCount: 10), [4, 5, 6])
    }

    /// An editor draws the preview again for every letter of a reason, off the main thread: several at once.
    func testPreviewsDrawnAtTheSameTimeEachShowTheirOwnReason() throws {
        let words = (1...24).map { "Motiv \($0)" }
        var results = [Data?](repeating: nil, count: words.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: words.count) { index in
            var placement = PDFStampPlacement()
            placement.reason = .custom(words[index])
            let pdf = try? placement.preview(holder: "ION EXEMPLU", date: Date(timeIntervalSince1970: 1_800_000_000))
            lock.lock(); results[index] = pdf; lock.unlock()
        }
        var seen = Set<Data>()
        for (index, pdf) in results.enumerated() {
            let pdf = try XCTUnwrap(pdf, "preview \(index) was not drawn")
            XCTAssertEqual(StampPDF.pageCount(pdf), 1)
            seen.insert(pdf)
        }
        XCTAssertEqual(seen.count, words.count, "each reason gives its own picture")
    }

    /// The date line is in the computer's time zone, winter and summer. A formatter that is not told the zone
    /// takes ICU's guess on Linux: for Chisinau that was Istanbul, an hour ahead in winter.
    func testTheDateLineIsInTheComputersTimeZone() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for moment in [1_797_975_015.0, 1_782_893_109.0] {   // 22 December 2026 21:30:15 UTC, 1 July 2026 08:05:09 UTC
            let date = Date(timeIntervalSince1970: moment)
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            let expected = String(format: "%04d.%02d.%02d %02d:%02d:%02d ", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                                  parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
            let line = PDFStampLanguage.en.lines(holder: "ION EXEMPLU", date: date)[1]
            XCTAssertTrue(line.hasPrefix("Date: " + expected), "\(line) is not \(expected) in \(TimeZone.current.identifier)")
        }
    }
}

/// spec/pdf/stamp-vectors.json: what the Kotlin and C# ports must reproduce exactly.
/// `MSIGN_RECORD_VECTORS=1` writes this core's output into the file instead of comparing.
final class PDFStampVectorTests: XCTestCase {
    private static let url = VectorTests.repoRoot.appendingPathComponent("spec/pdf/stamp-vectors.json")
    private var recording: Bool { ProcessInfo.processInfo.environment["MSIGN_RECORD_VECTORS"] == "1" }

    private func vectors() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.url)) as? [String: Any])
    }

    func testReasonsAndPageLists() throws {
        let vectors = try vectors()
        for entry in try XCTUnwrap(vectors["reasons"] as? [[String: String]]) {
            let language = try XCTUnwrap(PDFStampLanguage(rawValue: entry["language"] ?? ""))
            XCTAssertEqual(PDFSignatureReason(storedValue: entry["reason"]).text(language), entry["text"], entry["reason"] ?? "")
        }
        for entry in try XCTUnwrap(vectors["pageLists"] as? [[String: Any]]) {
            let text = entry["text"] as? String ?? ""
            XCTAssertEqual(PDFStampPages.parse(text, pageCount: entry["pageCount"] as? Int ?? 0), entry["pages"] as? [Int], text)
        }
        for entry in try XCTUnwrap(vectors["pageTexts"] as? [[String: Any]]) {
            XCTAssertEqual(PDFStampPages.text(entry["pages"] as? [Int] ?? []), entry["text"] as? String)
        }
    }

    func testEmblemsBecomeTheSameOperatorsInEveryCore() throws {
        var vectors = try vectors()
        var emblems = try XCTUnwrap(vectors["emblems"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(emblems.count, 40)
        for index in emblems.indices {
            let name = emblems[index]["name"] as? String ?? ""
            var svg = Data((emblems[index]["svg"] as? String ?? "").utf8)
            if name == "not-utf8-text" { svg = Data([0x3C, 0x73, 0x76, 0x67, 0xFF, 0xFE, 0x3E]) }
            if emblems[index]["error"] as? Bool == true {
                XCTAssertThrowsError(try SVGEmblem.convert(svg), name) { error in
                    guard case CardError.signFailed(PDFSigningFailure.emblem) = error else { return XCTFail("\(name): \(error)") }
                }
                XCTAssertFalse(PDFStampEmblem.canUse(svg: svg), name)
                continue
            }
            let form: SVGEmblem.Form
            do { form = try SVGEmblem.convert(svg) } catch { XCTFail("\(name): \(error)"); continue }
            if recording {
                emblems[index]["width"] = SVGEmblem.fmt(form.width, decimals: 6)
                emblems[index]["height"] = SVGEmblem.fmt(form.height, decimals: 6)
                emblems[index]["content"] = form.content
            } else {
                XCTAssertEqual(SVGEmblem.fmt(form.width, decimals: 6), emblems[index]["width"] as? String, name)
                XCTAssertEqual(SVGEmblem.fmt(form.height, decimals: 6), emblems[index]["height"] as? String, name)
                XCTAssertEqual(form.content, emblems[index]["content"] as? String, name)
            }
        }
        // The bundled coat of arms: too long to list, so its size and digest stand for it.
        let arms = try XCTUnwrap(SVGEmblem.form(for: .coatOfArms))
        let digest = Data(arms.content.utf8).sha256().hexString.lowercased()
        if recording {
            vectors["emblems"] = emblems
            vectors["coatOfArms"] = ["width": SVGEmblem.fmt(arms.width, decimals: 6), "height": SVGEmblem.fmt(arms.height, decimals: 6),
                                     "length": arms.content.utf8.count, "sha256": digest]
            let data = try JSONSerialization.data(withJSONObject: vectors, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try (data + Data("\n".utf8)).write(to: Self.url)
        } else {
            let expected = try XCTUnwrap(vectors["coatOfArms"] as? [String: Any])
            XCTAssertEqual(arms.content.utf8.count, expected["length"] as? Int)
            XCTAssertEqual(digest, expected["sha256"] as? String)
            XCTAssertEqual(SVGEmblem.fmt(arms.width, decimals: 6), expected["width"] as? String)
        }
        XCTAssertNil(try SVGEmblem.form(for: .none))
    }

    func testHostileInputStopsAtTheLimits() {
        let deep = String(repeating: "<g>", count: 200) + "<rect width='1' height='1'/>" + String(repeating: "</g>", count: 200)
        XCTAssertFalse(PDFStampEmblem.canUse(svg: Data("<svg viewBox='0 0 1 1'>\(deep)</svg>".utf8)))
        let large = Data("<svg viewBox='0 0 1 1'>".utf8) + Data(repeating: 0x20, count: SVGEmblem.maximumInput) + Data("</svg>".utf8)
        XCTAssertFalse(PDFStampEmblem.canUse(svg: large))
        let many = String(repeating: "<rect width='1' height='1'/>", count: 60_000)
        XCTAssertFalse(PDFStampEmblem.canUse(svg: Data("<svg viewBox='0 0 1 1'>\(many)</svg>".utf8)))
    }
}
