import CAdwaita
import Foundation
import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

/// PIN, consent, confirmation, onboarding and preferences dialogs, answered through their real responses.
final class DialogTests: GnomeTestCase {
    private var window: UnsafeMutablePointer<GtkWindow>!
    private var harness: ControllerHarness?

    override func setUpWithError() throws {
        try GTKTest.require()
        L10n.language = "en"
        window = GTKTest.window()
    }

    override func tearDown() {
        harness?.controller.shutdown()
        GTKTest.pump()
        if let window { GTKTest.dismissDialogs(window); GTKTest.close(window) }
        harness = nil
        L10n.language = nil
    }

    private var dialog: UnsafeMutablePointer<AdwDialog>? {
        GTKTest.pump(until: { GTKTest.visibleDialog(self.window) != nil }, timeout: 2)
        return GTKTest.visibleDialog(window)
    }

    private func passwordEntry(_ dialog: UnsafeMutablePointer<AdwDialog>) -> Widget {
        GTKTest.widgets(dialog.cast(), ofType: gtk_password_entry_get_type()).first!
    }

    /// The grey text an empty field shows.
    private func placeholder(_ entry: Widget) -> String? {
        var value = GValue()
        g_value_init(&value, g_type_from_name("gchararray"))
        defer { g_value_unset(&value) }
        g_object_get_property(entry.object, "placeholder-text", &value)
        return g_value_get_string(&value).map { String(cString: $0) }
    }

    private func pinLabel(_ dialog: UnsafeMutablePointer<AdwDialog>, named name: String) throws -> Widget {
        try XCTUnwrap(GTKTest.widgets(dialog.cast(), ofType: gtk_label_get_type()).first {
            String(cString: gtk_widget_get_name($0)) == name
        })
    }

    // MARK: - PIN

