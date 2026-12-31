import CAdwaita
import Foundation
import MoldSignKit
import XCTest
@testable import MoldSignGnome

/// The ID-card face and the placeholder cards, painted into off-screen cairo surfaces (no display needed).
final class CardArtTests: GnomeTestCase {
    #if os(Linux)
    func testJPEG2000PortraitDecodesInMemory() throws {
        // Six grey swatches, encoded with opj_compress -n 1. No document data.
        let fixture = try XCTUnwrap(Data(base64Encoded:
            "AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAAgAAAAMAAQcH" +
            "AAAAAAAPY29scgEAAAAAABEAAACBanAyY/9P/1EAKQAAAAAAAwAAAAIAAAAAAAAAAAAAAAMAAAACAAAA" +
            "AAAAAAAAAQcBAf9SAAwAAAABAAAEBAAB/1wABEBA/2QAHAABZVNlbW5CdW4gM3gyIHRlc3Qgc3dhdGNo" +
            "/5AACgAAAAAAGAAB/5PfgDgHjSH9ghQ//9k="))
        let texture = try XCTUnwrap(identityTexture(fixture))
        defer { g_object_unref(texture.raw) }
        XCTAssertEqual(gdk_paintable_get_intrinsic_width(texture), 3)
        XCTAssertEqual(gdk_paintable_get_intrinsic_height(texture), 2)
        XCTAssertNil(identityTexture(Data(fixture.prefix(20))))
    }
    #endif

