import CAdwaita
import Foundation
import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

/// The phone's widgets and signing run on GNOME (PS-12): the connection dialog in every state, Preferences ›
/// Phone for signing, the Sign page panel and a batch signed through a connected phone. The phone is the core's
/// real phone session over an in-memory link; Bluetooth is the fake central of the harness.
final class PhoneSignerViewTests: GnomeTestCase {
    private var window: UnsafeMutablePointer<GtkWindow>!
    private var harness: ControllerHarness?
    private var phones: [Task<Void, Error>] = []

    override func setUpWithError() throws {
        try GTKTest.require()
        L10n.language = "en"
        window = GTKTest.window()
    }

    override func tearDown() {
        phones.forEach { $0.cancel() }
        phones = []
        harness?.controller.shutdown()
        GTKTest.pump()
        if let window { GTKTest.dismissDialogs(window); GTKTest.close(window) }
        harness = nil
        L10n.language = nil
    }

    private func make(phones: [PhoneSignerPeer] = []) -> ControllerHarness {
        let made = ControllerHarness(phones: phones)
        harness = made
        return made
    }

    private var dialog: UnsafeMutablePointer<AdwDialog>? {
        GTKTest.pump(until: { GTKTest.visibleDialog(self.window) != nil }, timeout: 2)
        return GTKTest.visibleDialog(window)
    }

    /// A Bluetooth-like pair: the computer may drop the connection, the phone can only end its conversation.
    private static func carrier() -> (computer: PhoneSignerRecordLink, phone: PhoneSignerRecordLink) {
        final class Ends: @unchecked Sendable {
            var computer: PhoneSignerRecordLink?
            var phone: PhoneSignerRecordLink?
        }
        let ends = Ends()
        let computer = PhoneSignerRecordLink(write: { ends.phone?.received($0) }, closing: { ends.phone?.close() })
        let phone = PhoneSignerRecordLink(write: { ends.computer?.received($0) }, closing: {})
        ends.computer = computer
        ends.phone = phone
        return (computer, phone)
    }

    /// The card on the phone: any well-formed certificate (the public MDQSign CA here).
    private let card = ChainCerts.mdQSign

    private func phoneHost(signature: Data = Data(repeating: 0x5A, count: 512)) -> PhoneSignerPhoneHost {
        PhoneSignerPhoneHost(phoneName: "Telefonul Anei", certificate: { [card] in card }, sign: { _, _, _ in signature })
    }

