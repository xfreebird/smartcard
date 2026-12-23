#if canImport(ImageIO) && canImport(CoreGraphics)
import CoreGraphics
import ImageIO
import XCTest
@testable import MoldSignKit

final class PDFRasterEmblemTests: XCTestCase {
    private let marker = "PRIVATE_SOURCE_DESCRIPTION"
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    /// Landscape stripes, opaque on the left, half-transparent in the middle, clear on the right.
    private func logo(jpeg: Bool = false, width: Int = 1200, height: Int = 600) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        if jpeg {
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        for index in 0...1 {
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: index == 0 ? 1 : 0.5)
            context.fill(CGRect(x: width * index / 3, y: 0, width: width / 3, height: height))
        }
        let data = NSMutableData()
        let type = (jpeg ? "public.jpeg" : "public.png") as CFString
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(data, type, 1, nil))
        let metadata: [CFString: Any] = [
            kCGImagePropertyOrientation: jpeg ? 6 : 1,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: marker],
        ]
        CGImageDestinationAddImage(writer, try XCTUnwrap(context.makeImage()), metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return data as Data
    }

    private func normalized(_ input: Data, width: Int, height: Int) throws -> Data {
        let png = try XCTUnwrap(PDFStampEmblem.normalizedRaster(input))
        XCTAssertLessThanOrEqual(png.count, 512 * 1024)
        XCTAssertNil(png.range(of: Data(marker.utf8)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, height)
        var chunks = png.dropFirst(8)
        while chunks.count >= 12 {
            let length = chunks.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            let name = String(decoding: chunks.dropFirst(4).prefix(4), as: UTF8.self)
            XCTAssertTrue(["IHDR", "PLTE", "tRNS", "IDAT", "IEND"].contains(name), "Unexpected PNG chunk \(name)")
            chunks = chunks.dropFirst(length + 12)
        }
        XCTAssertTrue(chunks.isEmpty)
        return png
    }

    func testTransparentPNGPreviewMatchesMultiPageSignatureArtwork() throws {
        let png = try normalized(logo(), width: 300, height: 150)
        let stamp = PDFStampPlacement(allPages: true, language: .en, emblem: .raster(png))
        let preview = try stamp.preview(holder: "Ana", date: date)
        let provider = try XCTUnwrap(CGDataProvider(data: preview as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(pdf.page(at: 1))
        XCTAssertEqual(page.getBoxRect(.mediaBox), CGRect(x: 0, y: 0, width: 240, height: 96))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 240, height: 96, bitsPerComponent: 8, bytesPerRow: 960,
                                             space: space, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.clear(page.getBoxRect(.mediaBox))
        bitmap.drawPDFPage(page)
        let pixels = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        func sample(_ x: Int, _ y: Int, _ channel: Int) -> Int {
            Int(pixels[(95 - y) * 960 + x * 4 + channel])
        }
        XCTAssertGreaterThan(sample(182, 53, 0), 230)
        XCTAssertEqual(sample(182, 53, 3), 255)
        XCTAssertEqual(sample(206, 53, 3), 128, accuracy: 3)
        XCTAssertEqual(sample(206, 53, 0), 128, accuracy: 8, "Red must not be premultiplied twice")
        XCTAssertEqual(sample(230, 53, 3), 0)
        XCTAssertEqual(sample(182, 29, 3), 0)
        XCTAssertEqual(sample(182, 75, 3), 0)

        let source = TestPDF.build([
            (1, "<< /Type /Pages /Kids [2 0 R 3 0 R] /Count 2 /MediaBox [0 0 600 800] >>"),
            (2, "<< /Type /Page /Parent 1 0 R >>"), (3, "<< /Type /Page /Parent 1 0 R >>"),
            (4, "<< /Type /Catalog /Pages 1 0 R >>"),
        ], root: 4)
        let document = try PDFStructure(source)
        var update = PDFIncrement(document)
        let signature = try update.allocate(), field = try update.allocate()
        let (_, objects) = try StampPDF.appearance(document: document, catalog: document.catalog(), update: &update,
            field: field, signature: signature, name: "Signature1", placement: stamp,
            reason: PDFSignatureReason.standardText, holder: "Ana", date: date)
        let images = objects.filter { $0.1.contains("/Subtype /Image") }
        XCTAssertEqual(images.count, 2, "One RGB image and one opacity mask shared by both pages")
        let mask = try XCTUnwrap(images.first { $0.1.contains("/DeviceGray") })
        let color = try XCTUnwrap(images.first { $0.1.contains("/DeviceRGB") })
        XCTAssertTrue(color.1.contains("/SMask \(mask.0) 0 R"))
        XCTAssertTrue(images.allSatisfy { $0.1.contains("/Width 300 /Height 150") })
        let command = Data("64.00000 0 0 32.00000 174.00000 37.00000 cm /E Do".utf8).hexString
        XCTAssertTrue(String(decoding: preview, as: UTF8.self).contains(command))
        let forms = objects.filter { $0.1.contains("/Subtype /Form") }
        XCTAssertEqual(forms.count, 2)
        XCTAssertTrue(forms.allSatisfy { $0.1.contains(command) && $0.1.contains("/E \(color.0) 0 R") })
    }

    func testOrientedJPEGIsFittedAndStrippedBeforeStorageAndPreview() throws {
        let jpeg = try logo(jpeg: true)
        XCTAssertNotNil(jpeg.range(of: Data(marker.utf8)))
        let png = try normalized(jpeg, width: 150, height: 300)
        for data in [jpeg, png] {
            let stamp = PDFStampPlacement(emblem: .raster(data))
            let preview = try stamp.preview(holder: "Ana", date: date)
            let text = String(decoding: preview, as: UTF8.self)
            XCTAssertTrue(text.contains("/Subtype /Image /Width 150 /Height 300"))
            XCTAssertTrue(text.contains(Data("41.00000 0 0 82.00000 185.50000 12.00000 cm /E Do".utf8).hexString))
            XCTAssertFalse(text.contains("/SMask"))
            XCTAssertFalse(text.contains(marker))
            XCTAssertFalse(text.contains(Data(marker.utf8).hexString))
        }
    }

    func testRasterRejectsInvalidAndOversizedFilesAtImportAndRendering() throws {
        let png = try logo(), jpeg = try logo(jpeg: true)
        var damaged = png
        damaged[30] ^= 1 // IHDR checksum
        let oversized = Data(repeating: 0, count: PDFStampEmblem.maximumRasterBytes + 1)
        let invalid = [Data(), Data("<svg/>".utf8), Data("GIF89a".utf8), oversized,
                       Data(png.dropLast()), damaged, png + png, Data(jpeg.dropLast()),
                       Data([0xff, 0xd8, 0xff, 0xd9]), try logo(width: 8193, height: 3)]
        for input in invalid {
            XCTAssertNil(PDFStampEmblem.normalizedRaster(input))
            XCTAssertThrowsError(try PDFStampPlacement(emblem: .raster(input)).preview(holder: "Ana")) { error in
                guard case CardError.signFailed(PDFSigningFailure.emblem) = error else { return XCTFail("\(error)") }
            }
        }
    }
}
#endif
