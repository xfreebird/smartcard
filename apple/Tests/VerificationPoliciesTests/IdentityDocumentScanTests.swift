#if os(macOS)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DesignSystem
@testable import IdentityScan

final class IdentityDocumentScanTests: XCTestCase {
    func testRomanianCANPreservesLeadingZerosAndRejectsAmbiguity() {
        XCTAssertEqual(IdentityDocumentScan.can(from: [["CAN 012345"]]), "012345")
        XCTAssertEqual(IdentityDocumentScan.can(from: [["CAN"], ["012345"]]), "012345")
        XCTAssertNil(IdentityDocumentScan.can(from: [["012345", "012346"]]))
        XCTAssertNil(IdentityDocumentScan.can(from: [["012345"], ["123456"]]))
        for text in ["O12345", "12345", "0123456", "0123456789012", "12.03.25", "０１２３４５"] {
            XCTAssertNil(IdentityDocumentScan.can(from: [[text]]))
        }
    }
    // Synthetic data throughout. The checks are fixed independently of the scanner.
    private let upper = "IDMDAT0000000030000000000000<<"
    private let middle = "9912315F3501014MDA<<<<<<<<<<<4"

    func testNewCardCameraPrefersCheckedRowsAndNeverSwitchesAChosenCard() {
        let md = IdentityDocumentScan.cardInput([[upper], [middle], ["CAN 012345"]], allowCAN: true)
        XCTAssertNotNil(md.fields)
        XCTAssertNil(md.can)
        XCTAssertEqual(IdentityDocumentScan.cardInput([["012345"]], allowCAN: true).can, "012345")
        XCTAssertNil(IdentityDocumentScan.cardInput([["012345"]], allowCAN: false).can)
        XCTAssertNil(IdentityDocumentScan.cardInput([["012345"], ["123456"]], allowCAN: true).can)
    }

    func testReadsOnlyTheCheckedMoldovanRows() throws {
        let fields = try IdentityDocumentScan.fields(from: [
            ["Other text"], [upper, upper.lowercased()], ["9912315F 3501014MDA<<<<<<<<<<<4", middle]
        ])
        XCTAssertEqual(fields.documentNumber, "T00000000")
        XCTAssertEqual(fields.birthDate, "991231")
        XCTAssertEqual(fields.expiryDate, "350101")
        XCTAssertEqual(fields.holderID, "0000000000000")
        let alternate = upper.replacingOccurrences(of: "IDMDA", with: "I<MDA")
        XCTAssertEqual(try IdentityDocumentScan.fields(from: [[alternate], [middle]]), fields)
    }

    func testPrintedPaddingIsCheckedAndThenRemovedForReview() throws {
        let fields = try IdentityDocumentScan.fields(from: [["IDMDAA1234567<60000000000000<<"], ["9912315F3501014MDA<<<<<<<<<<<8"]])
        XCTAssertEqual(fields.documentNumber, "A1234567")
        XCTAssertEqual(IdentityDocumentScan.manual(documentNumber: fields.documentNumber,
                                                    birthDate: "31.12.99", expiryDate: "01.01.35")?.documentNumber,
                       fields.documentNumber)
    }

