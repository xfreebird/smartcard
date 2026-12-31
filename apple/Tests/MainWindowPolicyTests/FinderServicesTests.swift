import XCTest

/// Finder's context menu entries are declared in the Mac app's Info.plist.
final class FinderServicesTests: XCTestCase {
    private let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Apps/macOS")

    private func plist(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: app.appendingPathComponent(path))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testServicesAppearInFinderWithoutBeingEnabledFirst() throws {
        let services = try XCTUnwrap(plist("Info.plist")["NSServices"] as? [[String: Any]])
        XCTAssertEqual(services.compactMap { $0["NSMessage"] as? String }, ["signDocuments", "verifyDocuments"])
        for service in services {
            // macOS registers a service without this key but does not offer it, not even when an empty one would do.
            XCTAssertNotNil(service["NSRequiredContext"] as? [String: Any])
            XCTAssertFalse(try XCTUnwrap(service["NSSendFileTypes"] as? [String]).isEmpty)
        }
    }

    func testServiceNamesAreTranslated() throws {
        let services = try XCTUnwrap(plist("Info.plist")["NSServices"] as? [[String: Any]])
        let names = try services.map { try XCTUnwrap(($0["NSMenuItem"] as? [String: String])?["default"]) }
        for (language, sign) in ["ro": "Semnează cu eSemnBun", "en": "Sign with eSemnBun", "ru": "Подписать в eSemnBun"] {
            let menu = try plist("\(language).lproj/ServicesMenu.strings")
            XCTAssertEqual(Set(menu.keys), Set(names), language)
            XCTAssertEqual(menu["Sign with eSemnBun"] as? String, sign)
        }
    }
}
