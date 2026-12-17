import XCTest
@testable import AppBatch

/// The language script the built-in browser gives every page (spec/browser/locale.js, generated).
final class BrowserLocaleScriptTests: XCTestCase {
    func testTheScriptCarriesTheAppsLanguage() {
        for language in ["ro", "en", "ru"] {
            let script = BrowserLocaleScript.source(language: language)
            XCTAssertTrue(script.contains("const language = \"\(language)\";"), language)
            XCTAssertFalse(script.contains("__APP_LANGUAGE__"))
        }
    }

    func testAnUnknownLanguageFallsBackToRomanian() {
        XCTAssertTrue(BrowserLocaleScript.source(language: "de").contains("const language = \"ro\";"))
        XCTAssertTrue(BrowserLocaleScript.source(language: "\"; alert(1); \"").contains("const language = \"ro\";"))
    }

    func testFramesAndABrowserThatAlreadySaysTheLanguageAreLeftAlone() {
        let script = BrowserLocaleScript.source(language: "en")
        XCTAssertTrue(script.contains("if (window.top !== window) return false;"))
        XCTAssertTrue(script.contains("own.startsWith(language + \"-\")"))
    }
}
