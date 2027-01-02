import CAdwaita
import Foundation
import MoldSignKit

/// One dialog for a fresh read, an offline saved copy or a refresh. Closing it
/// cancels the in-flight request. Phone grants stay confined to that connection.
final class IdentitySheet {
    private let controller: AppController
    private var phone: Bool
    private let requestedID: String?
    private let directory: IdentityCards
    private let generation: Int
    private let dialog = adw_dialog_new()!
    private let body = vbox(spacing: 14)
    private let footer = hbox(spacing: 10)
    private let notice = label("", classes: ["error"], xalign: 0.5, wrap: true)
    private var parent: Widget!
    private var task: Task<Void, Never>?
    private var closed = false
    private var invalidated = false
    private var reading = false
    private var unsaved = false
    private var preview: IdentityCards.Preview?
    private var boundPhone: PhoneCardSelection?
    private let phoneOwner = UUID()
    private var slotKey: String?
    private var form = [String](repeating: "", count: 3)
    private var previous: String?
    private var previousPhone: PhoneCardSelection?
    private var fieldGeneration = 0

    init(_ controller: AppController, phone: Bool, id: String? = nil) {
        self.controller = controller
        self.phone = phone
        requestedID = id
        directory = controller.identityCards
        generation = directory.lockGeneration
    }

    private var current: Bool { !closed && !invalidated && generation == directory.lockGeneration }
    /// Moldovan cards only: a Romanian card's photo is read with the number printed on it (`presentRomanianImages`).
    private var identityReaders: [CardSlot] {
        controller.cards.filter { !$0.isUSBToken && $0.certificate?.country != .romania }
    }
    private var slot: CardSlot? {
        let available = identityReaders
        if let id = requestedID { return available.first { $0.certificate?.sha1Hex == id } }
        return available.first { $0.key == slotKey } ?? available.first { $0.key == controller.selectedCard?.key } ?? available.first
    }
    private var certificate: IdentityCards.Certificate? {
        let cert = phone ? (controller.identitySession == nil ? nil : controller.phone.certificate) : slot?.certificate
        if let id = requestedID, cert?.sha1Hex != id { return nil }
        return cert
    }

    private func valid(_ copy: IdentityCards.Preview) -> Bool {
        copy.source.matches(copy.certificate, cards: controller.cards, phone: controller.identitySession)
    }

