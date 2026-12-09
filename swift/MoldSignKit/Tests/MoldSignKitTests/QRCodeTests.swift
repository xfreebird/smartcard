import XCTest
@testable import MoldSignKit
#if canImport(CoreImage)
import CoreImage
#endif

/// The pairing code on the computer's screen (spec/phone-signer.md §3.1). The encoder is checked three
/// ways: structure, the system's own QR reader (Apple), and `spec/vectors/qr-code.json`, which the C# port
/// must reproduce module for module.
final class QRCodeTests: XCTestCase {
    private static let file = VectorTests.repoRoot.appendingPathComponent("spec/vectors/qr-code.json")

    private static let texts: [String] = [
        "A",
        "esemnbun://pair?v=1&k=AgIX5hfwtkQ5KCePlpmeaaI6TywVK99tbN9m5bgCgtTt&s=AAECAwQFBgcICQoLDA0ODw&n=Birou%20%E2%80%93%20%C8%98tefan",
        "esemnbun://pair?v=1&k=A1GnWAgziY6hsYPL1zUKQJkHjKq4ZGoAc0Tfsl0D1bU_&s=8OHSw7SllodoaVpLPC0eDw&n=DESKTOP-7Q2K4LM",
        String(repeating: "eSemnBun ", count: 40),
        String(repeating: "0123456789abcdef", count: 60),
    ]

    func testSizeFinderPatternsAndTheSmallestVersion() throws {
        let small = try XCTUnwrap(QRCode(text: "A"))
        XCTAssertEqual(small.version, 1)
        XCTAssertEqual(small.size, 21)
        // 14 bytes fill version 1 at level M exactly; 15 need version 2.
        XCTAssertEqual(QRCode(text: String(repeating: "x", count: 14))?.version, 1)
        XCTAssertEqual(QRCode(text: String(repeating: "x", count: 15))?.version, 2)
        XCTAssertEqual(QRCode(bytes: Data(count: 2331))?.version, 40)
        XCTAssertNil(QRCode(bytes: Data(count: 2332)))
        for text in Self.texts {
            let code = try XCTUnwrap(QRCode(text: text))
            XCTAssertEqual(code.size, code.version * 4 + 17)
            XCTAssertEqual(code.modules.count, code.size)
            for (x, y) in [(0, 0), (code.size - 7, 0), (0, code.size - 7)] {
                for offset in 0..<7 {
                    XCTAssertTrue(code.modules[y][x + offset] && code.modules[y + 6][x + offset])
                    XCTAssertTrue(code.modules[y + offset][x] && code.modules[y + offset][x + 6])
                }
                XCTAssertFalse(code.modules[y + 1][x + 1])
                XCTAssertTrue(code.modules[y + 3][x + 3])
            }
            XCTAssertTrue(code.modules[code.size - 8][8], "the dark module")
        }
    }

    #if canImport(CoreImage)
    /// What a phone camera would read.
    private func read(_ code: QRCode, scale: Int = 6) throws -> String? {
        let side = (code.size + 2 * QRCode.quietZone) * scale
        var pixels = [UInt8](repeating: 255, count: side * side)
        for y in 0..<code.size {
            for x in 0..<code.size where code.modules[y][x] {
                for dy in 0..<scale {
                    for dx in 0..<scale { pixels[((y + QRCode.quietZone) * scale + dy) * side + (x + QRCode.quietZone) * scale + dx] = 0 }
                }
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        return (detector.features(in: CIImage(cgImage: image)).first as? CIQRCodeFeature)?.messageString
    }

    func testTheSystemReaderReadsBackEveryCode() throws {
        var versions: Set<Int> = []
        // Lengths that land on many versions, including the first with version information (7) and with
        // several alignment patterns and block sizes.
        let lengths = [1, 14, 15, 26, 60, 84, 106, 122, 152, 180, 213, 251, 287, 331, 362, 412, 450, 504, 560, 624, 666, 900, 1200]
        for length in lengths {
            let text = String((0..<length).map { Character(UnicodeScalar(UInt8(0x21 + ($0 * 7 + length) % 90))) })
            let code = try XCTUnwrap(QRCode(text: text))
            versions.insert(code.version)
            XCTAssertEqual(try read(code), text, "\(length) bytes, version \(code.version), mask \(code.mask)")
        }
        XCTAssertGreaterThan(versions.count, 18)
        for text in Self.texts {
            XCTAssertEqual(try read(try XCTUnwrap(QRCode(text: text))), text)
        }
    }
    #endif

    func testGoldenVectorsAreReproducedExactly() throws {
        let built: [[String: Any]] = try Self.texts.map { text in
            let code = try XCTUnwrap(QRCode(text: text))
            return ["text": text, "version": code.version, "mask": code.mask, "rows": code.rows]
        }
        let document: [String: Any] = [
            "about": "QR codes of the pairing link (spec/phone-signer.md §3.1): UTF-8 text in byte mode, error correction "
                + "level M, smallest version, lowest-penalty mask. rows[y][x] = 1 for a dark module, no quiet zone. "
                + "Regenerate: MSIGN_WRITE_VECTORS=1 swift test --filter QRCodeTests (swift/MoldSignKit).",
            "codes": built,
        ]
        if ProcessInfo.processInfo.environment["MSIGN_WRITE_VECTORS"] == "1" {
            let fresh = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try (fresh + Data("\n".utf8)).write(to: Self.file)
        }
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as? [String: Any])
        XCTAssertEqual(NSDictionary(dictionary: document), NSDictionary(dictionary: stored))
    }
}