    func testPINDialogAcceptsOnlyFourToEightDigitsAndRemembers() throws {
        var entries: [PinEntry?] = []
        presentPINDialog(parent: window.widget, request: PinRequest(holder: "ION", purpose: "contract.pdf → PAdES-T", attemptsLeft: 2,
                                                                     canRemember: true, vaultProblem: nil)) { entries.append($0) }
        let pin = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: localized(.ui_attempts_remaining_value, "2")))
        XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 0)
        let entry = passwordEntry(pin)
        // respond() closes and may immediately destroy the dialog and its
        // children. Keep this one field alive for the post-dismissal check.
        _ = g_object_ref(entry.raw)
        defer { g_object_unref(entry.raw) }
        GTKTest.setText(entry, "12a3-45678901")
        XCTAssertEqual(String(cString: gtk_editable_get_text(entry.opaque)), "12345678")
        XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 1)
        GTKTest.setText(entry, "12")
        XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 0)
        GTKTest.setText(entry, "1234")
        let remember = GTKTest.row(pin.cast(), titled: L10n.text(.ui_remember_pin))
        GTKTest.setActive(remember, true)
        GTKTest.respond(pin, "sign")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0]?.pin, "1234")
        XCTAssertEqual(entries[0]?.remember, true)
        XCTAssertEqual(String(cString: gtk_editable_get_text(entry.opaque)), "", "The PIN is cleared from the field")
    }

    func testRomanianCardPINDialogIsTheSameSheetForItsSigningPINOfSixToTwelveCharacters() throws {
        var entries: [PinEntry?] = []
        presentPINDialog(parent: window.widget, request: PinRequest(holder: "IONESCU ANA", purpose: "contract.pdf → PDF signature", attemptsLeft: 2,
                                                                     canRemember: true, vaultProblem: nil, country: .romania)) { entries.append($0) }
        let pin = try XCTUnwrap(dialog)
        XCTAssertEqual(String(cString: adw_alert_dialog_get_heading(pin.cast())), L10n.text(.ui_pin))
        XCTAssertEqual(String(cString: gtk_label_get_text(try pinLabel(pin, named: "pin-role-label").opaque)), L10n.text(.ro_signing_pin))
        let hint = String(cString: gtk_label_get_text(try pinLabel(pin, named: "pin-format").opaque))
        XCTAssertEqual(hint, "Use the signing PIN (6–12 characters), which differs from the authentication PIN.")
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: localized(.ui_attempts_remaining_value, "2")))
        XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 0)
        let entry = passwordEntry(pin)
        _ = g_object_ref(entry.raw)
        defer { g_object_unref(entry.raw) }
        XCTAssertEqual(placeholder(entry), "6–12 characters")
        XCTAssertTrue(gtk_widget_has_css_class(entry, "pin-entry") != 0, "The field looks like the Moldovan card's")
        func typed() -> String { String(cString: gtk_editable_get_text(entry.opaque)) }
        func enabled() -> Bool { adw_alert_dialog_get_response_enabled(pin.cast(), "sign") != 0 }
        // Letters and signs are part of this PIN: nothing typed is dropped or cut, and the action follows the length.
        GTKTest.setText(entry, "12a3-45678901")
        XCTAssertEqual(typed(), "12a3-45678901")
        XCTAssertFalse(enabled(), "Thirteen characters")
        GTKTest.setText(entry, "12a3-4567890")
        XCTAssertEqual(typed(), "12a3-4567890")
        XCTAssertTrue(enabled(), "Twelve characters")
        for short in ["1234", "12345", "Ab-12"] {
            GTKTest.setText(entry, short)
            XCTAssertEqual(typed(), short)
            XCTAssertFalse(enabled(), "\(short.count) characters")
        }
        GTKTest.setText(entry, "parolă")
        XCTAssertEqual(typed(), "parolă")
        XCTAssertFalse(enabled(), "A letter the card has no byte for is not sent")
        GTKTest.setText(entry, "012345")
        XCTAssertTrue(enabled(), "Six digits, as the card is issued")
        GTKTest.setText(entry, "Semn#2027 ok")
        XCTAssertTrue(enabled())
        try GTKTest.captureEvidence("romanian-signing-pin")
        // Saving is offered exactly as for a Moldovan card.
        GTKTest.setActive(GTKTest.row(pin.cast(), titled: L10n.text(.ui_remember_pin)), true)
        GTKTest.respond(pin, "sign")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0]?.pin, "Semn#2027 ok", "The PIN goes on exactly as typed")
        XCTAssertEqual(entries[0]?.remember, true)
        XCTAssertEqual(typed(), "", "The PIN is cleared from the field")
    }

    /// The hint and the placeholder in the three languages, as the catalog has them for this card.
    func testRomanianSigningPINTextsSaySixToTwelveCharactersInEveryLanguage() {
        let expected = [
            "ro": ("Folosește PIN-ul de semnare (6–12 caractere), diferit de PIN-ul de autentificare.", "6–12 caractere"),
            "en": ("Use the signing PIN (6–12 characters), which differs from the authentication PIN.", "6–12 characters"),
            "ru": ("Используйте PIN-код подписи (6–12 символов), а не PIN-код аутентификации.", "6–12 символов"),
        ]
        for (language, texts) in expected {
            L10n.language = language
            XCTAssertEqual(L10n.text(.ro_pin_hint), texts.0, language)
            XCTAssertEqual(L10n.text(.ro_digits), texts.1, language)
        }
        L10n.language = "en"
    }

    // MARK: - A Romanian card's photo and handwritten signature

    /// The photo and the handwritten signature a pictures dialog shows: the icons of its header are not these.
    private func pictures(_ dialog: UnsafeMutablePointer<AdwDialog>) -> [Widget] {
        GTKTest.widgets(dialog.cast(), ofType: gtk_image_get_type()).filter {
            gtk_image_get_storage_type($0.opaque) == GTK_IMAGE_PAINTABLE
        }
    }

    /// A Romanian card in the first reader, as the core reports the certificate of the scripted card, and
    /// the pictures dialog of that card with its form filled in. `read` is the button that starts the read.
    private func romanianPicturesForm(_ h: ControllerHarness, _ card: ScriptedRomanianCard) throws
        -> (dialog: UnsafeMutablePointer<AdwDialog>, read: Widget, identity: SigningService.CertificateSummary) {
        harness = h
        let identity = SigningService.CertificateSummary(eid: card.certificate)
        h.cardData.certificates[Fixtures.readers[0]] = identity
        h.insert(1)
        XCTAssertEqual(h.controller.certificate?.country, .romania)
        presentRomanianImages(parent: window, controller: h.controller)
        let shown = try XCTUnwrap(dialog)
        // libadwaita 1.5 ignores a close while the sheet is still opening.
        GTKTest.pump(0.5)
        XCTAssertEqual(String(cString: adw_dialog_get_title(shown)), L10n.text(.ro_images_title))
        // The form: what the number is for, a field for it, and Read, which waits for six digits.
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: L10n.text(.ro_images_hint)))
        let photo = try XCTUnwrap(GTKTest.buttons(shown.cast(), labelled: L10n.text(.linux_scan_file)).first)
        XCTAssertNotEqual(gtk_widget_get_sensitive(photo), 0)
        XCTAssertNotNil(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_can_scan)).first)
        let entry = try XCTUnwrap(GTKTest.widgets(shown.cast(), ofType: gtk_entry_get_type()).first)
        XCTAssertEqual(placeholder(entry), L10n.text(.ro_can))
        let read = try XCTUnwrap(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_read_images)).first)
        XCTAssertEqual(gtk_widget_get_sensitive(read), 0)
        GTKTest.setText(entry, "24681")
        XCTAssertEqual(gtk_widget_get_sensitive(read), 0, "Five digits are not the number")
        GTKTest.setText(entry, "246810")
        XCTAssertNotEqual(gtk_widget_get_sensitive(read), 0)
        return (shown, read, identity)
    }

    /// With the card in a reader the dialog asks for the number printed on it (CAN) and reads: one read for
    /// the press, of that card in its reader, and no PIN. What was read is shown, and each part is kept on this
    /// computer only when the person asks for it.
    func testARomanianCardsPicturesDialogReadsThemThroughTheReaderAndSavesTheSignature() throws {
        let card = try ScriptedRomanianCard()
        let h = ControllerHarness(cards: 0)
        let images = try Fixtures.romanianImages(certificate: card.certificate)
        // The card's side of the read: the core's own tests read a whole simulated card.
        let asked = Locked<[String]>([])
        h.controller.romanianImagesReader = { reader, certificate, can in
            let matches = certificate == card.certificate && can == "246810"
            asked.value = asked.value + [reader + (matches ? "" : " with another card or number")]
            return images
        }
        let (shown, read, identity) = try romanianPicturesForm(h, card)
        try GTKTest.captureEvidence("romanian-pictures-read-form")
        GTKTest.click(read)
        XCTAssertTrue(GTKTest.pump(until: { h.controller.identityCards.ceiImages != nil }, timeout: 3))
        GTKTest.pump()
        XCTAssertEqual(asked.value, [Fixtures.readers[0]], "One read, of this card, with the number that was typed")
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertTrue(h.pinRequests.isEmpty)
        // What was read: the holder, the photo and the handwritten signature, and nothing to type any more.
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: identity.holder))
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: L10n.text(.ro_handwriting)))
        XCTAssertEqual(pictures(shown).count, 2)
        XCTAssertTrue(GTKTest.widgets(shown.cast(), ofType: gtk_editable_get_type()).isEmpty)
        XCTAssertTrue(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_read_images)).isEmpty)
        XCTAssertFalse(GTKTest.contains(shown.cast(), text: L10n.text(.ro_images_nfc_only)))
        // Nothing is kept until it is asked for.
        XCTAssertTrue(h.previewVault.saves.isEmpty)
        XCTAssertFalse(h.controller.identityCards.hasCeiCopies(identity.sha1Hex))
        XCTAssertEqual(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_save_photo)).count, 1)
        let save = try XCTUnwrap(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_save_ink)).first)
        GTKTest.click(save)
        XCTAssertTrue(GTKTest.pump(until: { h.controller.identityCards.hasCei(identity.sha1Hex, .signature) }, timeout: 3))
        GTKTest.pump()
        // The signature alone, for this card alone, where the other previews are kept and not beside a PIN.
        XCTAssertEqual(h.previewVault.saves.map(\.certID), [identity.sha1Hex + ".signature"])
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertFalse(h.controller.identityCards.hasCei(identity.sha1Hex, .details))
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: L10n.text(.ro_ink_saved)))
        XCTAssertTrue(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_save_ink)).isEmpty)
        XCTAssertEqual(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_save_photo)).count, 1)
        try GTKTest.captureEvidence("romanian-pictures-read-and-signature-saved")

        // The card leaves the reader: what was read from it is no longer shown. The copy stays.
        h.monitor.emit(ReaderSnapshot(slots: []))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) == nil }, timeout: 3))
        XCTAssertNil(h.controller.identityCards.ceiImages)
        XCTAssertTrue(h.controller.identityCards.hasCei(identity.sha1Hex, .signature))
        XCTAssertEqual(asked.value.count, 1)
    }

    /// A card may keep its pictures for the contactless channel. The core is asked once, with the scripted
    /// card, which refuses the first file on the way there: the dialog says that they are read with a phone,
    /// says nothing about the number, offers no second read while it is open, and the card sees no PIN.
    func testARomanianCardThatRefusesItsPicturesThroughTheReaderGetsTheSentenceAboutThePhoneAndNoPIN() throws {
        let card = try ScriptedRomanianCard()
        card.readerName = Fixtures.readers[0]
        card.cardAccessStatus = 0x6A82
        let opened = Locked(0)
        let h = ControllerHarness(cards: 0, transport: { _ in opened.value += 1; return card })
        let (shown, read, identity) = try romanianPicturesForm(h, card)
        XCTAssertEqual(opened.value, 0, "Nothing is asked of the card before the press")
        GTKTest.click(read)
        XCTAssertTrue(GTKTest.pump(until: {
            !GTKTest.widgets(shown.cast(), ofType: adw_status_page_get_type()).isEmpty
        }, timeout: 5))
        GTKTest.pump()
        let sentence = "This card did not give its photo and handwritten signature through the reader. "
            + "Read them with eSemnBun on a phone, over NFC."
        XCTAssertEqual(L10n.text(.ro_images_nfc_only), sentence)
        let page = try XCTUnwrap(GTKTest.widgets(shown.cast(), ofType: adw_status_page_get_type()).first)
        XCTAssertEqual(adw_status_page_get_description(page.opaque).map { String(cString: $0) }, escapeMarkup(sentence))
        XCTAssertEqual(adw_status_page_get_icon_name(page.opaque).map { String(cString: $0) }, "phone-symbolic")
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: sentence), "\(GTKTest.texts(shown.cast()))")
        // Not the text of a failed read, and no word about the number: the card never judged it.
        XCTAssertFalse(GTKTest.contains(shown.cast(), text: L10n.text(.ro_images_failed)))
        XCTAssertFalse(GTKTest.texts(shown.cast()).contains { $0.contains("CAN") })
        // The read is not offered again while this dialog is open.
        XCTAssertTrue(GTKTest.widgets(shown.cast(), ofType: gtk_editable_get_type()).isEmpty)
        XCTAssertTrue(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ro_read_images)).isEmpty)
        try GTKTest.captureEvidence("romanian-pictures-read-with-a-phone")
        h.settle()
        // One attempt: the card was opened once and asked for two files. No PIN, no key agreement, no signature.
        XCTAssertEqual(opened.value, 1)
        XCTAssertEqual(card.instructions, [0xA4, 0xA4])
        XCTAssertEqual(card.count(0x20), 0)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertNil(h.controller.identityCards.ceiImages)
        XCTAssertFalse(h.controller.identityCards.hasCeiCopies(identity.sha1Hex))
        XCTAssertTrue(h.previewVault.saves.isEmpty)
        // The card is still a card that signs, and a read can be tried from a dialog opened anew.
        XCTAssertTrue(h.controller.canReadRomanianImages())
    }

    /// Any other end of the read is a failed read: what the card answered for the file was not the file, or
    /// the card spoke about the number (63xx), which stays its word about the number. The dialog shows the
    /// failure text, not the sentence about the phone. One attempt for the press, and no PIN.
    func testAFailedReadOfARomanianCardsPicturesShowsTheFailureText() throws {
        for status in [UInt16(0x9000), 0x63C2] {
            let card = try ScriptedRomanianCard()
            card.readerName = Fixtures.readers[0]
            card.cardAccessStatus = status
            let opened = Locked(0)
            let h = ControllerHarness(cards: 0, transport: { _ in opened.value += 1; return card })
            let (shown, read, _) = try romanianPicturesForm(h, card)
            GTKTest.click(read)
            let failure = L10n.text(.ro_images_failed)
            XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(shown.cast(), text: failure) }, timeout: 5),
                          "\(GTKTest.texts(shown.cast()))")
            XCTAssertEqual(failure, "Could not read or verify the images. Check the CEI and CAN.")
            XCTAssertTrue(GTKTest.widgets(shown.cast(), ofType: adw_status_page_get_type()).isEmpty)
            XCTAssertFalse(GTKTest.contains(shown.cast(), text: L10n.text(.ro_images_nfc_only)))
            XCTAssertTrue(GTKTest.widgets(shown.cast(), ofType: gtk_editable_get_type()).isEmpty)
            h.settle()
            XCTAssertEqual(opened.value, 1, "Nothing is tried again")
            XCTAssertEqual(card.count(0x20), 0)
            XCTAssertTrue(h.pinRequests.isEmpty)
            XCTAssertNil(h.controller.identityCards.ceiImages)
            if status == 0x9000 { try GTKTest.captureEvidence("romanian-pictures-read-failed") }
            adw_dialog_close(shown)
            XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) == nil }, timeout: 2))
            // The next card gets a controller of its own.
            h.controller.shutdown()
            harness = nil
            GTKTest.pump()
        }
    }

    /// The copies this computer keeps, without the card: Saved cards opens them, and each is deleted by
    /// itself. With the card in a reader again the dialog offers both, the kept copy and a fresh read.
    func testAKeptCopyOfARomanianCardsPicturesIsOpenedShownAndDeleted() throws {
        let card = try ScriptedRomanianCard()
        let h = ControllerHarness(cards: 0)
        harness = h
        let identity = SigningService.CertificateSummary(eid: card.certificate)
        let id = identity.sha1Hex
        let directory = h.controller.identityCards
        XCTAssertTrue(h.keepRomanianPictures(try Fixtures.romanianImages(certificate: card.certificate), [.details, .signature]))
        XCTAssertEqual(Set(h.previewVault.stored.keys), [id + ".details", id + ".signature"])
        XCTAssertTrue(directory.isRomanian(id))
        XCTAssertNil(directory.ceiImages, "Kept, and closed")

        // Away: nothing can be read, and the row opens what is kept.
        XCTAssertFalse(h.controller.canReadRomanianImages(id))
        showSavedCards(parent: window.widget, controller: h.controller)
        let cards = try XCTUnwrap(dialog)
        GTKTest.pump(0.5)
        XCTAssertTrue(GTKTest.buttons(cards.cast(), labelled: L10n.text(.identity_read)).isEmpty)
        let open = try XCTUnwrap(GTKTest.buttons(cards.cast(), labelled: L10n.text(.identity_preview_open)).first)
        XCTAssertNotEqual(gtk_widget_get_sensitive(open), 0)
        GTKTest.click(open)
        XCTAssertTrue(GTKTest.pump(until: { directory.ceiImages != nil }, timeout: 3))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) != cards }, timeout: 2))
        GTKTest.pump(0.5)
        let away = try XCTUnwrap(GTKTest.visibleDialog(window))
        XCTAssertEqual(String(cString: adw_dialog_get_title(away)), L10n.text(.ro_images_title))
        XCTAssertTrue(GTKTest.contains(away.cast(), text: identity.holder))
        XCTAssertEqual(pictures(away).count, 2)
        XCTAssertTrue(GTKTest.contains(away.cast(), text: L10n.text(.ro_photo_saved)))
        XCTAssertTrue(GTKTest.contains(away.cast(), text: L10n.text(.ro_ink_saved)))
        XCTAssertTrue(GTKTest.buttons(away.cast(), labelled: L10n.text(.ro_save_ink)).isEmpty)
        XCTAssertTrue(GTKTest.widgets(away.cast(), ofType: gtk_editable_get_type()).isEmpty, "No card, no form")
        try GTKTest.captureEvidence("romanian-pictures-kept-copy")
        GTKTest.dismissDialogs(window)
        directory.lockCei()
        h.settle()

        // In a reader: the kept copy is opened with its button, beside the form for a fresh read.
        h.cardData.certificates[Fixtures.readers[0]] = identity
        h.insert(1)
        presentRomanianImages(parent: window, controller: h.controller)
        let present = try XCTUnwrap(dialog)
        GTKTest.pump(0.5)
        XCTAssertEqual(GTKTest.buttons(present.cast(), labelled: L10n.text(.ro_read_images)).count, 1)
        let unlock = try XCTUnwrap(GTKTest.buttons(present.cast(), labelled: L10n.text(.ro_unlock)).first)
        GTKTest.click(unlock)
        XCTAssertTrue(GTKTest.pump(until: { directory.ceiImages != nil }, timeout: 3))
        GTKTest.pump()
        XCTAssertEqual(pictures(present).count, 2)
        XCTAssertTrue(GTKTest.buttons(present.cast(), labelled: L10n.text(.ro_read_images)).isEmpty)
        GTKTest.dismissDialogs(window)
        directory.lockCei()
        h.settle()

        // Deleting the signature leaves the photo with the details, and the other way round.
        presentRomanianImages(parent: window, controller: h.controller)
        let kept = try XCTUnwrap(dialog)
        GTKTest.pump(0.5)
        XCTAssertEqual(GTKTest.buttons(kept.cast(), labelled: L10n.text(.ro_delete_photo)).count, 1)
        GTKTest.click(try XCTUnwrap(GTKTest.buttons(kept.cast(), labelled: L10n.text(.ro_delete_ink)).first))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) != kept }, timeout: 2))
        GTKTest.respond(GTKTest.visibleDialog(window), "delete")
        XCTAssertTrue(GTKTest.pump(until: { !directory.hasCei(id, .signature) }, timeout: 3))
        h.settle()
        XCTAssertEqual(Set(h.previewVault.stored.keys), [id + ".details"])
        XCTAssertTrue(directory.hasCei(id, .details))
        XCTAssertTrue(directory.hasCeiCopies(id))
        XCTAssertNil(directory.ceiImages)
        XCTAssertTrue(h.pinRequests.isEmpty)
    }

    /// The sentence in the three languages, as the catalog has it.
    func testTheSentenceAboutARomanianCardsPicturesInEveryLanguage() {
        let expected = [
            "ro": "Cartea nu a oferit fotografia și semnătura olografă prin cititor. Citește-le cu eSemnBun pe telefon, prin NFC.",
            "en": "This card did not give its photo and handwritten signature through the reader. Read them with eSemnBun on a phone, over NFC.",
            "ru": "Карта не выдала фотографию и собственноручную подпись через считыватель. Считайте их в eSemnBun на телефоне, через NFC.",
        ]
        for (language, sentence) in expected {
            L10n.language = language
            XCTAssertEqual(L10n.text(.ro_images_nfc_only), sentence, language)
        }
        L10n.language = "en"
    }

    func testEPass2003PINDialogPreservesPunctuationAndRejectsInvalidInputWithoutTruncation() throws {
        var result: PinEntry?
        presentPINDialog(parent: window.widget, request: PinRequest(holder: "TEST", purpose: "example.pdf", attemptsLeft: nil,
                                                                     canRemember: false, vaultProblem: nil, tokenPIN: .ePass2003)) { result = $0 }
        let pin = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.rows(pin.cast(), titled: L10n.text(.ui_remember_pin)).isEmpty)
        let field = passwordEntry(pin)
        for value in ["aB#", "aB#9ț", String(repeating: "x", count: 17)] {
            GTKTest.setText(field, value)
            XCTAssertEqual(String(cString: gtk_editable_get_text(field.opaque)), value)
            XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 0)
        }
        GTKTest.setText(field, "aB#9 mixed")
        XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 1)
        GTKTest.pump(0.5)
        GTKTest.respond(pin, "sign")
        XCTAssertEqual(result?.pin, "aB#9 mixed")
        XCTAssertEqual(result?.remember, false)
    }

    func testSafeNetUserPINDialog() throws {
        try checkSafeNetPIN(.safeNetUser, description: .token_safenet_pin_description)
    }

    func testSafeNetSignaturePINDialog() throws {
        try checkSafeNetPIN(.safeNetSignature, description: .token_safenet_signature_pin_description)
    }

    func testSafeNetClientPINPreservesPrintableASCIIWithoutTruncationOrSaving() throws {
        try checkClientPIN(.safeNetClient, family: .safeNetJava, description: .token_safenet_client_pin_description)
    }

    func testCryptoMateClientPINPreservesPrintableASCIIWithoutTruncationOrSaving() throws {
        try checkClientPIN(.cryptoMateClient, family: .cryptoMate64, description: .token_cryptomate_client_pin_description)
    }

    private func checkClientPIN(_ type: PinRequest.TokenPIN, family: TokenFamily, description: L10n.Key) throws {
        var result: PinEntry?
        let request = PinRequest(holder: "TEST", purpose: "example.pdf", attemptsLeft: nil,
                                 canRemember: false, vaultProblem: nil, tokenPIN: type)
        presentPINDialog(parent: window.widget, request: request) { result = $0 }
        let pin = try XCTUnwrap(dialog)
        XCTAssertTrue(String(cString: adw_alert_dialog_get_heading(pin.cast())).contains(family.displayName))
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: L10n.text(description)))
        // Installed clients' PINs can be saved too: the prompt no longer says otherwise.
        XCTAssertFalse(GTKTest.contains(pin.cast(), text: L10n.text(.token_client_pin_no_save)))
        XCTAssertTrue(GTKTest.rows(pin.cast(), titled: L10n.text(.ui_remember_pin)).isEmpty)
        let field = passwordEntry(pin)
        let example = String(repeating: " A#9", count: 16)
        for value in ["123", "1234ț", "1234\t", example + "X"] {
            GTKTest.setText(field, value)
            XCTAssertEqual(String(cString: gtk_editable_get_text(field.opaque)), value)
            XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 0)
        }
        GTKTest.setText(field, example)
        XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 1)
        GTKTest.pump(0.5)
        GTKTest.respond(pin, "sign")
        XCTAssertEqual(result?.pin, example)
        XCTAssertEqual(result?.remember, false)
    }

    private func checkSafeNetPIN(_ type: PinRequest.TokenPIN, description: L10n.Key) throws {
        var result: PinEntry?
        let request = PinRequest(holder: "TEST", purpose: "example.pdf", attemptsLeft: nil,
                                 canRemember: false, vaultProblem: nil, tokenPIN: type)
        presentPINDialog(parent: window.widget, request: request) { result = $0 }
        let pin = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: L10n.text(description)))
        XCTAssertTrue(GTKTest.rows(pin.cast(), titled: L10n.text(.ui_remember_pin)).isEmpty)
        let field = passwordEntry(pin)
        for value in ["123", "1234A", "12 34", "１２３４", "12345678901234567"] {
            GTKTest.setText(field, value)
            XCTAssertEqual(String(cString: gtk_editable_get_text(field.opaque)), value)
            XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 0)
        }
        GTKTest.setText(field, "0123456789012345")
        XCTAssertEqual(adw_alert_dialog_get_response_enabled(pin.cast(), "sign"), 1)
        GTKTest.pump(0.5)
        GTKTest.respond(pin, "sign")
        XCTAssertEqual(result?.pin, "0123456789012345")
        XCTAssertEqual(result?.remember, false)
    }

    func testNativeTokenPINDialogOffersSecureRememberingButInstalledClientsDoNot() throws {
        for type in [PinRequest.TokenPIN.ePass2003, .safeNetUser, .safeNetSignature] {
            var result: PinEntry?
            presentPINDialog(parent: window.widget, request: PinRequest(holder: "TEST", purpose: "example.pdf",
                attemptsLeft: nil, canRemember: true, vaultProblem: nil, tokenPIN: type,
                certificateFingerprint: String(repeating: "abcdef01", count: 8))) { result = $0 }
            let prompt = try XCTUnwrap(dialog)
            let body = String(cString: gtk_label_get_text(try pinLabel(prompt, named: "pin-context").opaque))
            XCTAssertTrue(body.contains("example.pdf"))
            XCTAssertTrue(body.contains("TEST"))
            let fingerprint = try pinLabel(prompt, named: "certificate-fingerprint")
            XCTAssertEqual(String(cString: gtk_label_get_text(fingerprint.opaque)), Array(repeating: "ABCDEF01", count: 8).joined(separator: " "))
            XCTAssertNotEqual(gtk_label_get_selectable(fingerprint.opaque), 0)
            XCTAssertTrue(GTKTest.contains(prompt.cast(), text: L10n.text(.token_remember_detail)))
            XCTAssertFalse(GTKTest.contains(prompt.cast(), text: L10n.text(.token_client_pin_no_save)))
            XCTAssertFalse(GTKTest.contains(prompt.cast(), text: L10n.text(.ui_in_gnome_keyring_only_for_this_card)))
            let row = try XCTUnwrap(GTKTest.rows(prompt.cast(), titled: L10n.text(.ui_remember_pin)).first)
            GTKTest.setActive(row, true)
            try GTKTest.captureEvidence("native-pin-" + String(describing: type))
            GTKTest.setText(passwordEntry(prompt), type == .ePass2003 ? "Example A#9" : "123456")
            GTKTest.respond(prompt, "sign")
            XCTAssertEqual(result?.remember, true)
        }
    }

    func testPINDialogCancelAndKeyringProblem() throws {
        var entries: [PinEntry?] = []
        presentPINDialog(parent: window.widget, request: PinRequest(holder: "ION", purpose: "x", attemptsLeft: 3,
                                                                     canRemember: false, vaultProblem: "Keyring locked")) { entries.append($0) }
        let pin = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: "Keyring locked"))
        XCTAssertTrue(GTKTest.rows(pin.cast(), titled: L10n.text(.ui_remember_pin)).isEmpty)
        GTKTest.setText(passwordEntry(pin), "123456")
        GTKTest.respond(pin, "cancel")
        XCTAssertEqual(entries.count, 1)
        XCTAssertNil(entries[0])
        presentPINDialog(parent: window.widget, request: PinRequest(holder: "ION", purpose: "x", attemptsLeft: nil,
                                                                     canRemember: false, vaultProblem: nil)) { entries.append($0) }
        GTKTest.respond(dialog, "sign")
        XCTAssertNil(entries[1] ?? nil, "Sign without a valid PIN is no PIN")
    }

    func testMPassPINDialogNamesSeparateSACCredentialAndOffersSaving() throws {
        var result: PinEntry?
        presentPINDialog(parent: window.widget, request: PinRequest(holder: "TEST USER", purpose: "mpass.gov.md · Sign-in",
            attemptsLeft: nil, canRemember: true, vaultProblem: nil, fromBrowser: true, tokenPIN: .safeNetMPass,
            certificateFingerprint: String(repeating: "abcdef01", count: 8))) { result = $0 }
        let pin = try browserDialog()
        XCTAssertEqual(String(cString: adw_alert_dialog_get_heading(pin.cast())), L10n.text(.token_mpass_pin_title))
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: L10n.text(.token_mpass_sac_pin_label)))
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: L10n.text(.token_mpass_sac_pin_hint)))
        let remember = try XCTUnwrap(GTKTest.rows(pin.cast(), titled: L10n.text(.ui_remember_pin)).first)
        adw_switch_row_set_active(remember.opaque, 1)
        XCTAssertFalse(GTKTest.contains(pin.cast(), text: L10n.text(.token_client_pin_no_save)))
        XCTAssertFalse(GTKTest.contains(pin.cast(), text: L10n.text(.token_safenet_pin_hint)))
        let body = String(cString: gtk_label_get_text(try pinLabel(pin, named: "pin-context").opaque))
        XCTAssertTrue(body.contains("TEST USER") && body.contains("mpass.gov.md"))
        XCTAssertTrue(GTKTest.contains(pin.cast(), text: Array(repeating: "ABCDEF01", count: 8).joined(separator: " ")))
        try GTKTest.captureEvidence("mpass-sac-manual-pin")
        GTKTest.setText(passwordEntry(pin), "123456")
        GTKTest.respond(pin, "sign")
        XCTAssertEqual(result?.pin, "123456")
        XCTAssertEqual(result?.remember, true)
    }

    func testPINRolesAndFormatStayVisibleAboveAndBelowTheFilledSecureField() throws {
        let cases: [(PinRequest.TokenPIN?, L10n.Key, L10n.Key, String)] = [
            (nil, .ui_qscd_pin, .ui_48_digits, "1234"),
            (.ePass2003, .token_pin_role_user, .token_pin_format_characters_4_16, "Test A#9"),
            (.safeNetUser, .token_pin_role_user, .token_pin_format_digits_4_16, "123456"),
            (.safeNetSignature, .token_pin_role_signature, .token_pin_format_digits_4_16, "123456"),
            (.safeNetMPass, .token_mpass_sac_pin_label, .token_pin_format_digits_4_16, "123456"),
            (.safeNetClient, .token_safenet_client_pin_label, .token_pin_format_characters_4_64, "Test A#9"),
            (.cryptoMateClient, .token_pin_role_user, .token_pin_format_characters_4_64, "Test A#9")]
        for (kind, role, format, input) in cases {
            presentPINDialog(parent: window.widget, request: PinRequest(holder: "TEST USER", purpose: "example.pdf",
                attemptsLeft: nil, canRemember: false, vaultProblem: nil, tokenPIN: kind)) { _ in }
            let prompt = try XCTUnwrap(dialog)
            let field = passwordEntry(prompt)
            let roleLabel = try pinLabel(prompt, named: "pin-role-label")
            let formatLabel = try pinLabel(prompt, named: "pin-format")
            XCTAssertEqual(String(cString: gtk_label_get_text(roleLabel.opaque)), L10n.text(role))
            XCTAssertEqual(gtk_widget_get_next_sibling(roleLabel), field)
            XCTAssertEqual(gtk_editable_get_alignment(field.opaque), 0)
            XCTAssertEqual(gtk_label_get_xalign(try pinLabel(prompt, named: "pin-context").opaque), 0)
            let capture = "pin-layout-" + (kind.map { String(describing: $0) } ?? "eid")
            try GTKTest.captureEvidence(capture + "-empty")
            GTKTest.setText(field, input)
            XCTAssertEqual(String(cString: gtk_label_get_text(formatLabel.opaque)), L10n.text(format))
            XCTAssertNotEqual(gtk_widget_is_visible(roleLabel), 0)
            XCTAssertNotEqual(gtk_widget_is_visible(formatLabel), 0)
            XCTAssertEqual(adw_alert_dialog_get_response_enabled(prompt.cast(), "sign"), 1)
            try GTKTest.captureEvidence(capture + "-filled")
            GTKTest.respond(prompt, "cancel")
        }
    }

    func testMPassConsentNamesSACCredentialWithoutImplyingNativeUserPIN() throws {
        var request = BridgeRequest(origin: "https://mpass.gov.md", operation: .signData, documentName: "MPass sign-in",
            contentBytes: 128, format: "XAdES-T", pinIncluded: false, algorithm: "SHA-1", isIDPrime: true)
        request.usesIDPrimeMPassProvider = true
        var answer: ConsentAnswer?
        presentConsentDialog(parent: window.widget, consent: ConsentRequest(request: request, holder: "TEST USER",
            hasStoredPIN: false)) { answer = $0 }
        let consent = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.contains(consent.cast(), text: L10n.text(.token_mpass_sac_pin_label)))
        XCTAssertTrue(GTKTest.contains(consent.cast(), text: L10n.text(.token_mpass_sac_pin_source)))
        XCTAssertFalse(GTKTest.contains(consent.cast(), text: L10n.text(.token_safenet_pin_hint)))
        XCTAssertTrue(GTKTest.rows(consent.cast(), titled: L10n.text(.ui_trust_this_site_for_10_minutes)).isEmpty)
        try GTKTest.captureEvidence("mpass-sac-consent")
        GTKTest.respond(consent, "deny")
        XCTAssertEqual(answer, .deny)
    }

    // MARK: - PIN change

    func testChangePINDialogChecksThePINsRunsTheChangeAndSaysHowItEnded() throws {
        let h = ControllerHarness(cards: 1)
        harness = h
        var sent: [[String]] = []
        var failure: Error? = PINChangeError.wrongPIN(remaining: 9)
        h.controller.pinChanger = { current, new, _, _, _ in
            sent.append([current, new])
            if let failure { throw failure }
            return CardPINStatus(triesLeft: 10, maxTries: 10)
        }
        var closed = 0
        let target = try XCTUnwrap(h.controller.pinChangeTarget)
        let change = try XCTUnwrap(ChangePINDialog(controller: h.controller, target: target, parent: window.widget) { closed += 1 })
        let shown = try XCTUnwrap(dialog)
        func text(_ entry: Widget) -> String { String(cString: gtk_editable_get_text(entry.opaque)) }
        let entries = GTKTest.widgets(shown.cast(), ofType: adw_password_entry_row_get_type())
        XCTAssertEqual(entries.count, 3)
        let submit = try XCTUnwrap(GTKTest.buttons(shown.cast(), labelled: L10n.text(.pin_change_title)).last)
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 0)

        GTKTest.setText(entries[0], "11112222")
        GTKTest.setText(entries[1], "8765a1234999")
        XCTAssertEqual(text(entries[1]), "87651234", "The new PIN takes eight digits")
        GTKTest.setText(entries[2], "87651235")
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: L10n.text(.pin_change_mismatch)))
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 0)
        GTKTest.setText(entries[2], "87651234")
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 1)

        GTKTest.click(submit)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(shown.cast(), text: localized(.pin_change_wrong, "9")) }, timeout: 3))
        XCTAssertEqual(text(entries[0]), "", "A refused current PIN is typed again, never sent again as it is")
        XCTAssertEqual(text(entries[1]), "87651234")
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 0)

        failure = nil
        GTKTest.setText(entries[0], "12345678")
        GTKTest.click(submit)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(shown.cast(), text: L10n.text(.pin_change_done)) }, timeout: 3))
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: localized(.pin_change_attempts, "10", "10")))
        XCTAssertEqual(sent, [["11112222", "87651234"], ["12345678", "87651234"]])
        XCTAssertEqual(entries.map(text), ["", "", ""], "The PINs are cleared from the fields")

        GTKTest.pump(0.6)   // libadwaita 1.5 ignores a close while the dialog is still opening
        GTKTest.click(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ui_close)).last)
        XCTAssertTrue(GTKTest.pump(until: { closed == 1 }, timeout: 3))
        _ = change
    }

    func testChangePINRejectsAStalePageAndClearsTheOpenFormOnCardReplacement() throws {
        let h = ControllerHarness(cards: 2)
        harness = h
        h.controller.pinChanger = { _, _, _, _, _ in XCTFail("No card command expected"); return nil }
        let page = CardPage(controller: h.controller)
        adw_application_window_set_content(window.cast(), page.root)
        GTKTest.pump()
        // Activation from the old row can arrive before GTK renders the newly selected card.
        h.controller.selectCard(Fixtures.readers[1])
        page.showChangePIN()
        XCTAssertNil(GTKTest.visibleDialog(window))
        GTKTest.pump()
        page.showChangePIN()
        let shown = try XCTUnwrap(dialog)
        let entries = GTKTest.widgets(shown.cast(), ofType: adw_password_entry_row_get_type())
        XCTAssertEqual(entries.count, 3)
        for (entry, value) in zip(entries, ["11112222", "87651234", "87651234"]) { GTKTest.setText(entry, value) }
        let submit = try XCTUnwrap(GTKTest.buttons(shown.cast(), labelled: L10n.text(.pin_change_title)).last)
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 1)
        h.insert(2, generation: 2)
        XCTAssertTrue(GTKTest.contains(shown.cast(), text: L10n.text(.pin_change_reader_only)))
        XCTAssertTrue(entries.allSatisfy { String(cString: gtk_editable_get_text($0.opaque)).isEmpty })
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertTrue(h.bridge.forgotten.isEmpty)
        GTKTest.pump(0.5)
        GTKTest.click(GTKTest.buttons(shown.cast(), labelled: L10n.text(.ui_close)).last)
        withExtendedLifetime(page) { GTKTest.pump() }
    }

    // MARK: - Consent

    private func browserDialog() throws -> UnsafeMutablePointer<AdwDialog> {
        // libadwaita 1.5 ignores closing a dialog that is still opening.
        GTKTest.pump(0.5)
        if let sheet = GTKTest.visibleDialog(window) { return sheet }
        let prompt = try XCTUnwrap(GTKTest.toplevels().first {
            gtk_window_get_transient_for($0.cast()) == window
        })
        XCTAssertNotEqual(gtk_window_get_modal(prompt.cast()), 0)
        XCTAssertEqual(gtk_window_get_application(prompt.cast()), gtk_window_get_application(window))
        return try XCTUnwrap(GTKTest.widgets(prompt, ofType: adw_alert_dialog_get_type()).first).cast()
    }

    func testBackgroundBrowserPINHasItsOwnModalWindowAndClosingDenies() throws {
        gtk_widget_set_visible(window.widget, 0)
        GTKTest.pump()
        var cancelled = 0
        let request = PinRequest(holder: "ION", purpose: "example.org · test.pdf", attemptsLeft: nil,
                                 canRemember: false, vaultProblem: nil, fromBrowser: true)
        presentPINDialog(parent: window.widget, request: request) { entry in
            XCTAssertNil(entry)
            cancelled += 1
        }
        let pin = try browserDialog()
        let prompt = try XCTUnwrap(gtk_widget_get_root(pin.widget)?.cast(GtkWindow.self))
        XCTAssertNotEqual(prompt, window)
        XCTAssertNotEqual(gtk_widget_get_mapped(prompt.widget), 0)
        let entry = passwordEntry(pin)
        let focus = try XCTUnwrap(gtk_window_get_focus(prompt))
        // GtkPasswordEntry delegates keyboard focus to its editable child.
        XCTAssertTrue(focus == entry || gtk_widget_is_ancestor(focus, entry) != 0)
        gtk_window_close(prompt)
        GTKTest.pump(until: { cancelled > 0 }, timeout: 2)
        XCTAssertEqual(cancelled, 1)
    }

    /// Xvfb has no window manager, so the prompt never gets the focus: the notification is asked for, and taken
    /// back when the request is answered.
    func testAPromptWithoutTheFocusAsksForANotificationUntilItIsAnswered() throws {
        let previous = (SigningPromptAttention.notify, SigningPromptAttention.withdraw)
        defer { (SigningPromptAttention.notify, SigningPromptAttention.withdraw) = previous }
        var titles: [String] = [], withdrawn = 0
        SigningPromptAttention.notify = { titles.append($0) }
        SigningPromptAttention.withdraw = { withdrawn += 1 }
        gtk_widget_set_visible(window.widget, 0)
        GTKTest.pump()
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF,
                                    documentName: "contract.pdf", format: "PAdES-T", pinIncluded: false)
        presentConsentDialog(parent: window.widget, consent: ConsentRequest(request: request, holder: "ION", hasStoredPIN: false)) { _ in }
        let prompt = try XCTUnwrap(gtk_widget_get_root(try browserDialog().widget)?.cast(GtkWindow.self))
        try XCTSkipIf(gtk_window_is_active(prompt) != 0, "This display focuses new windows")
        XCTAssertTrue(GTKTest.pump(until: { !titles.isEmpty }, timeout: 3))
        XCTAssertEqual(titles, [localized(.linux_consent_heading, "msign.gov.md")], "No document name on the desktop")
        gtk_window_close(prompt)
        XCTAssertTrue(GTKTest.pump(until: { withdrawn == 1 }, timeout: 2))
        GTKTest.pump(1)
        XCTAssertEqual(titles.count, 1)
    }

    func testClosingBackgroundConsentDeniesEvenWithASavedPIN() throws {
        gtk_widget_set_visible(window.widget, 0)
        GTKTest.pump()
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF,
                                    documentName: "contract.pdf", format: "PAdES-T", pinIncluded: false)
        var answers: [ConsentAnswer] = []
        presentConsentDialog(parent: window.widget, consent: ConsentRequest(request: request, holder: "ION", hasStoredPIN: true)) {
            answers.append($0)
        }
        let consent = try browserDialog()
        let prompt = try XCTUnwrap(gtk_widget_get_root(consent.widget)?.cast(GtkWindow.self))
        XCTAssertNotEqual(prompt, window)
        XCTAssertTrue(GTKTest.contains(consent.cast(), text: L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)))
        XCTAssertTrue(GTKTest.widgets(consent.cast(), ofType: adw_switch_row_get_type()).isEmpty)
        XCTAssertEqual(adw_alert_dialog_get_default_response(consent.cast()).map { String(cString: $0) }, "deny")
        gtk_window_close(prompt)
        GTKTest.pump(until: { !answers.isEmpty }, timeout: 2)
        XCTAssertEqual(answers, [.deny])
    }

    func testTemporaryTrustRequiresSwitchAndExplicitApproval() throws {
        var answers: [ConsentAnswer] = []
        for (pagePIN, stored, enable, response) in [(false, false, false, "sign"), (true, false, true, "deny"),
                                                    (false, true, true, "sign")] {
            let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: nil,
                                        format: "XAdES-T", pinIncluded: pagePIN)
            let consent = ConsentRequest(request: request, holder: "ION", hasStoredPIN: stored, localCertificateID: "cert0")
            presentConsentDialog(parent: window.widget, consent: consent) { answers.append($0) }
            let prompt = try browserDialog()
            XCTAssertEqual(adw_alert_dialog_get_default_response(prompt.cast()).map { String(cString: $0) }, "sign")
            if pagePIN { XCTAssertTrue(GTKTest.contains(prompt.cast(), text: L10n.text(.ui_pin_entered_on_the_page))) }
            if stored { XCTAssertTrue(GTKTest.contains(prompt.cast(), text: L10n.text(.ui_the_pin_is_saved_in_gnome_keyring))) }
            let row = try XCTUnwrap(GTKTest.row(prompt.cast(), titled: L10n.text(.ui_trust_this_site_for_10_minutes)))
            XCTAssertEqual(adw_switch_row_get_active(row.opaque), 0)
            if enable { GTKTest.setActive(row, true) }
            GTKTest.respond(prompt, response)
        }
        XCTAssertEqual(answers, [.sign, .deny, .signAndTrust])
    }

    func testCryptoMateConsentNamesACSAndOffersNoTrustWindowOrPagePIN() throws {
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "example.pdf",
                                    format: "PAdES", pinIncluded: true, isCryptoMateClient: true)
        var response: ConsentAnswer?
        presentConsentDialog(parent: window.widget, consent: ConsentRequest(request: request, holder: "TEST", hasStoredPIN: false)) {
            response = $0
        }
        let consent = try browserDialog()
        let row = try XCTUnwrap(GTKTest.rows(consent.cast(), titled: "TEST").first)
        XCTAssertEqual(String(cString: try XCTUnwrap(adw_action_row_get_subtitle(row.cast()))), TokenFamily.cryptoMate64.displayName)
        XCTAssertFalse(GTKTest.contains(consent.cast(), text: L10n.text(.ui_pin_entered_on_the_page)))
        XCTAssertTrue(GTKTest.rows(consent.cast(), titled: L10n.text(.ui_trust_this_site_for_10_minutes)).isEmpty)
        GTKTest.respond(consent, "sign")
        XCTAssertEqual(response, .sign)
    }

    func testConsentDialogNamesTheOperationDocumentAndHolder() throws {
        var answers: [ConsentAnswer] = []
        for (operation, text) in [(BridgeRequest.Operation.signPDF, L10n.text(.linux_sign_pdf_operation)),
                                  (.signFile, L10n.text(.ui_signing_files_on_this_computer)),
                                  (.signData, L10n.text(.ui_signing_data_sent_by_the_page))] {
            let request = BridgeRequest(origin: "https://msign.gov.md", operation: operation, documentName: operation == .signData ? nil : "cerere.pdf",
                                        format: operation == .signData ? nil : "XAdES-T", pinIncluded: operation == .signFile)
            presentConsentDialog(parent: window.widget, consent: ConsentRequest(request: request, holder: "POPESCU ION", hasStoredPIN: false)) {
                answers.append($0)
            }
            let consent = try browserDialog()
            let body = adw_alert_dialog_get_body(consent.cast()).map { String(cString: $0) }
            XCTAssertEqual(body, text)
            XCTAssertTrue(String(cString: adw_alert_dialog_get_heading(consent.cast())).contains("msign.gov.md"))
            XCTAssertTrue(GTKTest.contains(consent.cast(), text: "POPESCU ION"))
            if operation == .signFile { XCTAssertTrue(GTKTest.contains(consent.cast(), text: L10n.text(.ui_pin_entered_on_the_page))) }
            if operation == .signData { XCTAssertTrue(GTKTest.contains(consent.cast(), text: L10n.text(.linux_data_to_sign))) }
            XCTAssertTrue(GTKTest.widgets(consent.cast(), ofType: adw_switch_row_get_type()).isEmpty)
            GTKTest.respond(consent, operation == .signPDF ? "deny" : "sign")
        }
        XCTAssertEqual(answers, [.deny, .sign, .sign])
    }

    func testConsentShowsEachNativeInputAndTheOutputPath() throws {
        let paths = ["/documents/first/report.txt", "/documents/second/report.txt"]
        let output = "/documents/signed/result.xml"
        let request = BridgeRequest(origin: nil, operation: .signFile, documentName: "report.txt",
                                    format: "XAdES-T", pinIncluded: false, inputPaths: paths, outputPath: output)
        var approved: ConsentAnswer?
        presentConsentDialog(parent: window.widget, consent: ConsentRequest(request: request, holder: "ION", hasStoredPIN: false)) {
            approved = $0
        }
        let consent = try browserDialog()
        for path in paths + [output] { XCTAssertTrue(GTKTest.contains(consent.cast(), text: path)) }
        XCTAssertEqual(adw_alert_dialog_get_default_response(consent.cast()).map { String(cString: $0) }, "deny")
        XCTAssertTrue(GTKTest.widgets(consent.cast(), ofType: adw_switch_row_get_type()).isEmpty)
        XCTAssertTrue(GTKTest.contains(consent.cast(), text: L10n.text(.bridge_output_path)))
        GTKTest.respond(consent, "deny")
        XCTAssertEqual(approved, .deny)
    }

    // MARK: - Confirmations

    func testConfirmationsReportTheChosenResponse() throws {
        var results: [Bool] = []
        presentConfirmDialog(parent: window.widget, heading: "Sign?", body: "Using the saved PIN", action: "Sign") { results.append($0) }
        GTKTest.respond(dialog, "ok")
        presentConfirmDialog(parent: window.widget, heading: "Approve?", body: "Agent", action: "Approve", defaultApprove: false) { results.append($0) }
        XCTAssertEqual(adw_alert_dialog_get_default_response(dialog!.cast()).map { String(cString: $0) }, "cancel")
        GTKTest.respond(dialog, "cancel")
        presentClearActivityDialog(parent: window.widget) { results.append($0) }
        GTKTest.respond(dialog, "clear")
        let item = ActivityItem(kind: .signed, title: "contract-semnat.pdf", subtitle: "", ok: true, filePath: "/tmp/x.pdf")
        presentDeleteSignedDocumentsDialog(parent: window.widget, items: [item]) { results.append($0) }
        XCTAssertTrue(String(cString: adw_alert_dialog_get_body(dialog!.cast())).contains("contract-semnat.pdf"))
        GTKTest.respond(dialog, "delete")
        presentDeleteSignedDocumentsDialog(parent: window.widget, items: [item, item]) { results.append($0) }
        XCTAssertEqual(String(cString: adw_alert_dialog_get_heading(dialog!.cast())), L10n.text(.saved_delete_all))
        GTKTest.respond(dialog, "cancel")
        XCTAssertEqual(results, [true, false, true, true, false])
    }

    // MARK: - Onboarding

    func testOnboardingAppliesBothChoicesLiveAndCompletesOnAnyDismissal() throws {
        let h = ControllerHarness(cards: 1)
        harness = h
        var closed = 0
        presentOnboardingDialog(parent: window.widget, controller: h.controller) { closed += 1 }
        let onboarding = try XCTUnwrap(dialog)
        GTKTest.setActive(GTKTest.row(onboarding.cast(), titled: L10n.text(.ui_start_at_sign_in)), true)
        XCTAssertEqual(h.loginRequests.map(\.enabled), [true])
        h.loginRequests[0].answer(true)
        GTKTest.pump()
        GTKTest.setActive(GTKTest.row(onboarding.cast(), titled: L10n.text(.ui_show_the_app_when_a_card_is_inserted)), true)
        XCTAssertTrue(h.settings.value.showOnCardInsertion)
        GTKTest.respond(onboarding, "start")
        XCTAssertTrue(h.settings.value.onboardingCompleted)
        XCTAssertTrue(h.settings.value.launchAtLogin)
        XCTAssertEqual(closed, 1)
    }

    // MARK: - Preferences

    func testSafeNetClientIsUnavailableInsideFlatpakEvenWithPriorOptIn() throws {
        try checkClientsHidden(in: "FLATPAK_ID")
    }

    func testCryptoMateAndSafeNetClientsAreUnavailableInsideSnapEvenWithPriorOptIn() throws {
        try checkClientsHidden(in: "SNAP")
    }

    private func checkClientsHidden(in variable: String) throws {
        let previous = ProcessInfo.processInfo.environment[variable]
        setenv(variable, "md.moldsign.MoldSign", 1)
        defer {
            if let previous { setenv(variable, previous, 1) }
            else { unsetenv(variable) }
        }
        var settings = TestSettings.defaults
        settings.experimentalTokensEnabled = true
        settings.safeNetClientEnabled = true
        settings.cryptoMateClientEnabled = true
        settings.safeNetMPassEnabled = true
        let h = ControllerHarness(cards: 1, settings: settings)
        harness = h
        presentPreferences(parent: window.widget, controller: h.controller)
        let general = try XCTUnwrap(dialog).cast(GtkWidget.self)
        GTKTest.activateRow(GTKTest.row(general, titled: L10n.text(.token_native_title)))
        let preferences = try XCTUnwrap(dialog).cast(GtkWidget.self)
        let client = try XCTUnwrap(GTKTest.rows(preferences, titled: L10n.text(.token_safenet_client_title)).first)
        XCTAssertEqual(gtk_widget_get_visible(client), 0)
        let acs = try XCTUnwrap(GTKTest.rows(preferences, titled: L10n.text(.token_cryptomate_client_title)).first)
        XCTAssertEqual(gtk_widget_get_visible(acs), 0)
        let optional = try XCTUnwrap(GTKTest.rows(preferences, titled: L10n.text(.token_experimental_title)).first)
        XCTAssertEqual(gtk_widget_get_visible(optional), 0)
        let mpass = try XCTUnwrap(GTKTest.rows(preferences, titled: L10n.text(.token_mpass_title)).first)
        XCTAssertNotEqual(gtk_widget_get_visible(mpass), 0, "The native MPass login needs no host software")
        XCTAssertTrue(GTKTest.contains(preferences, text: L10n.text(.token_native_title)))
        XCTAssertTrue(h.controller.service.experimentalTokens)
        XCTAssertFalse(h.controller.service.safeNetClientEnabled)
        XCTAssertFalse(h.controller.service.cryptoMateClientEnabled)
        XCTAssertTrue(h.controller.service.safeNetMPassEnabled)
    }

    func testUSBTokenPreferencesOwnTheSingleNativeSwitchAndSeparateInstalledClients() throws {
        let h = ControllerHarness(cards: 2)
        harness = h
        presentPreferences(parent: window.widget, controller: h.controller)
        let general = try XCTUnwrap(dialog).cast(GtkWidget.self)
        let groups = GTKTest.widgets(general, ofType: adw_preferences_group_get_type())
        let cards = try XCTUnwrap(groups.first {
            adw_preferences_group_get_title($0.cast()).map { String(cString: $0) } == L10n.text(.settings_card_reader)
        })
        let entry = try XCTUnwrap(GTKTest.rows(cards, titled: L10n.text(.token_native_title)).first)
        XCTAssertTrue(GTKTest.contains(entry, text: L10n.text(.token_settings_detail)))
        XCTAssertFalse(GTKTest.isA(entry, adw_switch_row_get_type()))
        XCTAssertTrue(GTKTest.rows(general, titled: L10n.text(.token_experimental_title)).isEmpty)
        XCTAssertEqual(GTKTest.rows(general, titled: L10n.text(.token_native_title)).count, 1)
        GTKTest.activateRow(entry)
        let preferences = try XCTUnwrap(dialog).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(preferences, text: L10n.text(.token_saved_pins_empty)))
        XCTAssertFalse(GTKTest.contains(preferences, text: L10n.text(.identity_unlock_duration)))
        XCTAssertEqual(GTKTest.rows(preferences, titled: L10n.text(.token_native_title)).count, 1)
        func row(_ key: L10n.Key) -> Widget? { GTKTest.rows(preferences, titled: L10n.text(key)).first }
        let stable = try XCTUnwrap(row(.token_native_title))
        let mpass = try XCTUnwrap(row(.token_mpass_title))
        XCTAssertNotEqual(adw_switch_row_get_active(mpass.opaque), 0, "On by default")
        XCTAssertNotEqual(adw_switch_row_get_active(stable.opaque), 0)
        GTKTest.setActive(stable, false)
        XCTAssertFalse(h.controller.settings.nativeTokensEnabled)
        XCTAssertFalse(h.controller.service.nativeTokensEnabled)
        XCTAssertTrue(h.controller.settings.experimentalTokensEnabled)
        GTKTest.setActive(stable, true)
        XCTAssertTrue(h.controller.service.nativeTokensEnabled)
        GTKTest.scrollIntoView(stable)
        try GTKTest.captureEvidence("stable-usb-preferences")
        let client = try XCTUnwrap(row(.token_safenet_client_title))
        let acs = try XCTUnwrap(row(.token_cryptomate_client_title))
        let native = try XCTUnwrap(row(.token_experimental_title))
        XCTAssertNotEqual(adw_switch_row_get_active(native.opaque), 0)
        XCTAssertEqual(adw_switch_row_get_active(client.opaque), 0)
        XCTAssertEqual(adw_switch_row_get_active(acs.opaque), 0)
        GTKTest.setActive(native, false)
        GTKTest.pump()
        XCTAssertEqual(gtk_widget_get_sensitive(client), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(acs), 0)
        GTKTest.setActive(native, true)
        XCTAssertTrue(h.controller.settings.experimentalTokensEnabled)
        GTKTest.pump()
        XCTAssertTrue(gtk_widget_get_sensitive(client) != 0)
        XCTAssertTrue(gtk_widget_get_sensitive(acs) != 0)
        GTKTest.setActive(client, true)
        XCTAssertTrue(h.controller.settings.safeNetClientEnabled)
        XCTAssertFalse(h.controller.settings.cryptoMateClientEnabled)
        GTKTest.setActive(acs, true)
        XCTAssertTrue(h.controller.settings.cryptoMateClientEnabled)
        XCTAssertTrue(h.controller.settings.safeNetClientEnabled)
        GTKTest.setActive(row(.token_experimental_title), false)
        GTKTest.pump()
        XCTAssertFalse(h.controller.settings.safeNetClientEnabled)
        XCTAssertFalse(h.controller.settings.cryptoMateClientEnabled)
        XCTAssertEqual(adw_switch_row_get_active(acs.opaque), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(acs), 0)
        XCTAssertEqual(adw_switch_row_get_active(client.opaque), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(client), 0)
        XCTAssertTrue(h.controller.settings.nativeTokensEnabled, "The optional client switch does not disable native support")
        GTKTest.setActive(mpass, true)
        XCTAssertTrue(h.controller.service.safeNetMPassEnabled, "MPass does not need the optional-client master")
        XCTAssertFalse(h.controller.settings.experimentalTokensEnabled)
        GTKTest.setActive(stable, false)
        XCTAssertFalse(h.controller.service.safeNetMPassEnabled)
        XCTAssertTrue(h.controller.settings.safeNetMPassEnabled)
        XCTAssertNotEqual(gtk_widget_get_sensitive(mpass), 0, "A saved choice can still be switched off")
        GTKTest.setActive(mpass, false)
        XCTAssertEqual(gtk_widget_get_sensitive(mpass), 0, "Enabling requires native USB support")
        GTKTest.setActive(stable, true)
        adw_dialog_close(preferences.cast())
        GTKTest.pump(0.4)
        XCTAssertEqual(GTKTest.visibleDialog(window)?.raw, general.raw, "Closing returns to Cards and devices")
    }

    func testGenericTokenPINHelpWorksDisconnectedAndDisabledWithoutSecretsOrSamePageNavigation() throws {
        var settings = TestSettings.defaults
        settings.nativeTokensEnabled = false
        let h = ControllerHarness(cards: 0, settings: settings,
            transport: { _ in XCTFail("PIN help must not open a device"); throw CardError.noReader })
        harness = h
        presentUSBTokenSettings(parent: window.widget, controller: h.controller)
        let settingsDialog = try XCTUnwrap(dialog).cast(GtkWidget.self)
        GTKTest.activateRow(GTKTest.row(settingsDialog, titled: L10n.text(.token_pin_change_help_title)))
        let help = try XCTUnwrap(dialog).cast(GtkWidget.self)
        for key: L10n.Key in [.token_pin_change_help_detail, .token_pin_change_help_epass,
                              .token_pin_change_help_safenet, .token_pin_change_help_linked, .token_pin_change_help_saved] {
            XCTAssertTrue(GTKTest.contains(help, text: L10n.text(key)))
        }
        XCTAssertFalse(GTKTest.contains(help, text: L10n.text(.cert_label_sha_256_fingerprint)))
        XCTAssertTrue(GTKTest.buttons(help, labelled: L10n.text(.token_manage_saved_pins)).isEmpty)
        XCTAssertTrue(GTKTest.widgets(help, ofType: gtk_password_entry_get_type()).isEmpty)
        XCTAssertTrue(GTKTest.widgets(help, ofType: adw_password_entry_row_get_type()).isEmpty)
        XCTAssertFalse(GTKTest.widgets(help, ofType: gtk_scrolled_window_get_type()).isEmpty)
        try GTKTest.captureEvidence("native-pin-help-generic")
        let cleanup = try XCTUnwrap(GTKTest.widgets(help, ofType: gtk_label_get_type()).first {
            String(cString: gtk_label_get_text($0.opaque)) == L10n.text(.token_pin_change_help_saved)
        })
        GTKTest.scrollIntoView(cleanup)
        try GTKTest.captureEvidence("native-pin-help-generic-cleanup")
        GTKTest.click(GTKTest.button(help, labelled: L10n.text(.ui_close)))
        GTKTest.pump(0.4)
        XCTAssertEqual(GTKTest.visibleDialog(window)?.raw, settingsDialog.raw)
        XCTAssertFalse(h.controller.settings.nativeTokensEnabled)
        XCTAssertTrue(h.vault.loads.isEmpty && h.vault.deleted.isEmpty && h.vault.saves.isEmpty)
        XCTAssertEqual(h.vault.deletedAll, 0)
        XCTAssertTrue(h.pinRequests.isEmpty && h.signer.signed.isEmpty)
    }

    func testSelectedSafeNetUserPINHelpUsesShortRoleAndNeverLoadsOrDeletesPINs() throws {
        let h = ControllerHarness(cards: 0)
        harness = h
        let cert = Fixtures.safeNetChoices[0]
        presentTokenPINHelp(parent: window.widget, controller: h.controller, selected: try XCTUnwrap(SavedTokenPIN(cert)))
        let help = try XCTUnwrap(dialog).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(help, text: L10n.text(.token_pin_role_user)))
        XCTAssertTrue(GTKTest.contains(help, text: L10n.text(.token_pin_change_help_safenet_user)))
        XCTAssertTrue(GTKTest.contains(help, text: L10n.text(.token_pin_change_help_linked)))
        XCTAssertFalse(GTKTest.contains(help, text: L10n.text(.token_safenet_pin_hint)))
        XCTAssertTrue(GTKTest.contains(help, text: Format.fingerprint(cert.der.sha256().hexString)))
        XCTAssertTrue(GTKTest.widgets(help, ofType: gtk_password_entry_get_type()).isEmpty)
        GTKTest.click(GTKTest.button(help, labelled: L10n.text(.ui_close)))
        XCTAssertTrue(h.vault.loads.isEmpty && h.vault.deleted.isEmpty && h.vault.saves.isEmpty)
        XCTAssertEqual(h.vault.deletedAll, 0)
    }

    func testPreferencesSwitchesDriveTheController() throws {
        let h = ControllerHarness(cards: 2)
        harness = h
        var demoRequests: [Bool] = []
        h.controller.requestDemoMode = { demoRequests.append($0) }
        presentPreferences(parent: window.widget, controller: h.controller)
        let preferences = try XCTUnwrap(dialog).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(preferences, text: L10n.text(.linux_demo_mode_description)))
        XCTAssertTrue(GTKTest.contains(preferences, text: h.controller.status.title))
        func row(_ key: L10n.Key) -> Widget? { GTKTest.rows(preferences, titled: L10n.text(key)).first }
        GTKTest.setActive(row(.ui_browser_connection), true)
        XCTAssertTrue(h.controller.settings.bridgeEnabled)
        XCTAssertEqual(h.bridge.starts, 1)
        GTKTest.setActive(row(.stamp_browser), true)
        XCTAssertTrue(h.controller.settings.browserStampsEnabled)
        // The Browser page's own choice (in the app or the default browser) is kept with the other settings.
        XCTAssertFalse(h.controller.settings.browserExternal)
        h.controller.setBrowserExternal(true)
        XCTAssertTrue(h.controller.settings.browserExternal)
        GTKTest.setActive(row(.legacy_client_title), true)
        XCTAssertTrue(h.controller.settings.legacyDesktopClientEnabled)
        XCTAssertNotNil(row(.automation_mcp_title))
        XCTAssertFalse(h.controller.settings.mcp.enabled)
        GTKTest.setActive(row(.ui_run_in_the_background), false)
        XCTAssertFalse(h.controller.settings.runInBackground)
        GTKTest.setActive(row(.ui_start_at_sign_in), true)
        XCTAssertEqual(h.loginRequests.count, 1)
        h.loginRequests[0].answer(false)
        GTKTest.setActive(row(.ui_show_the_app_when_a_card_is_inserted), true)
        XCTAssertTrue(h.controller.settings.showOnCardInsertion)
        GTKTest.setActive(row(.linux_demo_mode), true)
        XCTAssertEqual(demoRequests, [true])
        XCTAssertEqual(adw_switch_row_get_active(row(.linux_demo_mode)!.opaque), 0, "The real app never switches into demo in place")
        // Restart is offered while the bridge is not running.
        h.bridge.stateOnStart = .portBusy
        h.controller.restartBridge()
        GTKTest.pump()
        GTKTest.click(GTKTest.button(preferences, labelled: L10n.text(.ui_restart)))
        XCTAssertEqual(h.bridge.starts, 4)
        // Check each expected picker by title, independent of its position.
        let pickers = GTKTest.widgets(preferences, ofType: adw_combo_row_get_type())
        for key: L10n.Key in [.phone_source_label, .stamp_reason, .stamp_picture, .ui_theme, .ui_language] {
            XCTAssertTrue(pickers.contains(try XCTUnwrap(row(key))), key.rawValue)
        }
        let source = try XCTUnwrap(row(.phone_source_label))
        GTKTest.select(source, 1)
        XCTAssertTrue(h.controller.usesPhone)
        XCTAssertTrue(h.controller.settings.signWithPhone)
        h.controller.setSigningSource(phone: false)
        GTKTest.pump()
        XCTAssertEqual(GTKTest.selected(source), 0)
        let theme = try XCTUnwrap(row(.ui_theme))
        let language = try XCTUnwrap(row(.ui_language))
        adw_combo_row_set_selected(theme.cast(), 2)
        GTKTest.pump()
        XCTAssertEqual(h.controller.settings.theme, "dark")
        adw_combo_row_set_selected(theme.cast(), 0)
        adw_combo_row_set_selected(language.cast(), 2)
        GTKTest.pump()
        XCTAssertEqual(h.controller.settings.language, "en")
        adw_combo_row_set_selected(language.cast(), 0)
        GTKTest.pump()
        L10n.language = "en"
        // The import button opens a PKCS#12 chooser; cancelling it keeps the identity.
        GTKTest.click(GTKTest.button(preferences, labelled: L10n.text(.ui_import)))
        GTKTest.answerFileChooser(nil)
        // Turning everything off again.
        for key: L10n.Key in [.ui_browser_connection, .stamp_browser, .legacy_client_title] {
            GTKTest.setActive(row(key), false)
        }
        XCTAssertFalse(h.controller.settings.bridgeEnabled)
        XCTAssertFalse(h.controller.settings.mcp.enabled)
    }

    func testMCPPreferencesRequireChoosingAFolderBeforeEnablingOrAddingClients() throws {
        let h = ControllerHarness(cards: 1)
        harness = h
        presentMCPSettings(parent: window.widget, controller: h.controller)
        let page = try XCTUnwrap(dialog).cast(GtkWidget.self)
        let enabled = try XCTUnwrap(GTKTest.rows(page, titled: L10n.text(.automation_mcp_enable)).first)
        XCTAssertEqual(gtk_widget_get_sensitive(enabled), 0)
        let add = try XCTUnwrap(GTKTest.button(page, labelled: L10n.text(.automation_mcp_add)))
        XCTAssertEqual(gtk_widget_get_sensitive(add), 0)
        XCTAssertFalse(h.controller.settings.mcp.enabled)
        XCTAssertFalse(h.controller.mcp.running)
    }

    func testShowWindowAtLaunchRowKeepsTheChoiceAndSaysWhyTheWindowStillComes() throws {
        var settings = TestSettings.defaults
        settings.runInBackground = false
        let h = ControllerHarness(cards: 1, settings: settings)
        harness = h
        presentPreferences(parent: window.widget, controller: h.controller)
        let preferences = try XCTUnwrap(dialog).cast(GtkWidget.self)
        let row = try XCTUnwrap(GTKTest.row(preferences, titled: L10n.text(.startup_show_main_window)))
        let backgroundRow = try XCTUnwrap(GTKTest.row(preferences, titled: L10n.text(.ui_run_in_the_background)))
        func subtitle() -> String? { adw_action_row_get_subtitle(row.cast()).map { String(cString: $0) } }
        XCTAssertEqual(adw_switch_row_get_active(row.opaque), 1, "The window is shown at launch unless the owner says otherwise")
        XCTAssertEqual(subtitle(), L10n.text(.startup_show_main_window_detail))
        // Off: the background comes with it, as for the other background choices. Nothing runs there yet.
        GTKTest.setActive(row, false)
        XCTAssertFalse(h.settings.value.showWindowAtLaunch)
        XCTAssertTrue(h.settings.value.runInBackground)
        XCTAssertEqual(adw_switch_row_get_active(backgroundRow.opaque), 1)
        XCTAssertEqual(subtitle(), L10n.text(.startup_show_main_window_needs_background))
        // Background work makes the choice effective.
        h.controller.setShowOnCardInsertion(true)
        GTKTest.pump()
        XCTAssertEqual(subtitle(), L10n.text(.startup_show_main_window_detail))
        GTKTest.setActive(backgroundRow, false)
        XCTAssertEqual(subtitle(), L10n.text(.startup_show_main_window_needs_background))
        XCTAssertFalse(h.settings.value.showWindowAtLaunch, "The choice is kept while it cannot apply")
        XCTAssertNotEqual(gtk_widget_get_sensitive(row), 0)
        // Where a hidden app could not be opened again, the row says so and cannot be changed.
        h.controller.canReopenWhenHidden = false
        GTKTest.pump()
        XCTAssertEqual(subtitle(), L10n.text(.startup_show_main_window_unavailable))
        XCTAssertEqual(gtk_widget_get_sensitive(row), 0)
        h.controller.canReopenWhenHidden = true
        GTKTest.setActive(row, true)
        XCTAssertTrue(h.settings.value.showWindowAtLaunch)
        XCTAssertFalse(h.settings.value.runInBackground, "Showing the window does not turn the background on")
        XCTAssertEqual(subtitle(), L10n.text(.startup_show_main_window_detail))
        XCTAssertNotEqual(gtk_widget_get_sensitive(row), 0)
        // Romanian, English and Russian each have their own wording.
        let keys: [L10n.Key] = [.startup_show_main_window, .startup_show_main_window_detail,
                                .startup_show_main_window_needs_background, .startup_show_main_window_unavailable]
        for key in keys {
            var wordings = Set<String>()
            for language in ["ro", "en", "ru"] {
                L10n.language = language
                wordings.insert(L10n.text(key))
            }
            XCTAssertEqual(wordings.count, 3, key.rawValue)
        }
        L10n.language = "en"
    }

    func testAddingAnIdentityKeepsTheSigningMethodAndRequiresNoPIN() throws {
        let h = ControllerHarness(cards: 1)
        harness = h
        showSavedCards(parent: window.widget, controller: h.controller)
        let saved = try XCTUnwrap(dialog).cast(GtkWidget.self)
        GTKTest.pump(0.4)
        GTKTest.click(GTKTest.button(saved, labelled: L10n.text(.linux_cards_add)))
        GTKTest.pump(0.4)
        let read = try XCTUnwrap(dialog).cast(GtkWidget.self)
        XCTAssertEqual(GTKTest.widgets(read, ofType: adw_entry_row_get_type()).count, 3)
        XCTAssertTrue(GTKTest.contains(read, text: L10n.text(.identity_example)))
        GTKTest.click(GTKTest.button(read, labelled: L10n.text(.identity_read)))
        XCTAssertTrue(GTKTest.contains(read, text: L10n.text(.identity_invalid)))
        GTKTest.click(GTKTest.button(read, labelled: L10n.text(.phone_source_phone)))
        XCTAssertFalse(h.controller.usesPhone)
        XCTAssertFalse(h.controller.settings.signWithPhone)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
    }

    func testPreferencesOpenCardsSavedPINsAndAbout() throws {
        let h = ControllerHarness(cards: 2)
        harness = h
        let first = String(repeating: "a", count: 40)
        let second = String(repeating: "b", count: 40)
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate(sha1: first)
        h.cardData.certificates[Fixtures.readers[1]] = Fixtures.certificate("CIOBANU MARIA", sha1: second)
        h.vault.stored = [first: "1234"]
        h.cardData.stored = [first]
        h.controller.rereadCards()
        h.controller.identityCards.register(second)
        GTKTest.pump()
        presentPreferences(parent: window.widget, controller: h.controller)
        let preferences = try XCTUnwrap(dialog).cast(GtkWidget.self)
        GTKTest.activateRow(GTKTest.row(preferences, titled: L10n.text(.linux_saved_cards)))
        GTKTest.pump(0.4)
        let saved = try XCTUnwrap(GTKTest.visibleDialog(window)).cast(GtkWidget.self)
        XCTAssertTrue(GTKTest.contains(saved, text: "POPESCU ION"))
        XCTAssertTrue(GTKTest.contains(saved, text: "CIOBANU MARIA"))
        XCTAssertTrue(GTKTest.contains(saved, text: L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)))
        let trash = GTKTest.buttons(saved, tooltip: L10n.text(.ui_delete_the_saved_pin))
        XCTAssertEqual(trash.count, 1)
        XCTAssertEqual(GTKTest.buttons(saved, labelled: L10n.text(.linux_cards_set_pin)).count, 1)
        GTKTest.click(try XCTUnwrap(trash.first))
        GTKTest.pump(0.4)
        GTKTest.respond(dialog, "ok")
        XCTAssertTrue(GTKTest.pump(until: { h.vault.deleted == [first] }))
        h.monitor.emit(ReaderSnapshot())
        GTKTest.pump()
        XCTAssertTrue(GTKTest.contains(saved, text: L10n.text(.linux_cards_connect)))
        XCTAssertEqual(h.controller.identityCards.index.cards.count, 2, "Unplugging a reader never removes a registration")
        GTKTest.dismissDialogs(window)
        presentPreferences(parent: window.widget, controller: h.controller)
        let again = try XCTUnwrap(dialog).cast(GtkWidget.self)
        GTKTest.activateRow(GTKTest.row(again, titled: L10n.text(.ui_card)))
        GTKTest.pump(0.2)
        XCTAssertNotNil(GTKTest.visibleDialog(window))
        GTKTest.dismissDialogs(window)
        presentPreferences(parent: window.widget, controller: h.controller)
        GTKTest.activateRow(GTKTest.row(try XCTUnwrap(dialog).cast(), titled: L10n.text(.ui_about_esemnbun)))
        GTKTest.pump(0.2)
        let about = try XCTUnwrap(GTKTest.visibleDialog(window))
        XCTAssertTrue(GTKTest.isA(about, adw_about_dialog_get_type()))
        XCTAssertEqual(String(cString: adw_about_dialog_get_application_name(about.opaque)), "eSemnBun")
        GTKTest.dismissDialogs(window)
        L10n.language = "en"
        presentAbout(parent: window.widget)
        GTKTest.pump(0.2)
        XCTAssertTrue(GTKTest.texts(try XCTUnwrap(GTKTest.visibleDialog(window)).cast()).contains("Terms & Conditions"),
                      "Link titles are escaped markup, so an ampersand still renders")
        for language in ["ro", "ru", "de"] {
            L10n.language = language
            presentAbout(parent: window.widget)
            GTKTest.pump()
        }
    }
}
