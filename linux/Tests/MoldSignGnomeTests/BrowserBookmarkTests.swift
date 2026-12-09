import Foundation
import XCTest
@testable import MoldSignGnome

final class BrowserBookmarkTests: XCTestCase {
    func testDefaultsUsePackagedArtworkAndChangesSurviveRestart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("bookmarks.json")
        let books = BrowserBookmarks(storageURL: file)
        let mpass = try XCTUnwrap(books.items.first { $0.title == "MPass" })
        XCTAssertEqual(mpass.url.absoluteString, "https://mpass.gov.md/")
        let artwork = try XCTUnwrap(books.catalog.artwork(for: mpass.id))
        XCTAssertEqual(try Data(contentsOf: artwork).prefix(8), Data([137, 80, 78, 71, 13, 10, 26, 10]))
        try books.save(existing: mpass, title: "My MPass", address: mpass.url.absoluteString, icon: mpass.icon)
        let reloaded = BrowserBookmarks(storageURL: file)
        XCTAssertEqual(reloaded.items.first { $0.id == mpass.id }?.title, "My MPass")
        XCTAssertEqual(reloaded.items.first { $0.id == mpass.id }?.icon, "website")
        for item in reloaded.items { try reloaded.remove(item) }
        XCTAssertEqual(BrowserBookmarks(storageURL: file).items, [])
    }

    func testValidatesAddressesAndKeepsListOnFailure() throws {
        for invalid in ["javascript:alert(1)", "file:///etc/passwd", "https://u:p@example.md", "https://",
                        "https://a b", "https://a\\b", "tg://resolve?domain=foo", "//example.md", ""] {
            XCTAssertNil(BrowserBookmark.webURL(invalid), invalid)
        }
        let books = BrowserBookmarks(storageURL: nil)
        let count = books.items.count
        try books.save(existing: nil, title: " Portal ", address: " EXAMPLE.md/path?q=a%20b#section ", icon: "star")
        let added = try XCTUnwrap(books.items.last)
        XCTAssertEqual(added.title, "Portal")
        XCTAssertEqual(added.url.absoluteString, "https://example.md/path?q=a%20b#section")
        XCTAssertThrowsError(try books.save(existing: nil, title: "Duplicate", address: added.url.absoluteString, icon: "globe"))
        XCTAssertThrowsError(try books.save(existing: added, title: "   ", address: "https://example.md", icon: "star"))
        XCTAssertEqual(books.items.count, count + 1)
        XCTAssertEqual(books.items.last, added)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data("corrupted".utf8).write(to: tmp)
        let damaged = BrowserBookmarks(storageURL: tmp)
        XCTAssertTrue(damaged.loadFailed)
        XCTAssertThrowsError(try damaged.save(existing: nil, title: "x", address: "x.md", icon: "globe"))
        XCTAssertEqual(try String(contentsOf: tmp, encoding: .utf8), "corrupted")
        let unwritable = BrowserBookmarks(storageURL: tmp.appendingPathComponent("child.json"))
        let original = unwritable.items
        XCTAssertThrowsError(try unwritable.save(existing: nil, title: "x", address: "x.md", icon: "globe"))
        XCTAssertEqual(unwritable.items, original)
    }
}
