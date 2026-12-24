#if os(macOS)
import XCTest
@testable import MacMCPKit

final class StampTests: XCTestCase {
    private typealias Object = [String: Any]

    func testEmptyStampUsesLastPageAndEditorDefaults() throws {
        let stamp = try XCTUnwrap(MacMCPStamp([:]))
        XCTAssertNil(stamp.placement(pageCount: 0))
        let result = try XCTUnwrap(stamp.placement(pageCount: 4))
        XCTAssertEqual(result.stampedPages(pageCount: 4), [3])
        XCTAssertFalse(result.allPages)
        XCTAssertTrue(result.preservesArtworkAspectRatio)
        XCTAssertEqual(result.x, 0.06)
        XCTAssertEqual(result.y, 0.72)
        XCTAssertEqual(result.width, 0.40)
        XCTAssertNil(result.reason)
        XCTAssertNil(result.documentSHA256)
    }

    func testSharedAndIndividualPositionsAdjustToDisplayedPages() throws {
        let stamp = try XCTUnwrap(MacMCPStamp([
            "pages": "3-5, 1", "x": 0.1, "y": 0.99, "width": 0.5,
            "placements": [["page": 3, "x": 0, "y": 0.999, "width": 1]]
        ]))
        XCTAssertNil(stamp.placement(pageCount: 4))
        let result = try XCTUnwrap(stamp.placement(pageCount: 5))
        XCTAssertEqual(result.stampedPages(pageCount: 5), [0, 2, 3, 4])
        XCTAssertEqual(Array(result.pagePlaces.keys), [2])
        let portrait = result.place(on: 0, displayedSize: (500, 1000))
        XCTAssertEqual(portrait.x, 0.1)
        XCTAssertEqual(portrait.width, 0.5)
        XCTAssertEqual(portrait.height, 0.1, accuracy: 1e-9)
        XCTAssertEqual(portrait.y, 0.9, accuracy: 1e-9)
        let landscape = result.place(on: 2, displayedSize: (1000, 500))
        XCTAssertEqual(landscape.x, 0)
        XCTAssertEqual(landscape.width, 1)
        XCTAssertEqual(landscape.height, 0.8, accuracy: 1e-9)
        XCTAssertEqual(landscape.y, 0.2, accuracy: 1e-9)
        let wide = result.place(on: 2, displayedSize: (1000, 200))
        XCTAssertEqual(wide.height, 1)
        XCTAssertEqual(wide.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(wide.y, 0)
    }

    func testOverridesMustBelongToSelectedPages() throws {
        let place = ["page": 2, "x": 0, "y": 0, "width": 1]
        let last = try XCTUnwrap(MacMCPStamp(["pages": "last", "placements": [place]]))
        XCTAssertNil(last.placement(pageCount: 3))
        XCTAssertEqual(last.placement(pageCount: 2)?.width, 1)
        let all = try XCTUnwrap(MacMCPStamp(["pages": "all", "placements": [place]]))
        XCTAssertNil(all.placement(pageCount: 1))
        XCTAssertEqual(all.placement(pageCount: 3)?.stampedPages(pageCount: 3), [0, 1, 2])
        XCTAssertNil(MacMCPStamp(["pages": "1,3", "placements": [place]])?.placement(pageCount: 3))
        XCTAssertNil(MacMCPStamp(["placements": [place, place]]))
        XCTAssertNil(MacMCPStamp(["placements": [["page": 2, "x": 0, "width": 1]]]))
        for value in [0, -1, 1.5, true, "2", NSNull(), Double.infinity] as [Any] {
            let bad: Object = ["page": value, "x": 0, "y": 0, "width": 1]
            XCTAssertNil(MacMCPStamp(["placements": [bad]]))
        }
    }

    func testLimitsBeforeRangeExpansion() throws {
        for text in ["", ",", "1,,2", "1,", ",1", "0", "-1", "1-", "2-1", "1-2-3", "+2", "一", "page",
                     "1;2", "1,1", "1-3,3-5", "1-513", "2-513,1", "1-\(Int.max)", "\(Int.max)0",
                     String(repeating: " ", count: 1024) + "1", (1...65).map(String.init).joined(separator: ",")] {
            XCTAssertNil(MacMCPStamp(["pages": text]), text)
        }
        XCTAssertNil(MacMCPStamp(["pages": "\(Int.max)"])?.placement(pageCount: 1))
        for pages in ["all", "1-512"] {
            let stamp = try XCTUnwrap(MacMCPStamp(["pages": pages]))
            XCTAssertEqual(stamp.placement(pageCount: 512)?.stampedPages(pageCount: 512).count, 512)
        }
        XCTAssertNil(MacMCPStamp(["pages": "all"])?.placement(pageCount: 513))
        let items = (1...65).map { ["page": $0, "x": 0, "y": 0, "width": 1] }
        XCTAssertNil(MacMCPStamp(["pages": "all", "placements": items]))
        XCTAssertNotNil(MacMCPStamp(["pages": "all", "placements": Array(items.prefix(64))]))
    }

    func testStrictTypesBoundsAndClosedFields() {
        let invalid: [Object] = [
            ["pages": 1], ["pages": NSNull()], ["placements": NSNull()], ["placements": [1]],
            ["x": true], ["y": false], ["width": true], ["width": "0.2"], ["width": NSNull()],
            ["x": Double.nan], ["y": Double.infinity], ["width": -Double.infinity],
            ["x": -0.01], ["y": -0.01], ["x": 0.61], ["y": 1], ["width": 0.099], ["width": 1.1],
            ["height": 0.1], ["reason": "custom"], ["emblem": "path"], ["certificate": "other"]
        ]
        for object in invalid { XCTAssertNil(MacMCPStamp(object)) }
        XCTAssertNotNil(MacMCPStamp(["width": 0.1, "x": 0.9, "y": 0]))
        XCTAssertNotNil(MacMCPStamp(["width": 1, "x": 0, "y": 0]))
    }
}
#endif
