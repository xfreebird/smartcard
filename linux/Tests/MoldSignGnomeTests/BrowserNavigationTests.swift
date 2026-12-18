import Foundation
import XCTest
@testable import MoldSignGnome

final class BrowserNavigationTests: XCTestCase {
    func testWebPagesAndThePagesOwnDocumentsLoad() {
        for address in ["https://msign.gov.md/#/", "http://example.md/a?b=c", "HTTPS://EXAMPLE.MD/", "https://localhost.cts.md:18443/certificates"] {
            XCTAssertEqual(BrowserNavigation.decide(address, clicked: false), .load, address)
            XCTAssertEqual(BrowserNavigation.decide(address, clicked: true), .load, address)
        }
        // Cloudflare's check builds an `about:srcdoc` frame; downloads a page prepares are `blob:` and `data:`.
        for address in ["about:blank", "about:srcdoc", "blob:https://example.md/3f6c", "data:text/plain,hello"] {
            XCTAssertEqual(BrowserNavigation.decide(address, clicked: false), .load, address)
        }
    }

    func testOnlyAClickedMailOrPhoneLinkIsHandedToTheDesktop() {
        for address in ["mailto:office@example.md", "tel:+37322000000", "MAILTO:office@example.md"] {
            XCTAssertEqual(BrowserNavigation.decide(address, clicked: true), .handOver, address)
            // A redirect or a script starts no program.
            XCTAssertEqual(BrowserNavigation.decide(address, clicked: false), .refuse, address)
        }
    }

    func testEverythingElseIsRefused() {
        let addresses = ["file:///etc/passwd", "javascript:alert(1)", "about:config", "ftp://example.md/file", "intent://scan",
                         "esemnbun://open", "https://", "https:///path", "not an address", ""]
        for address in addresses {
            XCTAssertEqual(BrowserNavigation.decide(address, clicked: true), .refuse, address)
            XCTAssertEqual(BrowserNavigation.decide(address, clicked: false), .refuse, address)
        }
        XCTAssertEqual(BrowserNavigation.decide(nil, clicked: true), .refuse)
    }

    func testAWebAddressNeedsAHost() throws {
        XCTAssertTrue(BrowserNavigation.isWebAddress(try XCTUnwrap(URL(string: "https://evo.gov.md"))))
        XCTAssertTrue(BrowserNavigation.isWebAddress(try XCTUnwrap(URL(string: "http://127.0.0.1:18480/x"))))
        XCTAssertFalse(BrowserNavigation.isWebAddress(try XCTUnwrap(URL(string: "mailto:office@example.md"))))
        XCTAssertFalse(BrowserNavigation.isWebAddress(try XCTUnwrap(URL(string: "https:/path"))))
    }
}