    func testFastRecognitionOnlyNormalizesTheFinalNumericCheckGlyph() throws {
        let first = "IDMDAA1234567<60000000000000<<"
        let second = "9912315F3501014MDA<<<<<<<<<<<8"
        let asLetter = String(second.dropLast()) + "B"
        let expected = try IdentityDocumentScan.fields(from: [[first], [second]])
        XCTAssertEqual(try IdentityDocumentScan.fields(from: [[first], [asLetter]], fast: true), expected)
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[first], [asLetter]]))
        for glyph in ["", "O", "I", "S", "Z", "X", "0", "<", "88"] {
            let changed = String(second.dropLast()) + glyph
            XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[first], [changed]], fast: true))
        }
        let changedHolder = first.replacingOccurrences(of: "0000000000000", with: "O000000000000")
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[changedHolder], [asLetter]], fast: true))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[first], [second.replacingOccurrences(of: "350101", with: "35O101")]], fast: true))
    }

    func testFastRecognitionDoesNotResolveAmbiguousMatches() {
        let alternative = "IDMDAT0000000140000000000000<<"
        let other = "9912315F3501014MDA<<<<<<<<<<<Z"
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper, alternative], [middle, other]], fast: true)) {
            guard case IdentityDocumentScan.Failure.ambiguousRows = $0 else { return XCTFail("ambiguity must stop recognition") }
        }
    }

    func testManualAndScannedFieldsRequestTheSameChipData() throws {
        let scan = try IdentityDocumentScan.fields(from: [[upper], [middle]], fast: true)
        let manual = try XCTUnwrap(IdentityDocumentScan.manual(documentNumber: "T 00000000",
                                                              birthDate: "31 12 1999", expiryDate: "01.01.2035"))
        XCTAssertEqual(manual.documentNumber, scan.documentNumber)
        XCTAssertEqual(manual.birthDate, scan.birthDate)
        XCTAssertEqual(manual.expiryDate, scan.expiryDate)
    }

    func testRejectsAllFourIncorrectCheckDigitsIndependently() {
        // The final composite digit is correct for each of the first three altered digits.
        let pairs = [
            ("IDMDAT0000000040000000000000<<", "9912315F3501014MDA<<<<<<<<<<<1"),
            (upper, "9912316F3501014MDA<<<<<<<<<<<7"),
            (upper, "9912315F3501015MDA<<<<<<<<<<<5"),
            (upper, "9912315F3501014MDA<<<<<<<<<<<3"),
        ]
        for (a, b) in pairs { XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[a], [b]])) }
    }

    func testRejectsUnsupportedCardsOrCharactersWithoutGuessing() {
        let invalid = [
            (upper.replacingOccurrences(of: "IDMDA", with: "P<MDA"), middle),
            (upper.replacingOccurrences(of: "IDMDA", with: "IDUTO"), middle),
            (upper, middle.replacingOccurrences(of: "MDA", with: "UTO")),
            (upper, middle.replacingOccurrences(of: "F", with: "Z")),
            ("IDMDAT0000000030O00000000000<<", "9912315F3501014MDA<<<<<<<<<<<8"),
            (upper.replacingOccurrences(of: "T0", with: "TO"), middle),
            (upper + ".", middle), (String(upper.dropLast()), middle), (upper, middle + "\n"),
        ]
        for (a, b) in invalid { XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[a], [b]])) }
    }

    func testValidChecksCannotMakeAnImpossibleDateValid() throws {
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper], ["9902314F3501014MDA<<<<<<<<<<<4"]]))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper], ["9912315F3502295MDA<<<<<<<<<<<4"]]))
        let leap = try IdentityDocumentScan.fields(from: [[upper], ["0002299F3501014MDA<<<<<<<<<<<8"]])
        XCTAssertEqual(leap.birthDate, "000229")
    }

    func testRequiresOneDistinctChoiceIncludingTheHolderAndTwoSeparateRows() {
        let anotherNumber = "IDMDAT0000000140000000000000<<"
        let anotherHolder = "IDMDAT0000000030000000000001<<"
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper, anotherNumber], [middle, "9912315F3501014MDA<<<<<<<<<<<2"]]))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper, anotherHolder], [middle, "9912315F3501014MDA<<<<<<<<<<<7"]]))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper, middle]]))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper]]))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: []))
    }

    func testBoundsOCRWorkAndImageDimensions() {
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [[upper], [middle]] + Array(repeating: ["-"], count: 128)))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: [Array(repeating: upper, count: 5), [middle]]))
        XCTAssertThrowsError(try IdentityDocumentScan.fields(from: Array(repeating: [upper], count: 17) + [[middle]]))
        XCTAssertTrue(IdentityDocumentScan.acceptsImage(width: 8064, height: 6048))
        XCTAssertFalse(IdentityDocumentScan.acceptsImage(width: 0, height: 1))
        XCTAssertFalse(IdentityDocumentScan.acceptsImage(width: 10_000, height: 10_000))
        XCTAssertFalse(IdentityDocumentScan.acceptsImage(width: .max, height: .max))
    }

    @MainActor
    func testOversizedCameraFramesAreRejectedBeforeRecognition() async throws {
        for (width, height) in [(4097, 2), (2, 4097)] {
            let bitmap = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            let frame = try XCTUnwrap(bitmap.makeImage())
            do {
                _ = try await IdentityDocumentScan.scan(frame)
                XCTFail("a frame larger than the Vision input limit was accepted")
            } catch IdentityDocumentScan.Failure.unreadablePhoto {}
        }
    }

    @MainActor
    func testCancelledCameraScanDoesNotStartRecognition() async throws {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let frame = try XCTUnwrap(bitmap.makeImage())
        let cancelled = Task { @MainActor in try await IdentityDocumentScan.scan(frame) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("a cancelled frame produced a result")
        } catch is CancellationError {}
    }

    @MainActor
    func testCancellingAnInFlightScanReleasesTheCallerBeforeTheWorkerReturns() async {
        let started = expectation(description: "loading a frame")
        let cancelled = expectation(description: "caller released")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let scan = Task { @MainActor in
            do {
                _ = try await IdentityDocumentScan.recognize {
                    XCTAssertFalse(Thread.isMainThread)
                    started.fulfill()
                    _ = release.wait(timeout: .now() + 10)
                    throw IdentityDocumentScan.Failure.unreadablePhoto
                }
                XCTFail("a cancelled scan produced a result")
            } catch is CancellationError {
                cancelled.fulfill()
            } catch {
                XCTFail("the caller should see cancellation")
            }
        }
        await fulfillment(of: [started], timeout: 3)
        scan.cancel()
        await fulfillment(of: [cancelled], timeout: 3)
    }

    func testCANAndNewCardPhotoImportsRequireLocalFilesAndRespectCancellation() async throws {
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/card.png"))
        for newCard in [true, false] {
            let load: @Sendable () async throws -> String? = {
                if newCard { return try await IdentityDocumentScan.scanNewCardPhoto(remote).can }
                return try await IdentityDocumentScan.scanCAN(remote)
            }
            do {
                _ = try await load()
                XCTFail("A remote card photo was accepted")
            } catch IdentityDocumentScan.Failure.unreadablePhoto {}
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await load()
            }
            do {
                _ = try await cancelled.value
                XCTFail("A cancelled import tried to load a card photo")
            } catch is CancellationError {}
        }
    }

    func testRejectsNetworkURLsAndHonoursCancellation() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/photo"))
        do {
            _ = try await IdentityDocumentScan.scan(url)
            XCTFail("only local files are accepted")
        } catch IdentityDocumentScan.Failure.unreadablePhoto {}
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await IdentityDocumentScan.scan(url)
        }
        do {
            _ = try await cancelled.value
            XCTFail("the task was cancelled")
        } catch is CancellationError {}
    }

    func testPrintedBirthDateUsesTheFullChipYearBeforeInferringTheCentury() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 4, day: 14)))
        XCTAssertEqual(IdentityCardContent.printedDate("19200414", today: today), "14.04.1920")
        XCTAssertEqual(IdentityCardContent.printedDate("200414", today: today), "14.04.2020")
        XCTAssertEqual(IdentityCardContent.printedDate("260414", today: today), "14.04.2026")
        XCTAssertEqual(IdentityCardContent.printedDate("260415", today: today), "15.04.1926")
        XCTAssertEqual(IdentityCardContent.printedDate("260501", today: today), "01.05.1926")
        XCTAssertEqual(IdentityCardContent.printedDate("000229", today: today), "29.02.2000")
        let nextCentury = try XCTUnwrap(calendar.date(from: DateComponents(year: 2101, month: 1, day: 1)))
        XCTAssertEqual(IdentityCardContent.printedDate("000229", today: nextCentury), "29.02.2000")
    }

    func testCardDisplayUsesSpacedBirthDateWithFourDigitYear() {
        XCTAssertEqual(IdentityCardContent.documentBirthDate("19900315"), "15 03 1990")
        XCTAssertEqual(IdentityCardContent.documentBirthDate("19200414"), "14 04 1920")
        XCTAssertEqual(IdentityCardContent.documentBirthDate("991231"), "31 12 1999")
    }

    func testCardDisplayUsesSpacedExpiryWithFourDigitYear() {
        XCTAssertEqual(IdentityCardContent.documentExpiryDate("350315"), "15 03 2035")
        XCTAssertEqual(IdentityCardContent.documentExpiryDate("20350315"), "15 03 2035")
        XCTAssertEqual(IdentityCardContent.documentExpiryDate("300101"), "01 01 2030")
    }

    func testPrintedReviewDatesRoundTripWithoutChangingTheChipFields() throws {
        let fields = try IdentityDocumentScan.fields(from: [[upper], [middle]])
        let today = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let birth = IdentityCardContent.printedDate(fields.birthDate, today: today)
        let expiry = IdentityCardContent.printedDate(fields.expiryDate, expiry: true, today: today)
        XCTAssertEqual(birth, "31.12.1999")
        XCTAssertEqual(expiry, "01.01.2035")
        XCTAssertEqual(IdentityCardContent.printedDate(fields.expiryDate, expiry: true, separator: " "), "01 01 2035")
        let review = try XCTUnwrap(IdentityDocumentScan.manual(documentNumber: fields.documentNumber, birthDate: birth, expiryDate: expiry))
        XCTAssertEqual(review.birthDate, fields.birthDate)
        XCTAssertEqual(review.expiryDate, fields.expiryDate)
    }

    func testManualEntryNormalizesDatesAndDocumentNumber() throws {
        for text in ["29.02.2000", "29/2/2000", "29-02-00", "29 2 2000", "29022000", " 29 / 02 / 00 "] {
            let fields = try XCTUnwrap(IdentityDocumentScan.manual(documentNumber: " t000 00000 ", birthDate: text, expiryDate: "1.1.35"))
            XCTAssertEqual(fields.documentNumber, "T00000000")
            XCTAssertEqual(fields.birthDate, "000229")
            XCTAssertEqual(fields.expiryDate, "350101")
            XCTAssertNil(fields.holderID)
        }
    }

    func testManualEntryRejectsBadNumbersAndDates() {
        for number in ["", "  ", "A/123", "A123456789", "A123<", "Å12345678", "ß12345"] {
            XCTAssertNil(IdentityDocumentScan.manual(documentNumber: number, birthDate: "31.12.99", expiryDate: "1.1.35"))
        }
        for date in ["", "31.12", "29.2.1900", "29.02.01", "00012020", "1.13.99", "31.04.2000", "10..10.99",
                     "11.01/2020", "01.01.0000", "2020-01-01", "1.1.+1", "01.01.200", "010199"] {
            XCTAssertNil(IdentityDocumentScan.manual(documentNumber: "T00000000", birthDate: date, expiryDate: "1.1.35"))
            XCTAssertNil(IdentityDocumentScan.manual(documentNumber: "T00000000", birthDate: "31.12.99", expiryDate: date))
        }
    }
}

