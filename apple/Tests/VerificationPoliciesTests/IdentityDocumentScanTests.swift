#if os(macOS)
import CoreGraphics
import XCTest
@testable import IdentityScan

final class IdentityDocumentScanTests: XCTestCase {
    // Synthetic data throughout. The checks are fixed independently of the scanner.
    private let upper = "IDMDAT0000000030000000000000<<"
    private let middle = "9912315F3501014MDA<<<<<<<<<<<4"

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
#endif