    private func render(width: Int32 = CardArt.large.width, height: Int32 = CardArt.large.height,
                        _ draw: (OpaquePointer) -> Void) -> (opaque: Int, distinct: Int) {
        let surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height)!
        defer { cairo_surface_destroy(surface) }
        let cr = cairo_create(surface)!
        draw(cr)
        cairo_destroy(cr)
        cairo_surface_flush(surface)
        let stride = Int(cairo_image_surface_get_stride(surface))
        let data = cairo_image_surface_get_data(surface)!
        var opaque = 0
        var colors = Set<UInt32>()
        for y in 0..<Int(height) {
            let row = UnsafeRawPointer(data + y * stride).assumingMemoryBound(to: UInt32.self)
            for x in 0..<Int(width) {
                let pixel = row[x]
                if pixel >> 24 != 0 { opaque += 1 }
                colors.insert(pixel)
            }
        }
        return (opaque, colors.count)
    }

    private func face(_ state: CardArt.Face.State, values: Bool = true, chosen: Bool = false, showsReader: Bool = true) -> CardArt.Face {
        CardArt.Face(surname: values ? "MÎNDRU" : nil, givenNames: values ? "ȘTEFAN ALEXANDRU CONSTANTIN" : nil,
                     validUntil: values ? "14 01 2031" : nil, issuer: values ? "MDQSign" : nil, state: state,
                     reader: "Bit4id miniLector POCKET EVO 00 00", hueShift: CardArt.hueShift(sha1Hex: "ff00", fallback: ""),
                     showsReader: showsReader, reservesDisclosure: true, chosen: chosen)
    }

    func testEveryCardStatePaintsAFullCardFace() {
        let font = pango_font_description_from_string("Cantarell 11")
        defer { pango_font_description_free(font) }
        var results: [(Int, Int)] = []
        for state: CardArt.Face.State in [.ready, .reading, .busy, .problem("Cardul nu răspunde")] {
            results.append(render { CardArt.drawIDCard($0, width: 340, height: 210, face: face(state, values: state != .reading), font: font) })
        }
        results.append(render { CardArt.drawIDCard($0, width: 340, height: 210, face: face(.ready, chosen: true), font: nil) })
        results.append(render(width: CardArt.compact.width, height: CardArt.compact.height) {
            CardArt.drawIDCard($0, width: 260, height: 161, face: face(.ready, showsReader: false), font: font)
        })
        for (opaque, distinct) in results {
            XCTAssertGreaterThan(opaque, 340 * 210 / 2, "The face covers the card area")
            XCTAssertGreaterThan(distinct, 50, "Guilloche, chip, text and status strip are drawn")
        }
    }

    func testTokenIdentityKeepsOrganizationOnItsOwnLine() {
        XCTAssertEqual(CardItemContent.tokenIdentity(holder: "Test User", organization: nil), "Test User")
        XCTAssertEqual(CardItemContent.tokenIdentity(holder: "Test\nUser", organization: "Example\r\nCompany"),
                       "Test User\nExample Company")
    }

    func testEPass2003UsesTokenArtworkAndAccessibleName() {
        XCTAssertNotNil(CardArt.USBToken.ePass2003.illustration)
        let certificate = Fixtures.certificate(sha1: "token", isEPass2003: true)
        let slot = CardSlot(reader: "Reader", generation: 1, certificate: certificate)
        for expanded in [true, false] {
            let content = CardItemContent(card: slot, index: 0, count: 1, busy: false, selected: true, expanded: expanded)
            XCTAssertTrue(content.label.contains(TokenFamily.ePass2003.displayName))
            XCTAssertEqual(content.face.token, .ePass2003)
            XCTAssertEqual(content.face.tokenHolder, certificate.holder)
            XCTAssertTrue(content.label.contains(certificate.issuerName))
            XCTAssertEqual(content.face.validUntil, certificate.notAfter.map(Format.tokenDate))
            let (opaque, _) = render { CardArt.drawIDCard($0, width: 340, height: 210, face: content.face, font: nil) }
            XCTAssertGreaterThan(opaque, 340 * 210 / 2)
        }
    }

    func testEPass2003ChoiceAndBusyFacesFitBothWalletSizes() {
        checkTokenWallet(family: .ePass2003, choices: Fixtures.tokenChoices, artwork: .ePass2003)
    }

    func testSafeNetUsesThalesArtworkBeforeAndAfterSelectingAKey() {
        XCTAssertNotNil(CardArt.USBToken.safeNet.illustration)
        XCTAssertNotEqual(CardArt.USBToken.safeNet.illustration, CardArt.USBToken.ePass2003.illustration)
        XCTAssertEqual(CardArt.USBToken.safeNet.brand, "THALES")
        XCTAssertEqual(CardArt.USBToken.safeNet.title, "SafeNet eToken")
        checkTokenWallet(family: .idPrime, choices: Fixtures.safeNetChoices, artwork: .safeNet)
        checkTokenWallet(family: .safeNetJava, choices: Fixtures.safeNetClientChoices, artwork: .safeNet)
    }

    func testCryptoMate64UsesACSBrandAndGenericGlyphBeforeAndAfterSelection() {
        XCTAssertNil(CardArt.USBToken.cryptoMate64.illustration)
        XCTAssertEqual(CardArt.USBToken.cryptoMate64.brand, "ACS")
        XCTAssertEqual(CardArt.USBToken.cryptoMate64.title, "CryptoMate64")
        checkTokenWallet(family: .cryptoMate64, choices: Fixtures.cryptoMateChoices, artwork: .cryptoMate64)
    }

    private func checkTokenWallet(family: TokenFamily, choices: [SigningService.CertificateSummary], artwork: CardArt.USBToken) {
        let original = L10n.language
        defer { L10n.language = original }
        for language in ["en", "ro", "ru"] {
            L10n.language = language
            var slot = CardSlot(reader: "Reader", generation: 1, certificateChoices: choices)
            let prompt = CardItemContent(card: slot, index: 0, count: 1, busy: false, selected: true, expanded: true)
            XCTAssertTrue(prompt.label.contains(L10n.text(.token_signing_certificates)))
            XCTAssertEqual(prompt.face.tokenCertificateCount, 2)
            XCTAssertNil(prompt.face.tokenHolder)
            XCTAssertTrue(prompt.label.contains(family.displayName))
            XCTAssertEqual(prompt.face.token, artwork)
            slot.certificate = choices[1]
            let busy = CardItemContent(card: slot, index: 0, count: 1, busy: true, selected: true, expanded: true)
            XCTAssertTrue(busy.label.contains(L10n.text(.ui_signing)))
            XCTAssertTrue(busy.label.contains(family.displayName))
            XCTAssertEqual(busy.face.token, artwork)
            for size in [CardArt.large, CardArt.compact] {
                for face in [prompt.face, busy.face] {
                    let result = render(width: size.width, height: size.height) {
                        CardArt.drawIDCard($0, width: Double(size.width), height: Double(size.height), face: face, font: nil)
                    }
                    XCTAssertGreaterThan(result.opaque, Int(size.width * size.height) * 9 / 10)
                    XCTAssertGreaterThan(result.distinct, 100)
                }
            }
        }
    }

    func testPlaceholdersDrawTheirGlyphs() {
        let fg = CardArt.RGB(0x202020), danger = CardArt.RGB(0xC62828)
        for kind: CardArt.Placeholder in [.insertCard, .noReader, .error] {
            for scale in [1.0, 1.5] {
                let (opaque, distinct) = render {
                    CardArt.drawPlaceholder($0, kind, width: 340, height: 210, fg: fg, danger: danger, glyphCenterY: 90, glyphScale: scale)
                }
                XCTAssertGreaterThan(opaque, 1000, "\(kind)")
                XCTAssertGreaterThan(distinct, 3, "\(kind)")
            }
        }
        let (chip, _) = render(width: 60, height: 50) { CardArt.drawChip($0, x: 5, y: 5, width: 50, height: 40) }
        XCTAssertGreaterThan(chip, 1500)
    }

    func testHueShiftIsStableAndBounded() {
        XCTAssertEqual(CardArt.hueShift(sha1Hex: "00aa", fallback: "x"), -20)
        XCTAssertEqual(CardArt.hueShift(sha1Hex: "ffaa", fallback: "x"), 20)
        let fromReader = CardArt.hueShift(sha1Hex: nil, fallback: "Reader A")
        XCTAssertEqual(fromReader, CardArt.hueShift(sha1Hex: "z", fallback: "Reader A"))
        XCTAssertTrue((-20...20).contains(fromReader))
        let grey = CardArt.RGB(0x808080)
        XCTAssertEqual(grey.rotated(90).r, grey.r, accuracy: 1e-9)
        for color in [CardArt.RGB(0xFF2010), CardArt.RGB(0x10FF20), CardArt.RGB(0x1020FF), CardArt.RGB(0xF0D0E0)] {
            let back = color.rotated(120).rotated(240)
            XCTAssertEqual(back.r, color.r, accuracy: 1e-6)
            XCTAssertEqual(back.g, color.g, accuracy: 1e-6)
            XCTAssertEqual(back.b, color.b, accuracy: 1e-6)
        }
        XCTAssertEqual(CardArt.hsl(-120, 1, 0.5).b, 1, accuracy: 1e-9)
    }
}