    func present(_ parent: Widget, open: Bool = false, requested: PhoneCardSelection? = nil) {
        self.parent = parent
        adw_dialog_set_title(dialog, L10n.text(.identity_details))
        adw_dialog_set_content_width(dialog, 540)
        adw_dialog_set_content_height(dialog, 646)
        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)
        margins(body, 18)
        margins(footer, 14)
        gtk_widget_set_margin_start(notice, 16)
        gtk_widget_set_margin_end(notice, 16)
        setVisible(notice, false)
        adw_toolbar_view_set_content(toolbar.opaque, scrolledPage(body))
        adw_toolbar_view_add_bottom_bar(toolbar.opaque, vbox([notice, footer]))
        adw_dialog_set_child(dialog, toolbar)
        let token = controller.observe { [weak self] in self?.update() }
        onSignal(dialog, "closed") { [self] in
            closed = true
            controller.unobserve(token)
            task?.cancel()
            if let preview, !unsaved || phone {
                directory.previewClosed(preview.certificate.sha1Hex, shared: unsaved)
            }
            preview = nil
            form.removeAll()
            controller.setIdentityPhoneWanted(false, owner: phoneOwner)
        }
        adw_dialog_present(dialog, parent)
        if let requested { return openPhone(requested) }
        if open, let id = requestedID { return openCopy(id) }
        start()
    }

    private func openPhone(_ selected: PhoneCardSelection, refresh: Bool = false) {
        guard current, phone, selected.canOpen(controller),
              certificate?.der == selected.certificate.der else { return invalidate() }
        boundPhone = selected
        if refresh || selected.action == .importPhone {
            guard selected.session.supportsPreview else { return message(.card_phone_no_import) }
            reading = true
            read(cert: selected.certificate)
        } else if let shared = directory.shared(on: selected.session) {
            show(shared, saved: false)
        } else {
            openCopy(selected.certificate.sha1Hex)
        }
    }

    private func openCopy(_ id: String) {
        let expected = certificate?.der
        if let copy = directory.preview(id), valid(copy), expected == nil || copy.certificate.der == expected {
            return show(copy, saved: directory.hasSaved(for: id))
        }
        guard directory.hasSaved(for: id) else { return start() }
        loading(.identity_preview_progress)
        let source: IdentityCards.Source
        if let session = controller.identitySession, phone, expected != nil { source = .phone(session) }
        else if !phone, let slot, expected != nil { source = .reader(slot.key) }
        else { source = .local }
        directory.unlock(id, matching: expected) { [weak self] copy in
            guard let self, self.current else { return }
            if var copy {
                copy.source = source
                guard self.valid(copy) else { return self.invalidate() }
                self.directory.reveal(copy)
                self.show(copy, saved: true)
            } else {
                self.start()
                self.message(.identity_preview_failed)
            }
        }
    }

    private func invalidate() {
        guard !closed, !invalidated else { return }
        invalidated = true
        preview = nil
        task?.cancel()
        clearBox(body)
        clearBox(footer)
        adw_dialog_force_close(dialog)
        // libadwaita 1.5 opens its sheet on the second frame. Before then
        // force_close is a no-op. Content is already gone, so finish closing
        // on the first frame the dialog accepts it, even after a slow map.
        if !closed {
            onFrame(dialog.widget) { [weak self] in
                guard let self, !self.closed else { return }
                adw_dialog_force_close(self.dialog)
            }
        }
    }

    private func update() {
        guard current else { return invalidate() }
        if let boundPhone, boundPhone.session !== controller.identitySession ||
            boundPhone.certificate.der != certificate?.der { return invalidate() }
        if unsaved, let boundPhone, directory.shared(on: boundPhone.session) == nil { return invalidate() }
        if let preview, !valid(preview) || (!unsaved && !directory.hasDetails(for: preview.certificate.sha1Hex)) {
            return invalidate()
        }
        if reading { renderForm() }
    }

    private func message(_ key: L10n.Key) {
        setLabel(notice, L10n.text(key))
        setVisible(notice, true)
    }

    private func reset() {
        fieldGeneration += 1
        setVisible(notice, false)
        clearBox(body)
        clearBox(footer)
        let close = button(L10n.text(.ui_close)) { [weak self] in
            if let self { _ = adw_dialog_close(self.dialog) }
        }
        gtk_widget_set_hexpand(close, 1)
        gtk_widget_set_halign(close, GTK_ALIGN_START)
        append(footer, close)
    }

    private func loading(_ status: L10n.Key) {
        reading = false
        reset()
        let spinner = gtk_spinner_new()!
        gtk_widget_set_size_request(spinner, 32, 32)
        gtk_spinner_start(spinner.opaque)
        let busy = vbox(spacing: 18, [spinner, centered(L10n.text(status))])
        gtk_widget_set_margin_top(busy, 100)
        append(body, busy)
        announce(body, L10n.text(status))
    }

    private func centered(_ text: String) -> Widget {
        let result = label(text, classes: ["dim-label"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(result.opaque, GTK_JUSTIFY_CENTER)
        return result
    }

    private func start() {
        // A demo read can only choose one of the in-memory fictional cards.
        // Never instantiate the scanner, transport chooser or pairing flow.
        if controller.isDemo {
            if let requestedID, let sample = directory.demoCards.first(where: { $0.certificate.sha1Hex == requestedID }) {
                show(sample, saved: false)
                return
            }
            reset()
            adw_dialog_set_title(dialog, L10n.text(.identity_read))
            for copy in directory.demoCards {
                let title = copy.certificate.holder
                append(body, button(title) { [weak self] in self?.show(copy, saved: false) })
            }
            return
        }
        reading = true
        unsaved = false
        previous = nil
        adw_dialog_set_title(dialog, L10n.text(.identity_read))
        controller.setIdentityPhoneWanted(phone, owner: phoneOwner)
        renderForm()
    }

    private func renderForm() {
        let available = identityReaders.filter { $0.certificate != nil }
        let selection = phone ? PhoneCardSelection(controller) : nil
        let connected = selection != nil
        let busy = controller.isSigning || controller.bridgeSigning || directory.busy || controller.phone.stage != nil
        let key = [phone ? "P" : "R", certificate?.sha1Hex ?? "", slot?.key ?? "", controller.status.title,
                   String(connected), String(describing: controller.phonePanel.kind), available.map(\.key).joined(),
                   phone ? "\(directory.revision):\(busy)" : ""].joined(separator: "|")
        guard previous != key || previousPhone != selection else { return }
        previousPhone = selection
        previous = key
        reset()
        let methods = hbox(classes: ["linked"])
        gtk_widget_set_halign(methods, GTK_ALIGN_CENTER)
        for (choice, title) in [(false, L10n.Key.phone_source_reader), (true, .phone_source_phone)] {
            let method = gtk_toggle_button_new_with_label(L10n.text(title))!
            gtk_toggle_button_set_active(method.cast(), phone == choice ? 1 : 0)
            onSignal(method, "clicked") { [weak self] in
                guard let self else { return }
                if self.phone == choice { gtk_toggle_button_set_active(method.cast(), 1); return }
                self.boundPhone = nil
                self.phone = choice
                self.start()
            }
            append(methods, method)
        }
        append(body, methods)
        if phone {
            let content = PhonePanelContent(panel: controller.phonePanel, stage: nil, busy: false)
            append(body, image("phone-symbolic", size: 64, classes: ["accent"]))
            if let cert = certificate, let selection {
                append(body, centered(cert.holder))
                phoneActions(selection)
            } else if connected && controller.phone.certificate != nil {
                message(.card_phone_match)
            } else {
                append(body, centered(content.title))
                if !content.hint.isEmpty { append(body, centered(content.hint)) }
                let connect = button(L10n.text(.phone_connect_action)) { [weak self] in
                    guard let self else { return }
                    presentPhonePairing(parent: self.parent, controller: self.controller)
                }
                gtk_widget_set_halign(connect, GTK_ALIGN_CENTER)
                append(body, connect)
            }
            return
        }
        if requestedID == nil, available.count > 1 {
            let row = comboRow(title: L10n.text(.phone_source_reader),
                labels: available.map { ($0.certificate?.holder ?? "") + " · " + $0.reader },
                selected: available.firstIndex { $0.key == slot?.key } ?? 0)
            onSignal(row, "notify::selected") { [weak self] _ in
                let index = Int(adw_combo_row_get_selected(row.cast()))
                guard let self, available.indices.contains(index) else { return }
                self.form = ["", "", ""]
                self.slotKey = available[index].key
                // Reject edits from the old reader immediately, but keep the row
                // alive until AdwComboRow finishes notifying selected-item.
                self.fieldGeneration += 1
                self.previous = nil
                onMain { [weak self] in
                    guard let self, self.current, self.reading, !self.phone else { return }
                    self.renderForm()
                }
            }
            let list = boxedList()
            gtk_list_box_append(list.opaque, row)
            append(body, list)
        }
        if available.isEmpty && form.allSatisfy(\.isEmpty) {
            let info = adw_status_page_new()!
            adw_status_page_set_icon_name(info.opaque, "avatar-default-symbolic")
            let token = controller.selectedCard?.isUSBToken == true
            adw_status_page_set_title(info.opaque, escapeMarkup(token ? L10n.text(.ui_insert_the_card) : controller.status.title))
            adw_status_page_set_description(info.opaque, escapeMarkup(token ? L10n.text(.linux_cards_hint) : controller.status.subtitle))
            append(body, info)
            return
        }
        append(body, centered(L10n.text(.linux_cards_hint)))
        let scan = button(L10n.text(.linux_cards_scan)) { [weak self] in
            guard let self else { return }
            chooseIdentityScan(parent: self.parent) { [weak self] number, birth, expiry in
                guard let self, self.current, self.reading else { return }
                self.form = [number, CardDates.display(birth, birth: true), CardDates.display(expiry, birth: false)]
                self.previous = nil
                self.renderForm()
            }
        }
        gtk_widget_set_halign(scan, GTK_ALIGN_CENTER)
        append(body, scan)
        let fields = entries()
        append(body, diagram(fields))
        append(body, centered(L10n.text(form.allSatisfy(\.isEmpty) ? .identity_front : .identity_review)))
        let list = boxedList()
        for entry in fields { gtk_list_box_append(list.opaque, entry) }
        append(body, list)
        if let cert = certificate {
            append(body, centered(cert.holder))
            append(footer, button(L10n.text(.identity_read), classes: ["suggested-action"]) { [weak self] in
                self?.read(cert: cert)
            })
        } else {
            if requestedID != nil && !available.isEmpty { message(.identity_mismatch) }
            else { append(body, centered(controller.status.title + "\n" + controller.status.subtitle)) }
        }
    }

    /// Registering a phone card only records its public identifier. Requesting
    /// the portrait is a separate explicit action, approved on the phone.
    private func phoneActions(_ selected: PhoneCardSelection) {
        let id = selected.certificate.sha1Hex
        let adding = requestedID == nil
        let register = adding && !directory.index.cards.contains { $0.id == id }
        if adding {
            append(body, centered(L10n.text(register ? .card_phone_add_hint : .card_phone_registered)))
        }
        let refresh = !adding && boundPhone == nil && directory.hasSaved(for: id)
        let action: CardIdentityOverlay.Action? = refresh ? (selected.supportsImport ? .importPhone : nil) : selected.action
        if let action {
            if action == .importPhone {
                append(body, centered(L10n.text(.phone_preview_hint)))
                append(body, centered(L10n.text(.phone_preview_privacy)))
            }
            let details = button(action.fullTitle, classes: register ? [] : ["suggested-action"]) { [weak self] in
                self?.openPhone(selected, refresh: refresh)
            }
            setSensitive(details, selected.canOpen(controller))
            append(footer, details)
        } else {
            append(body, centered(L10n.text(.card_phone_no_import)))
        }
        if register {
            let add = button(L10n.text(.linux_cards_add), classes: ["suggested-action"]) { [weak self] in
                guard let self, self.current, selected.canOpen(self.controller) else { return }
                guard self.directory.register(id) else { return self.message(.card_phone_failed) }
                adw_dialog_close(self.dialog)
            }
            setSensitive(add, selected.canOpen(controller))
            append(footer, add)
        }
    }

    private func entries() -> [Widget] {
        let generation = fieldGeneration
        return [L10n.Key.identity_number, .identity_birth, .identity_expiry].enumerated().map { index, key in
            let field = adw_entry_row_new()!
            let suffix = index == 0 ? "" : " · " + L10n.text(.linux_cards_date)
            adw_preferences_row_set_title(field.cast(), "\(index + 1)  " + L10n.text(key) + suffix)
            gtk_editable_set_text(field.opaque, form[index])
            onSignal(field, "changed") { [weak self] in
                guard let self, self.current, self.fieldGeneration == generation else { return }
                self.form[index] = String(cString: gtk_editable_get_text(field.opaque))
            }
            return field
        }
    }

    private func diagram(_ fields: [Widget]) -> Widget {
        let card = vbox(spacing: 5, classes: ["card"])
        let content = vbox(spacing: 4)
        margins(content, 12)
        append(content, label(L10n.text(.identity_example), classes: ["caption", "dim-label"], xalign: 0.5))
        func marker(_ index: Int, _ example: String) -> Widget {
            button("\(index + 1)   \(example)", classes: ["flat", "accent", "caption"]) {
                gtk_widget_grab_focus(fields[index])
            }
        }
        let left = vbox(spacing: 2, [marker(0, "AA0000000"), marker(2, "10 08 2034")])
        let chip = gtk_drawing_area_new()!
        gtk_widget_set_size_request(chip, 26, 20)
        gtk_widget_set_halign(chip, GTK_ALIGN_CENTER)
        setDrawFunc(chip) { cr, _, _ in
            CardArt.drawChip(cr, x: 1, y: 1, width: 24, height: 18)
        }
        let right = vbox(spacing: 2, [marker(1, "02 01 1990"), chip])
        append(content, hbox(spacing: 8, [image("avatar-default-symbolic", size: 48, classes: ["dim-label"]), left, right]))
        append(card, content)
        gtk_widget_set_halign(card, GTK_ALIGN_CENTER)
        return card
    }

    private func read(cert: IdentityCards.Certificate) {
        guard current, reading, !controller.isDemo, !controller.isSigning, !controller.bridgeSigning,
              cert.der == certificate?.der else { return message(phone ? .phone_preview_mismatch : .identity_mismatch) }
        let directory = self.directory
        let activePhone = phone
        let session = controller.identitySession
        let service = controller.service
        let reader = slot?.reader ?? ""
        let source: IdentityCards.Source
        if activePhone, let session { source = .phone(session) }
        else if !activePhone, let slot { source = .reader(slot.key) }
        else { return message(activePhone ? .phone_error_connection : .identity_mismatch) }
        let number = form[0].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let birth = CardDates.mrz(form[1], birth: true) ?? ""
        let expiry = CardDates.mrz(form[2], birth: false) ?? ""
        guard activePhone || TravelDocumentReader.validInput(documentNumber: number, birthDate: birth, expiryDate: expiry) else {
            return message(.identity_invalid)
        }
        guard directory.begin() else { return message(.identity_failed) }
        loading(activePhone ? .phone_preview_wait : .identity_reading)
        task = Task.detached { [weak self] in
            let result: Result<IdentityDocument, Error>
            do {
                let document: IdentityDocument
                if activePhone {
                    guard let session else { throw PhoneSignerFailure(.connectionLost) }
                    let bytes = try await session.requestPreview(certificateDER: cert.der)
                    document = try IdentityDocument(savedPreview: bytes, certificateDER: cert.der)
                    guard document.matchesSigningCertificate(cert.der) else { throw TravelDocumentReader.Failure.wrongCard }
                } else {
                    document = try service.readIdentityDocument(reader: reader, expectedCertificateDER: cert.der,
                        documentNumber: number, birthDate: birth, expiryDate: expiry)
                }
                result = .success(document)
            } catch { result = .failure(error) }
            onMain { [weak self] in
                directory.finish()
                guard let self, self.current else { return }
                self.task = nil
                guard self.certificate?.der == cert.der,
                      source.matches(cert, cards: self.controller.cards, phone: self.controller.identitySession) else {
                    self.start()
                    if !activePhone { return self.message(.identity_mismatch) }
                    return self.message(self.controller.identitySession == nil ? .phone_error_connection : .phone_preview_mismatch)
                }
                switch result {
                case .success(let document):
                    self.form = ["", "", ""]
                    let copy = IdentityCards.Preview(document: document, certificate: cert, source: source)
                    if activePhone {
                        guard session?.supportsPreview == true else { return self.invalidate() }
                        self.directory.revealShared(copy)
                    }
                    self.show(copy, saved: false)
                case .failure(let error):
                    self.start()
                    self.message(UserFacingError.identityRead(error, phone: activePhone))
                }
            }
        }
    }

    private func show(_ copy: IdentityCards.Preview, saved: Bool) {
        reading = false
        unsaved = !saved
        preview = copy
        reset()
        adw_dialog_set_title(dialog, L10n.text(.identity_details))
        let document = copy.document
        if let texture = identityTexture(document.portrait) {
            let picture = gtk_image_new_from_paintable(texture)!
            g_object_unref(texture.raw)
            gtk_image_set_pixel_size(picture.opaque, 132)
            gtk_widget_set_halign(picture, GTK_ALIGN_CENTER)
            append(body, picture)
        } else { append(body, centered(L10n.text(.identity_photo_unavailable))) }
        if !controller.isDemo || !DemoMode.screenshotCapture {
            let source: L10n.Key = controller.isDemo ? .demo_card_source :
                (saved ? .identity_preview_source : phone ? .phone_preview_source : .identity_chip)
            append(body, centered(L10n.text(source)))
        }
        // A regular approved phone preview can be used without also agreeing
        // to keep a local copy. Add card remains a review-only step until Save.
        let usable = saved || (phone && requestedID != nil && !controller.isDemo)
        if usable {
            let export = button(L10n.text(.identity_export)) { [weak self] in self?.exportPhoto() }
            setSensitive(export, !controller.isDemo)
            gtk_widget_set_halign(export, GTK_ALIGN_CENTER)
            append(body, export)
        }
        let list = boxedList()
        func field(_ key: L10n.Key, _ value: String?) {
            guard let value, !value.isEmpty, value != "<" else { return }
            let title = L10n.text(key)
            let heading = label(title, classes: ["dim-label"], wrap: true)
            gtk_widget_set_size_request(heading, 128, -1)
            let text = label(value, xalign: 1, wrap: true, selectable: usable)
            gtk_label_set_justify(text.opaque, GTK_JUSTIFY_RIGHT)
            gtk_label_set_wrap_mode(text.opaque, PANGO_WRAP_WORD_CHAR)
            gtk_widget_set_hexpand(text, 1)
            let row = hbox(spacing: 8, [heading, text])
            margins(row, 8)
            if usable {
                let action = iconButton("edit-copy-symbolic", tooltip: localized(.identity_copy_value, title)) { [weak self] in
                    guard let self, self.current, let preview = self.preview, self.valid(preview) else { return }
                    copyToClipboard(value)
                }
                append(row, action)
            }
            gtk_list_box_append(list.opaque, row)
        }
        field(.identity_name, document.fullName ?? document.surname + " " + document.givenNames)
        field(.identity_number, document.documentNumber)
        field(document.issuingState == "ROU" ? .ro_cnp : .identity_personal, document.personalNumber)
        field(.identity_birth, CardDates.display(document.fullBirthDate ?? document.birthDate, birth: true))
        field(.identity_expiry, CardDates.display(document.expiryDate, birth: false))
        field(.identity_sex, document.sex)
        field(.identity_nationality, document.nationality)
        field(.identity_state, document.issuingState)
        field(.identity_place, document.birthPlace)
        field(.identity_address, document.address)
        field(.identity_certificate, copy.certificate.notAfter.map(Format.cardDate))
        append(body, list)
        if saved {
            if !phone, !controller.isDemo, let slot = controller.cards.first(where: { $0.certificate?.der == copy.certificate.der }), !slot.hasStoredPIN {
                append(footer, button(L10n.text(.linux_cards_set_pin)) { [weak self] in
                    self?.controller.savePINForCard(slot)
                })
            }
            append(footer, button(L10n.text(.identity_lock_now)) { [weak self] in self?.directory.lock() })
        } else {
            // A pending save is outside the wallet's cache, but still private.
            if !phone, directory.index.minutes > 0 {
                let draft = fieldGeneration
                after(milliseconds: UInt32(min(60, directory.index.minutes)) * 60_000) { [weak self] in
                    guard let self, self.current, self.unsaved, self.fieldGeneration == draft else { return }
                    self.invalidate()
                }
            }
            if !controller.isDemo { append(body, centered(L10n.text(phone ? .phone_preview_privacy : .linux_cards_privacy))) }
            if phone {
                append(footer, button(L10n.text(.identity_lock_now)) { [weak self] in self?.directory.lock() })
            }
            append(footer, button(L10n.text(.linux_cards_save), classes: ["suggested-action"]) { [weak self] in
                guard let self, self.current, let copy = self.preview, self.valid(copy) else { return }
                setSensitive(self.footer, false)
                self.directory.save(copy) { [weak self] success in
                    guard let self, self.current, self.valid(copy) else { return }
                    setSensitive(self.footer, true)
                    guard success else { return self.message(.linux_cards_error) }
                    self.directory.reveal(copy)
                    self.show(copy, saved: true)
                    self.controller.toast?(L10n.text(.linux_cards_saved))
                }
            })
        }
    }

    private func exportPhoto() {
        guard current, !controller.isDemo, let portrait = preview?.document.portrait else { return }
        let suffix = portrait.starts(with: [0xff, 0xd8]) ? ".jpg" :
            portrait.starts(with: [0xff, 0x4f]) ? ".j2k" : ".jp2"
        chooseSaveLocation(parent: parent.cast(), title: L10n.text(.identity_export_title),
                           name: L10n.text(.identity_photo_filename) + suffix) { [weak self] path in
            guard let self, self.current, let path, let copy = self.preview, self.valid(copy) else { return }
            do {
                try copy.document.portrait.write(to: URL(fileURLWithPath: path), options: .atomic)
                self.controller.toast?(L10n.text(.identity_exported))
            } catch { self.message(.identity_export_error) }
        }
    }
}