    /// A phone paired earlier connects; returns once the Sign page may use it.
    private func connect(_ h: ControllerHarness, phoneKey: PhoneSignerIdentityKey, host: PhoneSignerPhoneHost? = nil,
                         file: StaticString = #filePath, line: UInt = #line) {
        h.controller.setSigningSource(phone: true)
        h.controller.setWindowVisible(true)
        XCTAssertTrue(h.settle(until: { h.phoneCentral.scanning && h.phoneStore.identity() != nil }, timeout: 3),
                      file: file, line: line)
        let computer = PhoneSignerPeer(key: h.phoneStore.identity()!.publicKey, name: "Test PC")
        let (link, phoneLink) = Self.carrier()
        let host = host ?? phoneHost()
        phones.append(Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [computer], host: host)
        })
        h.phoneCentral.connected?(link, "phone-1")
        XCTAssertTrue(h.settle(until: { h.controller.phone.canSign }, timeout: 5), "phone connected", file: file, line: line)
    }

    // MARK: - Connection dialog

    func testTheConnectionDialogShowsTheCodeThenTheDigitsAndClosesOncePaired() throws {
        let h = make()
        // Opened from the Sign page with "Phone" chosen: the new link is kept after the dialog closes.
        h.controller.setSigningSource(phone: true)
        h.controller.setWindowVisible(true)
        presentPhonePairing(parent: window.widget, controller: h.controller)
        let dialog = try XCTUnwrap(self.dialog)
        XCTAssertTrue(h.settle(until: { h.controller.phonePairing?.kind == .scan }, timeout: 3))
        GTKTest.pump(0.1)   // the code is drawn
        for step in [L10n.text(.phone_pair_step_camera), L10n.text(.phone_pair_step_scan), L10n.text(.phone_pair_waiting)] {
            XCTAssertTrue(GTKTest.contains(dialog.cast(), text: step), step)
        }
        XCTAssertTrue(h.phoneCentral.scanning, "The phone that scans the code must be able to connect")

        let offer = try XCTUnwrap(PhoneSignerPairingOffer(url: try XCTUnwrap(h.controller.phonePairing?.url)))
        let typed = Locked<String?>(nil)
        var host = phoneHost()
        host.pairingCode = { _, _ in
            for _ in 0..<500 {
                if let code = typed.value { return code }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            return nil
        }
        let phoneKey = PhoneSignerIdentityKey()
        let (link, phoneLink) = Self.carrier()
        phones.append(Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [], pairing: offer, host: host)
        })
        h.phoneCentral.connected?(link, "phone-1")
        XCTAssertTrue(h.settle(until: { h.controller.phonePairing?.kind == .code }, timeout: 5))
        let shown = try XCTUnwrap(h.controller.phonePairing)
        XCTAssertTrue(h.settle(until: { GTKTest.contains(dialog.cast(), text: shown.spacedCode) }, timeout: 3),
                      "The dialog must render the new code before the phone answers")
        XCTAssertTrue(GTKTest.contains(dialog.cast(), text: localized(.phone_pair_code_title, "Telefonul Anei")))

        typed.value = shown.code
        XCTAssertTrue(h.settle(until: { GTKTest.visibleDialog(self.window) == nil }, timeout: 5), "Paired: the dialog closes")
        XCTAssertEqual(h.toasts.last, localized(.phone_status_connected, "Telefonul Anei"))
        XCTAssertTrue(h.controller.phone.canSign, "Closing the dialog keeps the new link")
        XCTAssertEqual(h.controller.phonePanel.kind, .connected)
        XCTAssertEqual(h.phoneStore.peers.map(\.key), [phoneKey.publicKey])
        XCTAssertNil(h.controller.phonePairing)
    }

    func testClosingTheConnectionDialogWithdrawsTheCode() throws {
        let h = make()
        presentPhonePairing(parent: window.widget, controller: h.controller)
        let dialog = try XCTUnwrap(self.dialog)
        XCTAssertTrue(h.settle(until: { h.controller.phonePairing?.kind == .scan }, timeout: 3))
        // libadwaita 1.5 (Ubuntu 24.04) ignores a close request during the opening animation; the dialog stays open.
        GTKTest.pump(1)
        _ = adw_dialog_close(dialog)
        XCTAssertTrue(h.settle(until: { h.controller.phonePairing == nil }, timeout: 3))
        XCTAssertFalse(h.phoneCentral.scanning)
    }

    func testEveryStateOfTheConnectionDialogSaysWhatToDo() {
        var newCodes = 0
        let content = PhonePairingContent(newCode: { newCodes += 1 })
        adw_application_window_set_content(window.cast(), content.root)
        let url = URL(string: "esemnbun://pair#test")!

        content.show(PhoneSignerPairingView(kind: .scan, url: url))
        XCTAssertTrue(GTKTest.contains(content.root, text: L10n.text(.phone_pair_privacy)))
        GTKTest.pump(0.1)

        content.show(PhoneSignerPairingView(kind: .code, phone: "iPhone", code: "482913", attemptsLeft: 2))
        XCTAssertTrue(GTKTest.contains(content.root, text: "482 913"))
        XCTAssertTrue(GTKTest.contains(content.root, text: localized(.phone_pair_code_wrong, "2")))
        XCTAssertTrue(GTKTest.contains(content.root, text: L10n.text(.phone_pair_code_body)))

        let notices: [(PhoneSignerPairingView.Kind, String, Bool)] = [
            (.expired, L10n.text(.phone_pair_expired), true),
            (.failed, L10n.text(.phone_pair_failed), true),
            (.unavailable, L10n.text(.phone_pair_unavailable), false),
            (.bluetoothOff, L10n.text(.phone_bluetooth_off_hint), false),
            (.bluetoothDenied, L10n.text(.phone_bluetooth_denied_hint), false),
            (.noBluetooth, L10n.text(.phone_bluetooth_missing_hint), false),
        ]
        for (kind, text, offersNewCode) in notices {
            content.show(PhoneSignerPairingView(kind: kind))
            XCTAssertTrue(GTKTest.contains(content.root, text: text), "\(kind)")
            let again = GTKTest.buttons(content.root, labelled: L10n.text(.phone_pair_new_code))
            XCTAssertEqual(again.count, offersNewCode ? 1 : 0, "\(kind)")
            again.forEach { GTKTest.click($0) }
        }
        XCTAssertEqual(newCodes, 2)

        // The same state again is not rebuilt; "done" leaves the dialog to close itself.
        let before = GTKTest.descendants(content.root).count
        content.show(PhoneSignerPairingView(kind: .noBluetooth))
        XCTAssertEqual(GTKTest.descendants(content.root).count, before)
        content.show(PhoneSignerPairingView(kind: .done, phone: "iPhone"))
        XCTAssertTrue(GTKTest.texts(content.root).isEmpty)
    }

    func testTheCodeIsDrawnBlackOnWhiteWithTheQuietZone() throws {
        let code = try XCTUnwrap(QRCode(text: "esemnbun://pair#quiet-zone"))
        let side: Int32 = 240
        let surface = try XCTUnwrap(cairo_image_surface_create(CAIRO_FORMAT_RGB24, side, side))
        defer { cairo_surface_destroy(surface) }
        let cr = try XCTUnwrap(cairo_create(surface))
        PhonePairingContent.draw(code, cr, Double(side), Double(side))
        cairo_destroy(cr)
        cairo_surface_flush(surface)
        let stride = Int(cairo_image_surface_get_stride(surface))
        let pixels = try XCTUnwrap(cairo_image_surface_get_data(surface))
        func pixel(_ x: Int, _ y: Int) -> UInt32 {
            UnsafeRawPointer(pixels).load(fromByteOffset: y * stride + x * 4, as: UInt32.self) & 0x00FF_FFFF
        }
        let modules = code.size + 2 * QRCode.quietZone
        let scale = Int(side) / modules
        let origin = (Int(side) - scale * modules) / 2
        XCTAssertEqual(pixel(origin, origin), 0xFFFFFF, "quiet zone")
        let finder = origin + QRCode.quietZone * scale
        XCTAssertEqual(pixel(finder, finder), 0x000000, "top-left finder pattern")
        XCTAssertEqual(pixel(finder + scale, finder + scale), 0xFFFFFF, "inside the finder ring")
    }

    // MARK: - Preferences › Phone for signing

    func testThePhoneSettingsListThePhonesAndForgetThem() throws {
        let h = make(phones: [Fixtures.phone("iPhone 13 Pro"), Fixtures.phone("Pixel 8")])
        presentPhoneSettings(parent: window.widget, controller: h.controller)
        let dialog = try XCTUnwrap(self.dialog)
        XCTAssertFalse(GTKTest.rows(dialog.cast(), titled: "iPhone 13 Pro").isEmpty)
        XCTAssertFalse(GTKTest.rows(dialog.cast(), titled: "Pixel 8").isEmpty)
        XCTAssertEqual(GTKTest.buttons(dialog.cast(), labelled: L10n.text(.phone_menu_another)).count, 1)

        GTKTest.buttons(dialog.cast(), tooltip: localized(.phone_menu_forget, "Pixel 8")).forEach { GTKTest.click($0) }
        GTKTest.pump()
        XCTAssertEqual(h.controller.phone.phones.map(\.name), ["iPhone 13 Pro"])
        XCTAssertTrue(GTKTest.rows(dialog.cast(), titled: "Pixel 8").isEmpty)

        GTKTest.buttons(dialog.cast(), tooltip: localized(.phone_menu_forget, "iPhone 13 Pro")).forEach { GTKTest.click($0) }
        GTKTest.pump()
        XCTAssertFalse(GTKTest.rows(dialog.cast(), titled: L10n.text(.phone_settings_none)).isEmpty)
        XCTAssertEqual(h.phoneStore.resets, 1)

        // "Connect a phone…" replaces the list with the connection dialog.
        GTKTest.click(GTKTest.button(dialog.cast(), labelled: L10n.text(.phone_connect_action)))
        XCTAssertTrue(h.settle(until: { h.controller.phonePairing?.kind == .scan }, timeout: 3))
        XCTAssertTrue(GTKTest.pump(until: {
            GTKTest.visibleDialog(self.window).map { GTKTest.contains($0.cast(), text: L10n.text(.phone_pair_step_scan)) } ?? false
        }, timeout: 3))
    }

    // MARK: - Sign page panel

    func testThePanelFollowsThePhoneFromIntroductionToItsCard() throws {
        let h = make()
        let panel = PhonePanel(controller: h.controller)
        var connects = 0
        panel.onConnect = { connects += 1 }
        adw_application_window_set_content(window.cast(), panel.root)
        h.controller.setSigningSource(phone: true)
        h.controller.setWindowVisible(true)
        h.settle()
        let intro = PhonePanelContent(panel: h.controller.phonePanel, stage: nil, busy: false)
        XCTAssertTrue(GTKTest.contains(panel.root, text: intro.title))
        GTKTest.click(GTKTest.button(panel.root, labelled: L10n.text(.phone_connect_action)))
        XCTAssertEqual(connects, 1)
        panel.setCompact(true)
        XCTAssertTrue(GTKTest.contains(panel.root, text: intro.title))
        panel.setCompact(false)

        // A phone paired earlier, away: its last card is shown, dimmed, with the options to connect or forget.
        h.controller.shutdown()
        let phoneKey = PhoneSignerIdentityKey()
        let paired = PhoneSignerPeer(key: phoneKey.publicKey, name: "Telefonul Anei", certificate: card)
        let second = make(phones: [paired])
        let away = PhonePanel(controller: second.controller)
        away.onConnect = { connects += 1 }
        adw_application_window_set_content(window.cast(), away.root)
        connect(second, phoneKey: phoneKey)
        GTKTest.pump(0.1)   // the card is drawn
        let content = PhonePanelContent(panel: second.controller.phonePanel, stage: nil, busy: false)
        XCTAssertNotNil(content.face)
        XCTAssertTrue(GTKTest.contains(away.root, text: content.title))

        // The stage the phone reports is shown while it signs.
        second.controller.phone.report(.waitingForCard)
        second.settle()
        let working = PhonePanelContent(panel: second.controller.phonePanel, stage: .waitingForCard, busy: false)
        XCTAssertTrue(GTKTest.contains(away.root, text: working.title))
        second.controller.phone.report(nil)
        second.settle()

        GTKTest.click(GTKTest.button(away.root, labelled: L10n.text(.phone_menu_another)))
        XCTAssertEqual(connects, 2)
        GTKTest.click(GTKTest.button(away.root, labelled: localized(.phone_menu_forget, "Telefonul Anei")))
        XCTAssertTrue(second.settle(until: { second.controller.phone.phones.isEmpty }, timeout: 3))
        XCTAssertEqual(second.controller.phonePanel.kind, .intro)
    }

    func testPINChangeCannotOpenOrSubmitForThePhoneEvenWithTheSameCertificate() throws {
        let key = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: key.publicKey, name: "Phone", certificate: card)])
        h.cardData.certificates[Fixtures.readers[0]] = SigningService.CertificateSummary(der: card)
        h.insert(1, generation: 2)
        let reader = try XCTUnwrap(h.controller.pinChangeTarget)
        h.controller.pinChanger = { _, _, _, _, _ in XCTFail("The phone cannot change a reader PIN"); return nil }
        connect(h, phoneKey: key)
        XCTAssertEqual(h.controller.phone.certificate?.der, reader.certificateDER)
        for count in [1, 0] {
            h.insert(count, generation: 2)
            XCTAssertFalse(h.controller.canChangeCardPIN)
            XCTAssertNil(h.controller.pinChangeTarget)
            XCTAssertNil(ChangePINDialog(controller: h.controller, target: reader, parent: window.widget) {})
            XCTAssertNil(GTKTest.visibleDialog(window))
            var result: AppController.PINChangeOutcome?
            h.controller.changeCardPIN(for: reader, current: "12345678", new: "87651234") { result = $0 }
            guard case .unavailable? = result else { return XCTFail("A reader must be active and selected") }
            XCTAssertTrue(h.bridge.forgotten.isEmpty)
        }
    }

    func testPreviewEndsWithItsOwnSourceEvenWhenTheOtherSourceHasTheSameCard() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Phone", certificate: card)])
        connect(h, phoneKey: phoneKey)
        let session = try XCTUnwrap(h.controller.identitySession)
        let cert = try XCTUnwrap(h.controller.phone.certificate)
        let document = try XCTUnwrap(DemoMode("1").identities.first?.document)
        let cards = h.controller.identityCards
        cards.setDuration(-1)
        h.cardData.certificates[Fixtures.readers[0]] = cert
        h.insert(1, generation: 2)
        let slot = try XCTUnwrap(h.controller.cards.first)
        XCTAssertEqual(slot.certificate?.der, cert.der)
        cards.reveal(.init(document: document, certificate: cert, source: .reader(slot.key)))
        h.insert(0)
        XCTAssertFalse(cards.hasDetails(for: cert.sha1Hex))
        XCTAssertTrue(session === h.controller.identitySession)

        h.insert(1, generation: 3)
        cards.reveal(.init(document: document, certificate: cert, source: .phone(session)))
        showIdentityDetails(parent: window.widget, controller: h.controller, usingPhone: true)
        // Disconnect before the dialog's first frame. libadwaita 1.5 reports
        // the dialog as visible before the underlying sheet has opened.
        XCTAssertNotNil(GTKTest.visibleDialog(window))
        session.close()
        XCTAssertTrue(h.settle(until: { !cards.hasDetails(for: cert.sha1Hex) }, timeout: 3),
                      "The phone preview must be evicted despite the reader's matching card")
        XCTAssertTrue(h.settle(until: { GTKTest.visibleDialog(self.window) == nil }, timeout: 3),
                      "A disconnect during presentation must dismiss the details dialog")
        XCTAssertEqual(h.controller.phone.certificate?.der, cert.der, "The cached certificate remains for reconnect")
        XCTAssertEqual(h.controller.cards.first?.certificate?.der, cert.der)
        XCTAssertNil(h.controller.identitySession)
    }

    /// Same fictional subject serial and minimal public fields as the Mac phone-preview tests.
    private func previewCertificate(_ holder: String) -> Data {
        func tlv(_ tag: UInt8, _ value: Data) -> Data { Data([tag, UInt8(value.count)]) + value }
        let empty = tlv(0x30, Data())
        let attribute = tlv(0x06, Data([0x55, 4, 5])) + tlv(0x0C, Data(holder.utf8))
        let subject = tlv(0x30, tlv(0x31, tlv(0x30, attribute)))
        let key = tlv(0x30, empty + tlv(0x03, Data([0, 1])))
        let fields = tlv(0x02, Data([1])) + empty + empty + empty + subject + key
        return tlv(0x30, tlv(0x30, fields))
    }

    func testApprovedPhonePortraitSurvivesClosingUntilSavedAndUnlockIsLocal() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Phone")])
        let panel = PhonePanel(controller: h.controller)
        adw_application_window_set_content(window.cast(), panel.root)
        let holder = "0000000000000", requests = Locked(0)
        let der = previewCertificate(holder)
        let document = try Fixtures.sampleDocument(holderID: holder)
        XCTAssertTrue(document.matchesSigningCertificate(der))
        let bytes = try document.savedPreview(certificateDER: der)
        var host = phoneHost()
        host.certificate = { der }
        host.sharePreview = { _, _ in requests.value += 1; return bytes }
        connect(h, phoneKey: phoneKey, host: host)
        let cards = h.controller.identityCards
        let choice = try XCTUnwrap(PhoneCardSelection(h.controller))
        let id = choice.certificate.sha1Hex
        func click(_ key: L10n.Key) throws {
            let button = try XCTUnwrap(GTKTest.buttons(panel.root, tooltip: L10n.text(key)).first)
            XCTAssertNotEqual(gtk_widget_get_visible(button), 0)
            GTKTest.click(button)
            GTKTest.pump(0.4)
        }
        GTKTest.pump()
        XCTAssertEqual(choice.action, .importPhone)
        XCTAssertEqual(requests.value, 0)
        try click(.phone_preview_hint)
        let first = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(first.widget, text: L10n.text(.phone_preview_source)) }))
        XCTAssertNotNil(GTKTest.button(first.widget, labelled: L10n.text(.identity_export)))
        XCTAssertFalse(GTKTest.buttons(first.widget, tooltip: localized(.identity_copy_value, L10n.text(.identity_number))).isEmpty)
        XCTAssertEqual(cards.shared(on: choice.session)?.document.portrait, document.portrait)
        XCTAssertFalse(cards.hasSaved(for: id))
        XCTAssertNil(cards.portrait(for: id), "A temporary phone grant does not populate the reader")
        GTKTest.dismissDialogs(window)
        XCTAssertTrue(GTKTest.widgets(panel.root, ofType: gtk_picture_get_type()).contains {
            gtk_widget_get_visible($0) != 0 && gtk_picture_get_paintable($0.opaque) != nil
        })
        XCTAssertFalse(choice.canOpen(h.controller), "The old Import button must be stale after consent")
        try click(.linux_cards_show)
        let again = try XCTUnwrap(dialog)
        GTKTest.click(GTKTest.button(again.widget, labelled: L10n.text(.linux_cards_save)))
        XCTAssertTrue(GTKTest.pump(until: { cards.hasSaved(for: id) && !cards.busy }))
        XCTAssertEqual(h.previewVault.saves.count, 1)
        XCTAssertNil(cards.shared(on: choice.session))
        cards.lock()
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) == nil }))
        XCTAssertEqual(PhoneCardSelection(h.controller)?.action, .unlock)
        try click(.identity_preview_open)
        XCTAssertTrue(GTKTest.pump(until: { cards.portrait(for: id) == document.portrait }))
        let reopened = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.contains(reopened.widget, text: L10n.text(.identity_preview_source)))
        XCTAssertEqual(requests.value, 1, "View and Unlock must not send another request")
        XCTAssertTrue(h.vault.saves.isEmpty && h.pinRequests.isEmpty && h.signer.signed.isEmpty)
    }

    func testChangingThePhoneCardWithdrawsThePhotoAndInvalidatesTheOldAction() throws {
        let key = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: key.publicKey, name: "Phone")])
        let holder = "0000000000000"
        let announced = Locked(previewCertificate(holder))
        let updates = AsyncStream<Void>.makeStream()
        defer { updates.continuation.finish() }
        let bytes = try Fixtures.sampleDocument(holderID: holder).savedPreview(certificateDER: announced.value)
        let requests = Locked(0)
        var host = phoneHost()
        host.certificate = { announced.value }
        host.identityChanges = { updates.stream }
        host.sharePreview = { _, _ in requests.value += 1; return bytes }
        connect(h, phoneKey: key, host: host)
        let first = try XCTUnwrap(PhoneCardSelection(h.controller))
        showPhoneDetails(parent: window.widget, controller: h.controller, selection: first)
        let cards = h.controller.identityCards
        XCTAssertTrue(GTKTest.pump(until: { cards.shared(on: first.session) != nil }))
        let view = try XCTUnwrap(PhoneCardSelection(h.controller))
        XCTAssertEqual(view.action, .view)
        // A reader with the same eID has a separate grant and lifetime.
        let same = view.certificate
        h.cardData.certificates[Fixtures.readers[0]] = same
        h.insert(1)
        let slot = try XCTUnwrap(h.controller.cards.first)
        cards.reveal(.init(document: try Fixtures.sampleDocument(), certificate: same, source: .reader(slot.key)))
        h.insert(0)
        XCTAssertFalse(cards.hasDetails(for: same.sha1Hex))
        XCTAssertNotNil(cards.shared(on: first.session))
        announced.value = previewCertificate("0000000000001")
        updates.continuation.yield(())
        XCTAssertTrue(h.settle(until: {
            h.controller.phone.certificate?.der == announced.value && !cards.unlocked &&
                GTKTest.visibleDialog(self.window) == nil
        }, timeout: 3))
        XCTAssertEqual(PhoneCardSelection(h.controller)?.action, .importPhone)
        XCTAssertFalse(first.canOpen(h.controller))
        showPhoneDetails(parent: window.widget, controller: h.controller, selection: view)
        GTKTest.pump()
        XCTAssertEqual(requests.value, 1)
        XCTAssertNil(GTKTest.visibleDialog(window))
        XCTAssertTrue(h.previewVault.saves.isEmpty && h.vault.saves.isEmpty && h.pinRequests.isEmpty)
    }

    func testPhoneWithNoSharingCapabilityCanRegisterButNeverRequestsAPhoto() throws {
        let key = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: key.publicKey, name: "Phone")])
        connect(h, phoneKey: key)
        let selected = try XCTUnwrap(PhoneCardSelection(h.controller))
        XCTAssertNil(selected.action)
        presentCardSettings(parent: window.widget, controller: h.controller)
        GTKTest.pump(0.4)
        let settings = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.contains(settings.widget, text: L10n.text(.card_phone_no_import)))
        XCTAssertTrue(GTKTest.buttons(settings.widget, tooltip: L10n.text(.phone_preview_hint)).isEmpty)
        GTKTest.dismissDialogs(window)
        showSavedCards(parent: window.widget, controller: h.controller)
        GTKTest.pump(0.4)
        let saved = try XCTUnwrap(dialog)
        GTKTest.click(GTKTest.button(saved.widget, labelled: L10n.text(.linux_cards_add)))
        GTKTest.pump(0.4)
        let add = try XCTUnwrap(dialog)
        XCTAssertTrue(GTKTest.contains(add.widget, text: L10n.text(.card_phone_add_hint)))
        XCTAssertTrue(GTKTest.buttons(add.widget, labelled: L10n.text(.phone_preview_get)).isEmpty)
        GTKTest.click(GTKTest.button(add.widget, labelled: L10n.text(.linux_cards_add)))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) == saved }))
        XCTAssertEqual(h.controller.identityCards.index.cards, [.init(id: selected.certificate.sha1Hex)])
        XCTAssertTrue(h.previewVault.saves.isEmpty && h.vault.saves.isEmpty && h.pinRequests.isEmpty)
    }

    func testPhonePreviewExplainsTheFailureWithoutRequestingAPIN() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Phone", certificate: card)])
        let refusal = Locked<PhoneSignerFailureCode>(.declined)
        var host = phoneHost()
        host.sharePreview = { _, _ in throw PhoneSignerFailure(refusal.value) }
        connect(h, phoneKey: phoneKey, host: host)
        showIdentityDetails(parent: window.widget, controller: h.controller, usingPhone: true)
        let sheet = try XCTUnwrap(dialog).cast(GtkWidget.self)
        let cases: [(PhoneSignerFailureCode, L10n.Key)] = [
            (.declined, .phone_preview_declined), (.busy, .phone_preview_busy),
            (.cancelled, .phone_preview_cancelled), (.noCard, .phone_preview_missing),
            (.cardChanged, .phone_preview_mismatch), (.unsupported, .phone_error_update),
            (.connectionLost, .phone_error_connection), (.invalidRequest, .phone_preview_failed)
        ]
        for (code, key) in cases {
            refusal.value = code
            if code != .declined { // Clicking Import starts the first request, retries are explicit.
                GTKTest.click(try XCTUnwrap(GTKTest.buttons(sheet, labelled: L10n.text(.phone_preview_get)).last))
            }
            XCTAssertTrue(h.settle(until: {
                !h.controller.identityCards.busy && GTKTest.contains(sheet, text: L10n.text(key))
            }, timeout: 3), code.rawValue)
        }
        XCTAssertFalse(h.controller.identityCards.unlocked)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
    }

    func testLockWithdrawsPendingPhonePreviewWithoutSavingOrSigning() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Phone", certificate: card)])
        let started = Locked(false), cancelled = Locked(false)
        let wait = AsyncStream<Void>.makeStream()
        defer { wait.continuation.finish() }
        var host = phoneHost()
        host.sharePreview = { _, _ in
            started.value = true
            for await _ in wait.stream { break }
            cancelled.value = Task.isCancelled
            throw CancellationError()
        }
        connect(h, phoneKey: phoneKey, host: host)
        let cards = h.controller.identityCards
        let id = try XCTUnwrap(h.controller.phone.certificate?.sha1Hex)
        showIdentityDetails(parent: window.widget, controller: h.controller, usingPhone: true)
        let sheet = try XCTUnwrap(dialog)
        XCTAssertTrue(h.settle(until: { started.value && cards.busy }, timeout: 3))
        XCTAssertTrue(GTKTest.contains(sheet.widget, text: L10n.text(.phone_preview_wait)))
        cards.lock()
        XCTAssertTrue(h.settle(until: {
            cancelled.value && !cards.busy && GTKTest.visibleDialog(self.window) == nil
        }, timeout: 3))
        XCTAssertFalse(cards.hasDetails(for: id))
        XCTAssertFalse(cards.hasSaved(for: id))
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
    }

    // MARK: - Signing through the phone

    /// The batch the phone producer is handed to, scripted per test. Runs on the controller's phone queue.
    private struct PhoneBatch: BatchSigning {
        let run: ([SignItem], (SigningService.Step) -> Void, (SignItem, Result<URL, Error>, Bool) -> Void) -> Error?
        func sign(_ items: [SignItem], pin: String, remember: Bool, pinSavePermit: PINSavePermit?, cert: SigningService.CertificateSummary,
                  reader: String, progress: @escaping (SigningService.Step) -> Void,
                  completed: (SignItem, Result<URL, Error>, Bool) -> Void) -> Error? {
            precondition(pin.isEmpty && reader.isEmpty, "The phone holds the PIN and the card")
            return run(items, progress, completed)
        }
    }

    /// PS-13: the Background portal's status follows the chosen source, so it never reports a reader nobody uses.
    func testTheBackgroundStatusFollowsTheChosenSource() {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Telefonul Anei", certificate: card)])
        let source = L10n.text(.phone_source_phone)
        XCTAssertFalse(h.controller.trayStatus.text.hasPrefix(source), "The reader is the source")

        h.controller.setSigningSource(phone: true)
        XCTAssertEqual(h.controller.trayStatus, TrayStatus(connected: false, text: source),
                       "No window yet, so nothing looks for the phone: only the source is named")
        connect(h, phoneKey: phoneKey)
        XCTAssertTrue(h.controller.trayStatus.connected)
        XCTAssertTrue(h.controller.trayStatus.text.hasPrefix("\(source) · "))
        XCTAssertTrue(h.controller.trayStatus.text.contains("Telefonul Anei"))
        XCTAssertEqual(h.controller.backgroundStatusText, h.controller.trayStatus.text)

        h.controller.setSigningSource(phone: false)
        XCTAssertFalse(h.controller.trayStatus.text.hasPrefix(source))
    }

    func testNativePhoneSigningNeedsHostConsentForTheConnectedCardAndNeverALocalPIN() throws {
        let key = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: key.publicKey, name: "Telefonul Anei", certificate: card)])
        h.controller.setBridgeEnabled(true)
        connect(h, phoneKey: key)
        let cert = try XCTUnwrap(h.controller.phone.certificate)
        h.vault.stored[cert.sha1Hex] = "1111"
        var request = BridgeRequest(origin: nil, operation: .signPDF, documentName: "contract.pdf",
                                    format: "PAdES-T", pinIncluded: false,
                                    inputPaths: ["/documents/contract.pdf"], outputPath: "/documents/signed.pdf")
        request.remoteCard = true
        request.certificateSHA1 = "cert0"
        var answer: BridgeDecision?
        h.bridge.authorize?(request) { answer = $0 }
        guard case .deny? = answer else { return XCTFail("The reader cannot stand in for the phone") }
        XCTAssertTrue(h.consents.isEmpty)

        request.certificateSHA1 = cert.sha1Hex
        answer = nil
        h.bridge.authorize?(request) { answer = $0 }
        XCTAssertNil(answer)
        let prompt = try XCTUnwrap(h.consents.last)
        XCTAssertEqual(prompt.request.holder, cert.holder)
        XCTAssertFalse(prompt.request.hasStoredPIN)
        XCTAssertNil(prompt.request.trustOrigin)
        prompt.answer(.sign)
        guard case .allow(nil, let id, nil)? = answer else { return XCTFail("Only the phone should handle its PIN") }
        XCTAssertEqual(id, cert.sha1Hex)
        h.bridge.onSignResult?(request, nil)

        answer = nil
        h.bridge.authorize?(request) { answer = $0 }
        XCTAssertEqual(h.consents.count, 2)
        h.controller.setSigningSource(phone: false)
        h.consents.last?.answer(.sign)
        guard case .deny? = answer else { return XCTFail("Approval cannot outlive the phone's connection") }
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertFalse(h.controller.bridgeSigning)
    }

    /// PS-08: while "Phone" is chosen a web page is offered the phone's card and no reader's card, and the
    /// phone is asked: no consent and no PIN on this computer.
    func testAWebPageIsOfferedThePhonesCardAndNothingIsAskedHere() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Telefonul Anei", certificate: card)])
        h.controller.setBridgeEnabled(true)
        let offer = try XCTUnwrap(h.bridge.remoteCard)
        XCTAssertNil(try offer(), "The reader is the source")

        h.controller.setSigningSource(phone: true)
        XCTAssertThrowsError(try offer(), "Phone is chosen but not connected: no reader's card stands in") {
            XCTAssertEqual($0 as? PhoneSignerFailure, PhoneSignerFailure(.connectionLost))
        }
        connect(h, phoneKey: phoneKey)
        let remote = try XCTUnwrap(try offer())
        XCTAssertEqual(remote.certificate.der, card)

        // A page's request goes to the phone. The window is closed meanwhile: the link stays until the page
        // has its answer. (The fake phone has no card key: it refuses, which is an answer too.)
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: nil,
                                    format: "XAdES-T", pinIncluded: false)
        let digestInfo = Data([0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01,
                               0x05, 0x00, 0x04, 0x20]) + Data(repeating: 7, count: 32)
        let outcome = Locked<Result<Data, Error>?>(nil)
        DispatchQueue.global().async { outcome.value = Result { try remote.sign(digestInfo, request, "batch-1") } }
        XCTAssertTrue(h.settle(until: { h.controller.bridgeSigning }, timeout: 5))
        h.controller.setWindowVisible(false)
        XCTAssertTrue(h.settle(until: { outcome.value != nil }, timeout: 10))
        guard case .failure(let failure)? = outcome.value else { return XCTFail("The fake phone cannot sign") }
        XCTAssertEqual(failure as? PhoneSignerFailure, PhoneSignerFailure(.cardError))
        XCTAssertTrue(h.settle(until: { h.controller.phone.stage == nil }, timeout: 3))
        XCTAssertTrue(h.phoneCentral.scanning, "The link was kept behind the closed window")

        h.bridge.onSignResult?(request, failure)
        XCTAssertFalse(h.controller.bridgeSigning)
        XCTAssertFalse(h.phoneCentral.scanning, "Nothing looks for the phone behind a closed window")
        XCTAssertTrue(h.pinRequests.isEmpty, "The PIN of the phone's card is typed on the phone only")
        XCTAssertTrue(h.consents.isEmpty, "The owner approves on the phone, which is told the site")
    }

    func testABatchIsSignedThroughThePhoneAndItsFailuresAreExplained() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Telefonul Anei", certificate: card)])
        connect(h, phoneKey: phoneKey)
        let folder = TestEnvironment.directory()
        let pdf = try Fixtures.pdf(in: folder, name: "contract.pdf")
        let note = try Fixtures.file(in: folder, name: "note.txt")
        h.controller.addFiles([pdf.path, note.path])

        // Signed: the phone's stage is shown while it is asked, the timestamp step after it.
        let output = folder.appendingPathComponent("contract-semnat.pdf")
        h.controller.phoneBatchSigner = { producer in
            PhoneBatch { items, progress, completed in
                progress(.signing)
                producer.stage(.waitingForApproval)
                progress(.timestamping)
                try? Data("signed".utf8).write(to: output)
                completed(items[0], .success(output), false)
                return nil
            }
        }
        h.controller.signAll()
        XCTAssertTrue(h.controller.isSigning)
        XCTAssertTrue(h.controller.canCancelSigning)
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 5))
        XCTAssertEqual(h.controller.lastSigned, [output])
        XCTAssertNil(h.controller.phone.stage)
        XCTAssertNil(h.controller.lastError)

        // The phone returns bytes that are not the card's signature: the document fails, the link stays.
        h.controller.phoneBatchSigner = { producer in
            PhoneBatch { items, _, completed in
                for item in items {
                    do {
                        _ = try producer.signature(for: item, pin: "", reader: "",
                                                   expectedCertificate: .init(der: producer.certificate), progress: { _ in })
                        completed(item, .failure(CardError.signFailed("unexpected")), false)
                    } catch {
                        completed(item, .failure(error), false)
                    }
                }
                return PhoneSignerFailure(.connectionLost)
            }
        }
        h.toasts = []
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 10))
        XCTAssertNotNil(h.controller.lastError)
        XCTAssertEqual(h.toasts.count, 1)
        XCTAssertEqual(h.controller.signItems.map(\.url.lastPathComponent), ["note.txt"], "The signed PDF left the list")
        XCTAssertNotNil(h.controller.signItems.first?.error, "The document says why it was not signed")
        XCTAssertTrue(h.controller.phone.canSign)

        // Cancel here: no further document goes to the phone, and nothing needs explaining.
        let started = Locked(false)
        h.controller.phoneBatchSigner = { producer in
            PhoneBatch { items, _, _ in
                started.value = true
                for _ in 0..<500 where !producer.cancelled() { usleep(10_000) }
                do {
                    _ = try producer.signature(for: items[0], pin: "", reader: "",
                                               expectedCertificate: .init(der: producer.certificate), progress: { _ in })
                    return nil
                } catch { return error }
            }
        }
        h.toasts = []
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { started.value }, timeout: 3))
        h.controller.cancelPhoneSigning()
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 10))
        XCTAssertTrue(h.toasts.isEmpty, "A cancelled batch is not an error")
        XCTAssertFalse(h.controller.canCancelSigning)
    }

    func testAgentBatchAsksPhoneForWholeListAndStopsOnFirstInvalidSignature() throws {
        let key = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: key.publicKey, name: "Telefon", certificate: card)])
        let directory = TestEnvironment.directory()
        let bytes = try Data(contentsOf: Fixtures.pdf(in: directory))
        let documents = ["first.pdf", "second.pdf"].map {
            MCPDocument(filename: $0, hash: bytes.sha256().hexString, stamp: nil, bytes: bytes)
        }
        let asked = Locked<[PhoneSignerSignRequest]>([])
        var host = phoneHost()
        host.sign = { request, _, progress in
            asked.value.append(request)
            progress(.waitingForCard)
            return Data(repeating: 0x5A, count: 512)
        }
        connect(h, phoneKey: key, host: host)
        var review: (([PDFStampPlacement?]?) -> Void)?
        h.controller.askAgentBatch = { _, _, _, details, answer in
            XCTAssertTrue(details.allSatisfy { $0.contains("Telefon") })
            review = answer
            return { answer(nil) }
        }
        var started = 0
        var finished = false
        h.controller.signAgentBatch(documents, folder: directory, client: "Editor", authorized: { true },
                                    willSign: { started += 1 }, mayStart: { true },
                                    save: { _, _ in XCTFail("Expected invalid signature") }) { error in
            XCTAssertNotNil(error)
            finished = true
        }
        XCTAssertTrue(asked.value.isEmpty)
        review?([nil, nil])
        XCTAssertTrue(h.settle(until: { finished }, timeout: 10))
        XCTAssertEqual(started, 1)
        XCTAssertEqual(asked.value.count, 1)
        XCTAssertEqual(asked.value.first?.documents, documents.map(\.filename))
        XCTAssertEqual(asked.value.first?.index, 0)
        XCTAssertTrue(h.pinRequests.isEmpty && h.approvals.isEmpty)
        XCTAssertFalse(h.controller.isSigning)
    }

    /// PS-13: a local agent's request follows the chosen source. The document is reviewed and approved here,
    /// then the phone asks its owner; this computer asks for no PIN.
    func testAnAgentsRequestIsReviewedHereAndThenSentToThePhone() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Telefonul Anei", certificate: card)])
        let staged = try Fixtures.pdf(in: TestEnvironment.directory(), name: "agent.pdf")
        let pdf = try Data(contentsOf: staged)
        var results: [Result<Data, Error>] = []
        var started = 0
        func request() {
            h.controller.signAgentPDF(pdf, name: "agent.pdf", stagingURL: staged, authorized: { true },
                                      willSign: { started += 1 }, completion: { results.append($0) })
        }
        func code(_ result: Result<Data, Error>) -> String? {
            if case .failure(AppController.AgentSigningError.phone(let code)) = result { return code }
            return nil
        }

        // The phone is known but away. The window opens and the phone is looked for during the review; no
        // reader's card stands in when it is still away afterwards.
        h.controller.setSigningSource(phone: true)
        request()
        XCTAssertEqual(h.presented, 1)
        XCTAssertTrue(h.controller.isSigning)
        XCTAssertTrue(h.settle(until: { h.phoneCentral.scanning }, timeout: 3), "Looked for while the document is reviewed")
        XCTAssertEqual(h.stamps.count, 1)
        h.stamps[0].answer(.proceed(nil))
        XCTAssertEqual(h.approvals.count, 1)
        XCTAssertTrue(h.approvals[0].body.contains("agent.pdf"))
        XCTAssertTrue(h.approvals[0].body.contains("Telefonul Anei"), "The approval says where the PIN is asked")
        h.approvals[0].answer(true)
        XCTAssertEqual(results.count, 1)
        if case .failure(AppController.AgentSigningError.noCard)? = results.first {} else { XCTFail("Expected no card") }
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertFalse(h.phoneCentral.scanning, "The window decides again once the request ended")

        // Connected: the phone's owner approves there and the job is reported as signing. (The fake phone has
        // no card key; what it returns is refused, and nothing says whether a card was used.)
        let waits = Locked(false)
        var host = phoneHost()
        host.sign = { _, _, progress in
            if waits.value { try await Task.sleep(nanoseconds: 30_000_000_000) }
            progress(.waitingForCard)
            return Data(repeating: 0x5A, count: 512)
        }
        connect(h, phoneKey: phoneKey, host: host)
        request()
        h.stamps[1].answer(.proceed(nil))
        h.approvals[1].answer(true)
        XCTAssertTrue(h.settle(until: { results.count == 2 }, timeout: 10))
        XCTAssertEqual(started, 1, "Reported once the phone's owner approved")
        XCTAssertEqual(code(results[1]), "OUTCOME_UNKNOWN")
        XCTAssertNil(h.controller.phone.stage)
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertTrue(h.controller.phone.canSign, "The link stays")

        // Withdrawn by the agent (or the deadline) while the phone still shows the request.
        waits.value = true
        request()
        h.stamps[2].answer(.proceed(nil))
        h.approvals[2].answer(true)
        XCTAssertTrue(h.controller.canCancelSigning)
        h.controller.cancelAgentPreview()
        XCTAssertTrue(h.settle(until: { results.count == 3 }, timeout: 10))
        if case .failure(AppController.AgentSigningError.cancelled) = results[2] {} else { XCTFail("Expected cancelled") }
        XCTAssertEqual(started, 1, "A withdrawn request never reached signing")
        XCTAssertFalse(h.controller.isSigning)

        XCTAssertTrue(h.pinRequests.isEmpty, "The PIN of the phone's card is typed on the phone only")
        XCTAssertTrue(h.consents.isEmpty)
    }

    /// The stamp an agent's document was given in the editor, with a place of its own on single pages, is the
    /// one its signature is built with. The core builds the stamped document before it asks for the card's
    /// signature: with places that fit, the phone is asked; with a place outside its page the request stops
    /// at the document and the phone never hears of it.
    func testAnAgentsStampWithItsOwnPlacesIsTheOneTheDocumentIsBuiltWith() throws {
        let phoneKey = PhoneSignerIdentityKey()
        let h = make(phones: [PhoneSignerPeer(key: phoneKey.publicKey, name: "Telefonul Anei", certificate: card)])
        let staged = try Fixtures.pdf(pages: 3, in: TestEnvironment.directory(), name: "agent.pdf")
        let pdf = try Data(contentsOf: staged)
        var results: [Result<Data, Error>] = []
        var started = 0
        let asked = Locked(0)
        var host = phoneHost()
        host.sign = { _, _, progress in
            asked.value += 1
            progress(.waitingForCard)
            return Data(repeating: 0x5A, count: 512)
        }
        connect(h, phoneKey: phoneKey, host: host)
        /// The request number `number`: the editor answers with `stamp`, and the document is approved.
        func request(_ stamp: PDFStampPlacement, number: Int) {
            h.controller.signAgentPDF(pdf, name: "agent.pdf", stagingURL: staged, authorized: { true },
                                      willSign: { started += 1 }, completion: { results.append($0) })
            XCTAssertEqual(h.stamps.count, number)
            guard h.stamps.count == number else { return }
            XCTAssertEqual(h.stamps[number - 1].item.stamp?.pagePlaces, [:], "The editor starts with one place for every page")
            h.stamps[number - 1].answer(.proceed(stamp))
            XCTAssertEqual(h.approvals.count, number)
            guard h.approvals.count == number else { return }
            h.approvals[number - 1].answer(true)
        }

        // Top left on page 1, bottom right on page 3, nothing on page 2.
        let placed = PDFStampPlacement(page: 2, otherPages: [0], pagePlaces: [
            0: PDFStampRect(x: 0, y: 0, width: 0.40, height: 0.113),
            2: PDFStampRect(x: 0.60, y: 0.887, width: 0.40, height: 0.113),
        ]).bound(to: pdf)
        request(placed, number: 1)
        XCTAssertTrue(h.settle(until: { results.count == 1 }, timeout: 10))
        XCTAssertEqual(asked.value, 1, "The document was built with both places, then the phone was asked")
        XCTAssertEqual(started, 1)
        // The fake phone has no card key: what it returns is refused, as for any stamp.
        if case .failure(AppController.AgentSigningError.phone(let code))? = results.first {
            XCTAssertEqual(code, "OUTCOME_UNKNOWN")
        } else {
            XCTFail("Expected the phone's answer")
        }

        // The same stamp with page 1's place reaching beyond the page.
        var beyond = placed
        beyond.pagePlaces[0] = PDFStampRect(x: 0.90, y: 0, width: 0.40, height: 0.113)
        request(beyond, number: 2)
        XCTAssertTrue(h.settle(until: { results.count == 2 }, timeout: 10))
        XCTAssertEqual(asked.value, 1, "A place that does not fit its page stops the request before the phone")
        XCTAssertEqual(started, 1)
        if case .failure(CardError.signFailed(let message))? = results.last {
            XCTAssertEqual(message, "The signature stamp must fit inside the page")
        } else {
            XCTFail("Expected the document to be refused")
        }
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertTrue(h.controller.phone.canSign, "The link stays")
        XCTAssertTrue(h.pinRequests.isEmpty)
    }
}
