import XCTest
@testable import MoldSignKit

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