final class IdentityAccessFieldsTests: XCTestCase {
    // Tiny synthetic DER sequences stand in for two distinct, already selected certificates.
    private let first = Data([0x30, 3, 2, 1, 1])
    private let second = Data([0x30, 3, 2, 1, 2])
    private let digest = "G2X2ilIshYcV9d2VHNBALcFmkXeIFL8HWYIreiV0IdA="

    private func fields(number: String = "T00000000", birth: String = "000229", expiry: String = "350101",
                        certificate: Data? = nil) -> IdentityAccessFields? {
        IdentityAccessFields(documentNumber: number, birthDate: birth, expiryDate: expiry, certificateDER: certificate ?? first)
    }

    func testStoresOnlyVersionPrintedFieldsAndExactCertificateDigest() throws {
        let original = try XCTUnwrap(fields())
        let text = try original.encoded()
        XCTAssertEqual(text, #"[1,"T00000000","000229","350101","\#(digest)"]"#)
        XCTAssertEqual(IdentityAccessFields.decode(text, certificateDER: first), original)
        XCTAssertNotEqual(fields(certificate: second), original)
        XCTAssertNil(IdentityAccessFields.decode(text, certificateDER: second))
        XCTAssertNil(IdentityAccessFields.decode(text, certificateDER: first + Data([0])))
        XCTAssertNil(IdentityAccessFields.decode(text, certificateDER: Data()))
        XCTAssertThrowsError(try JSONDecoder().decode(IdentityAccessFields.self, from: Data(text.utf8)))
    }

    func testAcceptsBothNumberLengthBoundsAndRetainsLeadingZeros() throws {
        for number in ["0", "A01234567"] {
            let original = try XCTUnwrap(fields(number: number))
            let restored = try XCTUnwrap(IdentityAccessFields.decode(try original.encoded(), certificateDER: first))
            XCTAssertEqual(restored.documentNumber, number)
            XCTAssertEqual(restored.birthDate, "000229")
            XCTAssertEqual(restored.expiryDate, "350101")
        }
    }

    func testStandardBase64SlashesFitTheStorageLimit() throws {
        let certificate = Data(repeating: 3, count: 4096)
        let original = try XCTUnwrap(fields(certificate: certificate))
        let text = try original.encoded()
        XCTAssertTrue(text.contains("/"))
        XCTAssertEqual(text.utf8.count, 80)
        XCTAssertEqual(IdentityAccessFields.decode(text, certificateDER: certificate), original)
    }

    func testRejectsInvalidFieldsBothOnCreationAndOnRestore() {
        for number in ["", "A123456789", "a000", "A 1", "A<", "A.", "Å1111"] {
            XCTAssertNil(fields(number: number))
            let text = #"[1,"\#(number)","000229","350101","\#(digest)"]"#
            XCTAssertNil(IdentityAccessFields.decode(text, certificateDER: first))
        }
        for date in ["", "3501", "3501012", "00O229", "010229", "351300", "350431", "350100"] {
            XCTAssertNil(fields(birth: date))
            XCTAssertNil(fields(expiry: date))
            let birth = #"[1,"TEST","\#(date)","350101","\#(digest)"]"#
            let expiry = #"[1,"TEST","000229","\#(date)","\#(digest)"]"#
            XCTAssertNil(IdentityAccessFields.decode(birth, certificateDER: first))
            XCTAssertNil(IdentityAccessFields.decode(expiry, certificateDER: first))
        }
        XCTAssertNil(fields(certificate: Data()))
        XCTAssertNil(fields(certificate: Data(repeating: 0, count: 4097)))
    }

    func testRejectsUnsupportedOrMalformedPayloads() throws {
        let text = try XCTUnwrap(fields(number: "T")).encoded()
        let invalid = [
            String(repeating: "A", count: 65536), "", "{}", String(text.dropLast()),
            text.replacingOccurrences(of: "[1,", with: "[2,"),
            text.replacingOccurrences(of: "[1,", with: "[1.0,"),
            text.replacingOccurrences(of: "[1,", with: "[true,"),
            text.replacingOccurrences(of: digest, with: String(repeating: "0", count: 44)),
            text.replacingOccurrences(of: "]", with: ",0]"),
            text.replacingOccurrences(of: #""T""#, with: "123"),
            " " + text, text + "\n"
        ]
        for input in invalid { XCTAssertNil(IdentityAccessFields.decode(input, certificateDER: first)) }
    }

    func testDescriptionsAndDumpDoNotExposeAccessFieldsOrCertificateFingerprint() throws {
        let original = try XCTUnwrap(fields())
        var output = ""
        dump(original, to: &output)
        XCTAssertTrue(Mirror(reflecting: original).children.isEmpty)
        for text in [String(describing: original), String(reflecting: original), String(reflecting: [original]), output] {
            for secret in [original.documentNumber, original.birthDate, original.expiryDate, digest] {
                XCTAssertFalse(text.contains(secret))
            }
        }
    }
}

final class IdentityPortraitExportTests: XCTestCase {
    private let marker = "synthetic-source-tag"

    /// Generate two contrasting bars in memory with deliberately identifiable source metadata.
    private func jpeg(_ width: Int, _ height: Int, orientation: CGImagePropertyOrientation = .up) throws -> Data {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let data = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let metadata: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation.rawValue,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: marker],
        ]
        CGImageDestinationAddImage(writer, try XCTUnwrap(bitmap.makeImage()), metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return data as Data
    }

    private func decodedPNG(_ input: Data) throws -> CGImage {
        let png = try IdentityPortraitExport.png(from: input)
        XCTAssertNil(png.range(of: Data(marker.utf8)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
        XCTAssertEqual(CGImageSourceGetCount(source), 1)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary))
        XCTAssertEqual(CGImageSourceGetStatusAtIndex(source, 0), .statusComplete)
        var offset = 8
        while offset + 12 <= png.count {
            let size = png.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian }
            let name = String(decoding: png[(offset + 4)..<(offset + 8)], as: UTF8.self)
            XCTAssertTrue(["IHDR", "PLTE", "IDAT", "IEND"].contains(name), "unexpected PNG chunk \(name)")
            offset += Int(size) + 12
        }
        XCTAssertEqual(offset, png.count)
        return image
    }

