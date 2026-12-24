import MoldSignKit
import XCTest

final class IdentityDocumentRowsTests: XCTestCase {
    // Synthetic TD1 rows with non-empty optional data on both lines.
    private let upper = "I<MDAEX42<<<<<50000000000007H3"
    private let middle = "0102030M3306301MDAQA<<<<<<<<01"
    private let expected = IdentityDocumentRows.Fields(
        documentNumber: "EX42", birthDate: "010203", expiryDate: "330630", holderID: "0000000000007"
    )

    private func assertUnreadable(_ rows: [[String]], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try IdentityDocumentRows.fields(from: rows), file: file, line: line) {
            XCTAssertEqual($0 as? IdentityDocumentRows.Failure, .unreadableRows, file: file, line: line)
        }
    }

    func testOptionalDataAffectsCompositeCheckButDoesNotCreateAnotherIdentity() throws {
        let otherUpper = "I<MDAEX42<<<<<50000000000007<<"
        let otherMiddle = "0102030<3306301MDAQA<<<<<<<<03"
        assertUnreadable([[otherUpper], [middle]])
        assertUnreadable([[upper], [middle.replacingOccurrences(of: "QA", with: "QB")]])
        let rows = [[middle, otherMiddle], ["irrelevant"], [upper, otherUpper]]
        XCTAssertEqual(try IdentityDocumentRows.fields(from: rows), expected)
    }

    func testConflictingBirthDatesWithSameCompositeDigitAreAmbiguous() {
        let alternative = "0102041M3306301MDAQA<<<<<<<<01"
        XCTAssertThrowsError(try IdentityDocumentRows.fields(from: [[upper], [middle, alternative]])) {
            XCTAssertEqual($0 as? IdentityDocumentRows.Failure, .ambiguousRows)
        }
    }

    func testChecksummedDocumentNumbersAllowOnlyTrailingPadding() throws {
        let blank = "I<MDA<<<<<<<<<00000000000007H3"
        assertUnreadable([[blank], [middle]])
        assertUnreadable([["I<MDA<EX42<<<<90000000000007H3"], ["0102030M3306301MDAQA<<<<<<<<03"]])
        assertUnreadable([["I<MDAEX<42<<<<10000000000007H3"], ["0102030M3306301MDAQA<<<<<<<<09"]])
        XCTAssertEqual(try IdentityDocumentRows.fields(from: [[blank, upper], [middle]]), expected)
    }

    func testFastRecognitionAcceptsEachSupportedGlyphWithItsOwnCompositeDigit() throws {
        XCTAssertEqual(try IdentityDocumentRows.fields(from: [[upper], [middle]], fast: true), expected)
        // Each optional-data suffix produces a different composite digit (0, 1, 2, 5, 8).
        for suffix in ["3O", "0I", "7Z", "8S", "9B"] {
            let candidate = "0102030M3306301MDAQA<<<<<<<<" + suffix
            let rows = [[upper], [candidate]]
            assertUnreadable(rows)
            XCTAssertEqual(try IdentityDocumentRows.fields(from: rows, fast: true), expected, suffix)
        }
    }

    func testRejectsOversizedAndNonASCIIReadingsBeforeNormalization() throws {
        let atLimit = upper.lowercased() + String(repeating: " ", count: 34)
        let oversized = atLimit + " "
        // A dotless i would uppercase into the valid ASCII prefix.
        let lookalike = "ı" + upper.dropFirst()
        assertUnreadable([[oversized, lookalike], [middle]])
        let rows = [[oversized, lookalike, atLimit], [middle]]
        XCTAssertEqual(try IdentityDocumentRows.fields(from: rows), expected)
    }

    func testIndependentCandidateLimitsWithRepeatedReadings() throws {
        let group = Array(repeating: [upper, middle, upper, middle], count: 8)
        let full = group + Array(repeating: ["unrelated"], count: 120)
        XCTAssertEqual(try IdentityDocumentRows.fields(from: full), expected)
        assertUnreadable(group + [[upper]])
        assertUnreadable(group + [[middle]])
        assertUnreadable(full + [[]])
        assertUnreadable(group + [Array(repeating: "unrelated", count: 5)])
    }

    func testCancelledRecognitionStopsBeforeReturningAValidMatch() async throws {
        let rows = [[upper], [middle]]
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try IdentityDocumentRows.fields(from: rows)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled recognition task must not produce identity fields")
        } catch is CancellationError {}
    }
}