    func testFullResolutionPixelsAndNoSourceMetadata() throws {
        let source = try jpeg(1024, 593)
        XCTAssertNotNil(source.range(of: Data(marker.utf8)))
        let image = try decodedPNG(source)
        XCTAssertEqual(image.width, 1024)
        XCTAssertEqual(image.height, 593)
        try checkBars(image, vertical: true)
    }

    func testOrientationIsAppliedToPixelsWithoutStoringAnOrientationTag() throws {
        let cases: [(CGImagePropertyOrientation, Bool, Bool)] = [
            (.up, true, false), (.upMirrored, true, true), (.down, true, true), (.downMirrored, true, false),
            (.right, false, false), (.rightMirrored, false, true), (.left, false, true), (.leftMirrored, false, false)
        ]
        for (orientation, vertical, reversed) in cases {
            let image = try decodedPNG(jpeg(1024, 593, orientation: orientation))
            XCTAssertEqual(image.width, vertical ? 1024 : 593)
            XCTAssertEqual(image.height, vertical ? 593 : 1024)
            try checkBars(image, vertical: vertical, reversed: reversed)
        }
    }

    private func checkBars(_ image: CGImage, vertical: Bool, reversed: Bool = false) throws {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        let stride = bitmap.bytesPerRow
        let first = pixels[stride * (image.height / 4) + image.width / 4]
        let x = vertical ? 3 * image.width / 4 : image.width / 4
        let y = vertical ? image.height / 4 : 3 * image.height / 4
        let second = pixels[stride * y + x]
        XCTAssertLessThan(reversed ? second : first, 10)
        XCTAssertGreaterThan(reversed ? first : second, 245)
    }

    func testJPEG2000Portrait() throws {
        // The 2x2 synthetic grayscale codestream from the core's IdentityDocumentTests.
        let source = try XCTUnwrap(Data(base64Encoded: """
            AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAAgAAAAIAAQcHAAAAAAAPY29scgEAAAAAABEAAACJanAyY/9P/1EAKQAAAAAAAgAAAAIAAAAAAAAAAAAAAAIAAAACAAAAAAAAAAAAAQcBAf9SAAwAAAABAAAEBAAB/1wABEBA/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9uIDIuNS40/5AACgAAAAAAFwAB/5PfgDAHgVdZN6f/2Q==
            """))
        let image = try decodedPNG(source)
        XCTAssertEqual(image.width, 2)
        XCTAssertEqual(image.height, 2)
    }

    func testRejectsEmptyTruncatedUnexpectedAndOversizedInputs() throws {
        let jpeg = try jpeg(64, 64)
        let png = try IdentityPortraitExport.png(from: jpeg)
        for invalid in [Data(), Data(jpeg.prefix(jpeg.count / 2)), png, jpeg + Data(repeating: 0, count: 2 * 1024 * 1024),
                        try self.jpeg(4097, 10), try self.jpeg(10, 4097), try self.jpeg(3200, 2501)] {
            XCTAssertThrowsError(try IdentityPortraitExport.png(from: invalid))
        }
    }
}
#endif
