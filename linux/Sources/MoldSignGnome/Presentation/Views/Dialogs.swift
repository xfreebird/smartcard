import CAdwaita
import Foundation
import MoldSignKit

// AdwAlertDialog-based sheets (docs/10 §4.3): PIN, browser consent, stored-PIN confirmation.
// Each completion runs exactly once, on the main thread.

private func alert(heading: String, body: String?) -> UnsafeMutablePointer<AdwDialog> {
    let dialog = adw_alert_dialog_new(heading, nil)!
    if let body { adw_alert_dialog_set_body(dialog.cast(), body) }
    return dialog
}

private func addResponse(_ dialog: UnsafeMutablePointer<AdwDialog>, _ id: String, _ label: String,
                         _ appearance: AdwResponseAppearance = ADW_RESPONSE_DEFAULT) {
    adw_alert_dialog_add_response(dialog.cast(), id, label)
    adw_alert_dialog_set_response_appearance(dialog.cast(), id, appearance)
}

/// Calls `handler` with the response id once (button, Escape → close response).
private func onResponse(_ dialog: UnsafeMutablePointer<AdwDialog>, ifUnanswered: (() -> Void)? = nil,
                        _ handler: @escaping (String) -> Void) {
    var done = false
    onSignal(dialog, "response") { response in
        guard !done else { return }
        done = true
        handler(response.map { String(cString: $0.assumingMemoryBound(to: CChar.self)) } ?? "")
    }
    if let ifUnanswered {
        // On libadwaita 1.5, closing the standalone host window can destroy
        // the prompt without a response. Deny without touching its disposed fields.
        onSignal(dialog, "destroy") {
            guard !done else { return }
            done = true
            ifUnanswered()
        }
    }
}

/// An external browser request arrives without a desktop activation token. Wayland can
/// leave the main window behind the browser, along with any sheet embedded in it.
/// Give a background request its own modal window so the compositor can focus it.
private func presentSigningPrompt(_ dialog: UnsafeMutablePointer<AdwDialog>, parent: Widget, fromBrowser: Bool) {
    // GTK can keep the last window active after it is hidden. A sheet embedded
    // there would never be visible, receive focus or finish its opening animation.
    guard fromBrowser, let root = gtk_widget_get_root(parent),
          gtk_widget_get_mapped(root.widget) == 0 || gtk_window_is_active(root.cast()) == 0 else {
        adw_dialog_present(dialog, parent)
        return
    }
    adw_dialog_present(dialog, nil)
    guard let prompt = gtk_widget_get_root(dialog.widget)?.cast(GtkWindow.self) else { return }
    gtk_window_set_transient_for(prompt, root.cast())
    gtk_window_set_destroy_with_parent(prompt, 1)
    gtk_window_set_modal(prompt, 1)
    gtk_window_set_application(prompt, gtk_window_get_application(root.cast()))
    let heading = adw_alert_dialog_get_heading(dialog.cast()).map { String(cString: $0) } ?? "eSemnBun"
    SigningPromptAttention.watch(prompt, title: heading)
}

// MARK: - CEI images

/// A Romanian card's photo and handwritten signature. With the card in a reader they are read with the number
/// printed on it (CAN), never a PIN, one attempt for one press. A card may keep them for the contactless
/// channel and refuse through the reader: the dialog then says that they are read with a phone, and does not
/// offer the read again while it is open. A copy this computer keeps is opened and deleted here too.
func presentRomanianImages(parent: UnsafeMutablePointer<GtkWindow>, controller: AppController, account: String? = nil) {
    let dialog = adw_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.ro_images_title))
    adw_dialog_set_content_width(dialog, 420)
    adw_dialog_set_content_height(dialog, 640)
    let toolbar = adw_toolbar_view_new()!
    adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)
    let body = vbox(spacing: 10)
    margins(body, 18)
    adw_toolbar_view_set_content(toolbar.opaque, scrolledPage(body))
    adw_dialog_set_child(dialog, toolbar)
    var closed = false
    var transfer: Task<Void, Never>?
    let directory = controller.identityCards
    let id = account ?? controller.signingCertificate?.sha1Hex
    var visible = false
    var entering = false
    let observer = controller.observe {
        if visible && directory.ceiImages == nil && !closed { adw_dialog_close(dialog) }
    }
    onSignal(dialog, "closed") {
        closed = true
        transfer?.cancel()
        controller.unobserve(observer)
    }

    func show(_ images: RomanianCEIImages) {
        guard !closed else { return }
        visible = true
        entering = false
        clearBox(body)
        func saveButton(_ part: RomanianCEIImages.Part) {
            let saved: L10n.Key = part == .signature ? .ro_ink_saved : .ro_photo_saved
            let action: L10n.Key = part == .signature ? .ro_save_ink : .ro_save_photo
            let id = images.certificate.sha1Hex
            if directory.hasCei(id, part) {
                append(body, label(L10n.text(saved), classes: ["dim-label"], wrap: true))
                return
            }
            append(body, button(L10n.text(action)) {
                directory.saveCei(part) { success in
                    guard !closed else { return }
                    if success { show(images) }
                    else { append(body, label(L10n.text(.ro_saved_error), classes: ["error"], wrap: true)) }
                }
            })
        }
        func picture(_ bytes: Data, _ title: L10n.Key) -> Widget? {
            guard let texture = identityTexture(bytes) else { return nil }
            let image = gtk_image_new_from_paintable(texture)!
            g_object_unref(texture.raw)
            gtk_image_set_pixel_size(image.opaque, title == .ro_portrait ? 128 : 108)
            setAccessibleLabel(image, L10n.text(title))
            return image
        }
        append(body, label(images.holder, classes: ["heading"], xalign: 0.5, wrap: true))
        if images.document != nil {
            append(body, picture(images.portrait, .ro_portrait) ?? label(L10n.text(.identity_photo_unavailable)))
        }
        defer {
            if images.document != nil { saveButton(.details) }
        }
        append(body, label(L10n.text(.ro_handwriting), classes: ["heading"], xalign: 0.5))
        guard let bytes = images.handwriting else {
            append(body, label(L10n.text(.ro_no_handwriting), wrap: true))
            return
        }
        guard let image = picture(bytes, .ro_handwriting) else {
            append(body, label(L10n.text(.ro_images_failed), wrap: true))
            return
        }
        append(body, image)
        if !directory.hasCei(images.certificate.sha1Hex, .signature) {
            append(body, label(L10n.text(.ro_private), classes: ["dim-label"], wrap: true))
        }
        saveButton(.signature)
    }

    /// The certificate of this card while it is in a reader: a saved copy must be of exactly that card.
    func connected(_ id: String) -> Data? {
        if controller.usesPhone, let card = PhoneCardSelection(controller)?.certificate, card.sha1Hex == id {
            return card.der
        }
        return controller.cards.compactMap(\.certificate).first { !$0.isUSBToken && $0.sha1Hex == id }?.der
    }

    if let id, let current = directory.ceiImages, current.certificate.sha1Hex == id {
        show(current)
        adw_dialog_present(dialog, parent.widget)
        return
    }
    let saved = id.map { directory.hasCeiCopies($0) } == true
    if let id, saved {
        append(body, button(L10n.text(.ro_unlock), classes: ["suggested-action"]) {
            directory.unlockCei(id, expected: connected(id)) { images in
                guard !closed else { return }
                if let images { show(images) }
                else { append(body, label(L10n.text(.ro_saved_error), classes: ["error"], wrap: true)) }
            }
        })
        for part in RomanianCEIImages.Part.allCases where directory.hasCei(id, part) {
            let title = L10n.text(part == .signature ? .ro_delete_ink : .ro_delete_photo)
            append(body, button(title) {
                let confirm = alert(heading: title, body: nil)
                addResponse(confirm, "cancel", L10n.text(.ui_cancel))
                addResponse(confirm, "delete", title, ADW_RESPONSE_DESTRUCTIVE)
                onResponse(confirm) { choice in
                    guard choice == "delete" else { return }
                    directory.deleteCei(id, part: part) { _ in if !closed { adw_dialog_close(dialog) } }
                }
                adw_dialog_present(confirm, parent.widget)
            })
        }
        if account != nil {
            directory.unlockCei(id, expected: connected(id)) { images in
                guard !closed else { return }
                if let images { show(images) }
            }
        }
    }
    if controller.usesPhone, let selected = PhoneCardSelection(controller),
       selected.certificate.country == .romania, selected.certificate.sha1Hex == id, selected.supportsImport {
        append(body, label(L10n.text(.ro_phone_images), classes: ["dim-label"], wrap: true))
        append(body, button(L10n.text(.ro_read_images), classes: ["suggested-action"]) {
            guard !closed, selected.canOpen(controller), directory.begin() else { return }
            clearBox(body)
            append(body, label(L10n.text(.phone_preview_wait), wrap: true))
            let session = selected.session, cert = selected.certificate
            transfer = Task.detached {
                let images: RomanianCEIImages?
                do {
                    let bytes = try await session.requestPreview(certificateDER: cert.der)
                    try Task.checkCancellation()
                    images = try RomanianCEIImages.fromPhone(bytes, certificateDER: cert.der)
                } catch { images = nil }
                onMain {
                    directory.finish()
                    guard !closed else { return }
                    guard let images, controller.usesPhone, controller.identitySession === session,
                          session.certificate == cert.der else {
                        clearBox(body)
                        append(body, label(L10n.text(.ro_images_failed), classes: ["error"], wrap: true))
                        return
                    }
                    _ = directory.register(cert.sha1Hex, romanian: true)
                    directory.revealCei(images, phone: session)
                    show(images)
                }
            }
        })
        adw_dialog_present(dialog, parent.widget)
        return
    }
    // Reading needs this card in a reader. Away, a saved copy can still be opened above.
    guard let id, controller.canReadRomanianImages(id) else {
        if !saved { append(body, label(L10n.text(.linux_wallet_insert), classes: ["dim-label"], wrap: true)) }
        adw_dialog_present(dialog, parent.widget)
        return
    }
    entering = true
    let entry = gtk_entry_new()!
    setAccessibleLabel(entry, L10n.text(.ro_can))
    gtk_entry_set_placeholder_text(entry.cast(), L10n.text(.ro_can))
    gtk_entry_set_input_purpose(entry.cast(), GTK_INPUT_PURPOSE_DIGITS)
    let read = button(L10n.text(.ro_read_images), classes: ["suggested-action"]) {
        let can = String(cString: gtk_editable_get_text(entry.opaque))
        gtk_editable_set_text(entry.opaque, "")
        entering = false
        // The form goes with the press: one attempt, and whatever the card answers takes its place.
        clearBox(body)
        let spinner = gtk_spinner_new()!
        gtk_spinner_start(spinner.opaque)
        append(body, spinner)
        controller.readRomanianImages(can: can, account: id) { outcome in
            guard !closed else { return }
            clearBox(body)
            switch outcome {
            case .images(let images):
                show(images)
            case .contactlessOnly:
                // The card keeps them for a phone. That says nothing about the number, so no word about a
                // wrong one, and the form does not come back while this dialog is open.
                let page = adw_status_page_new()!
                adw_status_page_set_icon_name(page.opaque, "phone-symbolic")
                adw_status_page_set_description(page.opaque, escapeMarkup(L10n.text(.ro_images_nfc_only)))
                append(body, page)
            case .failed:
                append(body, label(L10n.text(.ro_images_failed), classes: ["error"], wrap: true))
            }
        }
    }
    setSensitive(read, false)
    onSignal(entry, "changed") {
        setSensitive(read, RomanianCEIProfile.acceptsCAN(String(cString: gtk_editable_get_text(entry.opaque))))
    }
    if let holder = controller.signingCertificate, holder.sha1Hex == id {
        append(body, label(holder.holder, classes: ["heading"], xalign: 0.5, wrap: true))
    }
    append(body, label(L10n.text(.ro_images_hint), wrap: true))
    let review = label(L10n.text(.ro_can_compare), classes: ["dim-label"], wrap: true)
    gtk_widget_set_visible(review, 0)
    func scan(camera: Bool) {
        scanAccessNumber(parent: parent.widget, camera: camera) { number in
            guard !closed, entering else { return }
            gtk_editable_set_text(entry.opaque, number)
            gtk_widget_set_visible(review, 1)
        }
    }
    let camera = button(L10n.text(.ro_can_scan)) { scan(camera: true) }
    setSensitive(camera, identityCameraAvailable)
    let photo = button(L10n.text(.linux_scan_file)) { scan(camera: false) }
    let sources = hbox(spacing: 8, [camera, photo])
    gtk_box_set_homogeneous(sources.cast(), 1)
    append(body, entry)
    append(body, sources)
    append(body, review)
    append(body, read)
    adw_dialog_present(dialog, parent.widget)
}

// MARK: - PIN

func presentPINDialog(parent: Widget, request: PinRequest, completion: @escaping (PinEntry?) -> Void) {
    let token: (family: TokenFamily, role: L10n.Key, format: L10n.Key, description: L10n.Key)?
    switch request.tokenPIN {
    case .ePass2003: token = (.ePass2003, .token_pin_role_user, .token_pin_format_characters_4_16, .token_epass_pin_description)
    case .safeNetUser: token = (.idPrime, .token_pin_role_user, .token_pin_format_digits_4_16, .token_safenet_pin_description)
    case .safeNetSignature: token = (.idPrime, .token_pin_role_signature, .token_pin_format_digits_4_16, .token_safenet_signature_pin_description)
    case .safeNetMPass: token = (.idPrime, .token_mpass_sac_pin_label, .token_pin_format_digits_4_16, .token_mpass_sac_pin_hint)
    case .safeNetClient: token = (.safeNetJava, .token_safenet_client_pin_label, .token_pin_format_characters_4_64, .token_safenet_client_pin_description)
    case .cryptoMateClient: token = (.cryptoMate64, .token_pin_role_user, .token_pin_format_characters_4_64, .token_cryptomate_client_pin_description)
    case nil: token = nil
    }
    let heading = request.replacing ? L10n.text(.saved_pin_change) : request.tokenPIN == .safeNetMPass ? L10n.text(.token_mpass_pin_title) :
        token.map { $0.family.signingDeviceName }
            ?? L10n.text(request.saveOnly ? .linux_cards_set_pin : .ui_pin)
    var body = [request.purpose]
    if !request.holder.isEmpty && !request.purpose.components(separatedBy: "\n").contains(request.holder) {
        body.append(request.holder)
    }
    let dialog = alert(heading: heading, body: nil)
    addResponse(dialog, "cancel", L10n.text(.ui_cancel))
    addResponse(dialog, "sign", L10n.text(request.saveOnly ? .browser_bookmark_save : .ui_sign), ADW_RESPONSE_SUGGESTED)
    adw_alert_dialog_set_default_response(dialog.cast(), "sign")
    adw_alert_dialog_set_close_response(dialog.cast(), "cancel")
    adw_alert_dialog_set_response_enabled(dialog.cast(), "sign", 0)

    let content = vbox(spacing: 12)
    gtk_widget_set_margin_top(content, 12)
    gtk_widget_set_margin_bottom(content, 12)
    // What the PIN belongs to comes first: the token's own picture, or a card.
    let art = token.map { tokenIllustration($0.family) } ?? image("auth-smartcard-symbolic", size: 40, classes: ["accent"])
    gtk_widget_set_halign(art, GTK_ALIGN_CENTER)
    append(content, art)
    let context = label(body.joined(separator: "\n"), classes: ["dim-label"], wrap: true)
    gtk_widget_set_name(context, "pin-context")
    append(content, context)
    if token != nil, let fingerprint = request.certificateFingerprint, !fingerprint.isEmpty {
        append(content, vbox(spacing: 2, [label(L10n.text(.cert_label_sha_256_fingerprint), classes: ["dim-label", "caption"]),
                                          fingerprintLabel(fingerprint)]))
    }
    let field = vbox(spacing: 6)
    // A Romanian card signs with its signing PIN: six digits as issued, 6 to 12 characters with letters and
    // signs once the holder changed it. The sheet is otherwise the Moldovan card's.
    let romanian = token == nil && request.country == .romania
    let role = romanian ? L10n.Key.ro_signing_pin : token?.role ?? .ui_qscd_pin
    let formatKey = romanian ? L10n.Key.ro_pin_hint : token?.format ?? .ui_48_digits
    let roleLabel = label(L10n.text(role), classes: ["heading"], wrap: true)
    gtk_widget_set_name(roleLabel, "pin-role-label")
    append(field, roleLabel)
    let entry = gtk_password_entry_new()!
    if token == nil { addClasses(entry, ["pin-entry"]) }
    gtk_editable_set_alignment(entry.opaque, 0)
    gtk_editable_set_max_width_chars(entry.opaque, token != nil ? 20 : 12)
    gtk_widget_set_size_request(entry, 320, 52)
    gtk_widget_set_hexpand(entry, 1)
    gtk_widget_set_halign(entry, GTK_ALIGN_FILL)
    setProperty(entry, "activates-default", bool: true)   // Enter = "Semnează" (when enabled)
    setProperty(entry, "show-peek-icon", bool: true)
    setProperty(entry, "placeholder-text", string: L10n.text(romanian ? .ro_digits : formatKey))
    setAccessibleLabel(entry, L10n.text(role) + ". " + L10n.text(formatKey))
    append(field, entry)
    let format = label(L10n.text(formatKey), classes: ["dim-label", "caption"], wrap: true)
    gtk_widget_set_name(format, "pin-format")
    append(field, format)
    append(content, field)
    // A PIN that replaces the saved one is typed twice: a slip here would cost an attempt later.
    let repeated = request.replacing ? gtk_password_entry_new() : nil
    let mismatch = label(L10n.text(.pin_change_mismatch), classes: ["warning", "caption"], wrap: true)
    if let repeated {
        let title = L10n.text(.token_change_repeat)
        if token == nil { addClasses(repeated, ["pin-entry"]) }
        gtk_editable_set_max_width_chars(repeated.opaque, token != nil ? 20 : 12)
        gtk_widget_set_size_request(repeated, 320, 52)
        setProperty(repeated, "activates-default", bool: true)
        setProperty(repeated, "show-peek-icon", bool: true)
        setAccessibleLabel(repeated, title)
        setVisible(mismatch, false)
        append(content, vbox(spacing: 6, [label(title, classes: ["heading"], wrap: true), repeated, mismatch]))
    }
    if let problem = request.saveProblem {
        append(content, label(problem, classes: ["error"], wrap: true))
    }

    if let left = request.attemptsLeft {
        let line = hbox(spacing: 6, [image("dialog-warning-symbolic"), label(localized(.ui_attempts_remaining_value, String(left)))])
        gtk_widget_set_halign(line, GTK_ALIGN_START)
        addClasses(line, [left <= 2 ? "warning" : "dim-label"])
        append(content, line)
    }

    var rememberRow: Widget?
    if let token, !request.replacing {
        append(content, label(L10n.text(token.description), classes: ["dim-label", "caption"], wrap: true))
    }
    if request.canRemember {
        let list = boxedList()
        let row = adw_switch_row_new()!
        adw_preferences_row_set_title(row.cast(), L10n.text(.ui_remember_pin))
        adw_action_row_set_subtitle(row.cast(), L10n.text(token == nil ? .ui_in_gnome_keyring_only_for_this_card : .token_remember_detail))
        setSensitive(row, request.vaultProblem == nil)
        gtk_list_box_append(list.opaque, row)
        append(content, list)
        rememberRow = row
    }
    if let problem = request.vaultProblem {
        append(content, label(localized(.ui_pin_cannot_be_saved_value, problem), classes: ["dim-label", "caption"], wrap: true))
    }
    adw_alert_dialog_set_extra_child(dialog.cast(), content)

    // Keep the token password exact. Reject an unsupported character or length without rewriting it. The same
    // for a Romanian card's signing PIN, which may hold letters and signs: a PIN changed on its way to the card
    // would cost an attempt. Only a Moldovan card's PIN is digits, so only there other keys are dropped.
    let exact = token != nil || romanian
    var filtering = false
    func typed(_ field: Widget) -> String { String(cString: gtk_editable_get_text(field.opaque)) }
    func agrees(_ pin: String) -> Bool { repeated.map { typed($0) == pin } ?? true }
    for field in [entry, repeated].compactMap({ $0 }) {
        onSignal(field, "changed") {
            guard !filtering else { return }
            let text = typed(field)
            let candidate = exact ? text : String(text.filter(\.isASCII).filter(\.isNumber).prefix(8))
            if candidate != text {
                filtering = true
                gtk_editable_set_text(field.opaque, candidate)
                gtk_editable_set_position(field.opaque, -1)
                filtering = false
            }
            let pin = typed(entry)
            if let repeated {
                let again = typed(repeated)
                setVisible(mismatch, !again.isEmpty && again != pin && again.count >= pin.count)
            }
            adw_alert_dialog_set_response_enabled(dialog.cast(), "sign", request.accepts(pin) && agrees(pin) ? 1 : 0)
        }
    }

    var answered = false
    onResponse(dialog, ifUnanswered: { answered = true; completion(nil) }) { response in
        answered = true
        let pin = typed(entry)
        let matches = agrees(pin)
        gtk_editable_set_text(entry.opaque, "")
        if let repeated { gtk_editable_set_text(repeated.opaque, "") }
        guard response == "sign", request.accepts(pin), matches else { return completion(nil) }
        let remember = request.vaultProblem == nil && (rememberRow.map { adw_switch_row_get_active($0.opaque) != 0 } ?? false)
        completion(PinEntry(pin: pin, remember: remember))
    }
    adw_dialog_set_focus(dialog, entry)
    presentSigningPrompt(dialog, parent: parent, fromBrowser: request.fromBrowser)
    request.presented? {
        guard !answered else { return }
        for field in [entry, repeated].compactMap({ $0 }) { gtk_editable_set_text(field.opaque, "") }
        adw_dialog_force_close(dialog)
        // libadwaita 1.5 ignores a close until the dialog has opened.
        if !answered { onFrame(dialog.widget) { if !answered { adw_dialog_force_close(dialog) } } }
    }
}

/// The whole SHA-256 of a certificate, to compare and to copy.
func fingerprintLabel(_ hex: String) -> Widget {
    let value = label(Format.fingerprint(hex), classes: ["caption", "monospace"], wrap: true, selectable: true)
    gtk_widget_set_name(value, "certificate-fingerprint")
    gtk_label_set_max_width_chars(value.opaque, 36)
    // It would take the focus from the PIN field, and then select all of itself.
    gtk_widget_set_focusable(value, 0)
    return value
}

// MARK: - Consent (ConsentSheet, SEC-02)

func presentConsentDialog(parent: Widget, consent: ConsentRequest, completion: @escaping (ConsentAnswer) -> Void) {
    let request = consent.request
    let operation: String
    switch request.operation {
    case .signPDF: operation = L10n.text(.linux_sign_pdf_operation)
    case .signFile: operation = L10n.text(.ui_signing_files_on_this_computer)
    case .signData: operation = L10n.text(.ui_signing_data_sent_by_the_page)
    }
    let dialog = alert(heading: localized(.linux_consent_heading, consent.originHost), body: operation)
    addResponse(dialog, "deny", L10n.text(.ui_refuse))
    addResponse(dialog, "sign", L10n.text(.ui_sign), ADW_RESPONSE_SUGGESTED)
    adw_alert_dialog_set_default_response(dialog.cast(), consent.trustOrigin == nil ? "deny" : "sign")
    adw_alert_dialog_set_close_response(dialog.cast(), "deny")

    let list = boxedList()
    let format = signatureLabels(request.format ?? L10n.text(.ui_qualified_electronic_signature))
    for name in consent.documentNames {
        gtk_list_box_append(list.opaque, actionRow(title: name, subtitle: format, icon: "x-office-document-symbolic"))
    }
    if let digest = request.contentSHA256 {
        gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.cert_label_sha_256_fingerprint), subtitle: digest,
                                                  icon: "document-properties-symbolic", subtitleSelectable: true))
    }
    if let output = request.outputPath {
        gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.bridge_output_path), subtitle: output,
                                                  icon: "document-save-symbolic", subtitleSelectable: true))
    }
    let certificate: String
    if request.remoteCard { certificate = L10n.text(.phone_source_phone) }
    else if request.isCryptoMateClient { certificate = TokenFamily.cryptoMate64.displayName }
    else if request.isSafeNetClient { certificate = TokenFamily.safeNetJava.displayName }
    else if request.isIDPrime { certificate = TokenFamily.idPrime.signingDeviceName }
    else if request.isEPass2003 { certificate = TokenFamily.ePass2003.signingDeviceName }
    else { certificate = L10n.text(.ui_mdqsign_certificate) }
    let fingerprint = request.isUSBToken ? request.tokenCertificateDER.map { "SHA-256 " + Format.fingerprint($0.sha256().hexString) } : nil
    gtk_list_box_append(list.opaque, actionRow(title: consent.holder,
                                               subtitle: [certificate, fingerprint].compactMap { $0 }.joined(separator: "\n"),
                                               icon: "auth-smartcard-symbolic"))
    if request.isIDPrime {
        let role: L10n.Key = request.usesIDPrimeMPassProvider ? .token_mpass_sac_pin_label :
            request.usesSignaturePIN ? .token_safenet_signature_pin_hint : .token_safenet_pin_hint
        gtk_list_box_append(list.opaque, actionRow(title: L10n.text(role), icon: "dialog-password-symbolic"))
    }
    if request.usesIDPrimeMPassProvider {
        gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.token_mpass_sac_pin_source), icon: "dialog-password-symbolic"))
    } else if consent.usesPagePIN {
        gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.ui_pin_entered_on_the_page), icon: "dialog-password-symbolic"))
    } else if consent.hasStoredPIN {
        gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.ui_the_pin_is_saved_in_gnome_keyring), icon: "dialog-password-symbolic"))
    }
    var trustRow: Widget?
    if consent.trustOrigin != nil {
        let row = adw_switch_row_new()!
        adw_preferences_row_set_title(row.cast(), L10n.text(.ui_trust_this_site_for_10_minutes))
        gtk_list_box_append(list.opaque, row)
        trustRow = row
    }
    adw_alert_dialog_set_extra_child(dialog.cast(), list)

    onResponse(dialog, ifUnanswered: { completion(.deny) }) { response in
        guard response == "sign" else { return completion(.deny) }
        let trust = trustRow.map { adw_switch_row_get_active($0.opaque) != 0 } ?? false
        completion(trust ? .signAndTrust : .sign)
    }
    presentSigningPrompt(dialog, parent: parent, fromBrowser: true)
}

// MARK: - Confirmation (stored PIN: the consent step before a local signature)

func presentConfirmDialog(parent: Widget, heading: String, body: String, action: String, defaultApprove: Bool = true,
                          destructive: Bool = false, completion: @escaping (Bool) -> Void) {
    let dialog = alert(heading: heading, body: body)
    addResponse(dialog, "cancel", L10n.text(.ui_cancel))
    addResponse(dialog, "ok", action, destructive ? ADW_RESPONSE_DESTRUCTIVE : ADW_RESPONSE_SUGGESTED)
    adw_alert_dialog_set_default_response(dialog.cast(), defaultApprove ? "ok" : "cancel")
    adw_alert_dialog_set_close_response(dialog.cast(), "cancel")
    onResponse(dialog) { completion($0 == "ok") }
    adw_dialog_present(dialog, parent)
}

// MARK: - No timestamp without internet

/// Why a PDF signature needs internet, and what can be signed without it.
func presentOfflineHelp(parent: Widget) {
    let body = [L10n.text(.offline_help_why), L10n.text(.offline_help_how)].joined(separator: "\n\n")
    let dialog = alert(heading: L10n.text(.offline_help_title), body: body)
    gtk_widget_set_name(dialog.widget, "offline-help")
    addResponse(dialog, "close", L10n.text(.ui_close))
    adw_alert_dialog_set_close_response(dialog.cast(), "close")
    adw_dialog_present(dialog, parent)
}

// MARK: - Browsers cannot find the bridge by name (LNX-16)

/// What the banner's "How to fix it" opens: the cause (DNS Rebind Protection in the router) and the changes
/// that help. `say` shows a short message in the window after "Check again".
func presentBridgeNameHelp(parent: Widget, controller: AppController, say: @escaping (String) -> Void) {
    let body = [L10n.text(.bridge_name_explanation), L10n.text(.bridge_name_fix_router),
                L10n.text(.bridge_name_fix_hosts) + "\n" + BridgeNameCheck.hostsLine].joined(separator: "\n\n")
    let dialog = alert(heading: L10n.text(.bridge_name_blocked), body: body)
    gtk_widget_set_name(dialog.widget, "bridge-name-help")
    addResponse(dialog, "close", L10n.text(.ui_close))
    addResponse(dialog, "copy", L10n.text(.bridge_name_copy_line))
    addResponse(dialog, "check", L10n.text(.bridge_name_check_again), ADW_RESPONSE_SUGGESTED)
    adw_alert_dialog_set_default_response(dialog.cast(), "check")
    adw_alert_dialog_set_close_response(dialog.cast(), "close")
    onResponse(dialog) { response in
        switch response {
        case "copy": copyToClipboard(BridgeNameCheck.hostsLine)
        case "check":
            controller.checkBridgeName { blocked in
                say(L10n.text(blocked ? .bridge_name_blocked : .bridge_name_fixed))
            }
        default: break
        }
    }
    adw_dialog_present(dialog, parent)
}

// MARK: - Clear the activity list

func presentClearActivityDialog(parent: Widget, completion: @escaping (Bool) -> Void) {
    let dialog = alert(heading: L10n.text(.ui_clear_the_list), body: L10n.text(.ui_only_the_app_history_is_cleared_signed_documents_remain_on_disk))
    addResponse(dialog, "cancel", L10n.text(.ui_cancel))
    addResponse(dialog, "clear", L10n.text(.ui_clear_list), ADW_RESPONSE_DESTRUCTIVE)
    adw_alert_dialog_set_default_response(dialog.cast(), "cancel")
    adw_alert_dialog_set_close_response(dialog.cast(), "cancel")
    onResponse(dialog) { completion($0 == "clear") }
    adw_dialog_present(dialog, parent)
}

func presentDeleteSignedDocumentsDialog(parent: Widget, items: [ActivityItem], completion: @escaping (Bool) -> Void) {
    let title = L10n.text(items.count == 1 ? .saved_delete : .saved_delete_all)
    let name = items.count == 1 ? items[0].title + "\n\n" : ""
    let dialog = alert(heading: title, body: name + L10n.text(.saved_delete_warning))
    addResponse(dialog, "cancel", L10n.text(.ui_cancel))
    addResponse(dialog, "delete", L10n.text(.saved_delete), ADW_RESPONSE_DESTRUCTIVE)
    adw_alert_dialog_set_default_response(dialog.cast(), "cancel")
    adw_alert_dialog_set_close_response(dialog.cast(), "cancel")
    onResponse(dialog) { completion($0 == "delete") }
    adw_dialog_present(dialog, parent)
}

// MARK: - First-run onboarding (docs/10 §4.7)

/// Welcome plus the two availability choices (start at sign-in, show on card insertion). The switches
/// apply immediately, exactly like Preferences; any dismissal (Get started or Escape) completes it.
func presentOnboardingDialog(parent: Widget, controller: AppController, onClose: @escaping () -> Void) {
    let dialog = alert(heading: L10n.text(.onboarding_welcome_title), body: L10n.text(.onboarding_welcome_body))
    addResponse(dialog, "start", L10n.text(.onboarding_get_started), ADW_RESPONSE_SUGGESTED)
    adw_alert_dialog_set_default_response(dialog.cast(), "start")
    adw_alert_dialog_set_close_response(dialog.cast(), "start")

    let login = adw_switch_row_new()!
    adw_preferences_row_set_title(login.cast(), L10n.text(.ui_start_at_sign_in))
    adw_action_row_set_subtitle(login.cast(), L10n.text(.ui_start_in_the_background_to_detect_inserted_cards))
    adw_switch_row_set_active(login.opaque, controller.settings.launchAtLogin ? 1 : 0)
    var updating = false
    onSignal(login, "notify::active") { _ in
        guard !updating else { return }
        controller.setLaunchAtLogin(adw_switch_row_get_active(login.opaque) != 0)
    }

    let insertion = adw_switch_row_new()!
    adw_preferences_row_set_title(insertion.cast(), L10n.text(.ui_show_the_app_when_a_card_is_inserted))
    adw_action_row_set_subtitle(insertion.cast(), L10n.text(.ui_works_while_the_app_runs_in_the_background))
    adw_switch_row_set_active(insertion.opaque, controller.settings.showOnCardInsertion ? 1 : 0)
    onSignal(insertion, "notify::active") { _ in
        controller.setShowOnCardInsertion(adw_switch_row_get_active(insertion.opaque) != 0)
    }

    let list = boxedList()
    gtk_list_box_append(list.opaque, login)
    gtk_list_box_append(list.opaque, insertion)
    // Keep both choices visible above the response on smaller screens and larger text scales.
    let content = vbox(spacing: 0, [list])
    gtk_widget_set_margin_top(content, 6)
    gtk_widget_set_margin_bottom(content, 6)
    adw_alert_dialog_set_extra_child(dialog.cast(), content)

    let token = controller.observe {
        updating = true
        adw_switch_row_set_active(login.opaque, controller.settings.launchAtLogin ? 1 : 0)
        gtk_widget_set_sensitive(login, controller.configuringLoginStartup ? 0 : 1)
        updating = false
    }

    onResponse(dialog) { _ in
        controller.completeOnboarding()
    }
    onSignal(dialog, "closed") {
        controller.unobserve(token)
        onClose()
    }
    adw_dialog_present(dialog, parent)
}

// MARK: - Preferences (AdwPreferencesDialog)

func presentPreferences(parent: Widget, controller: AppController) {
    let dialog = adw_preferences_dialog_new()!
    // The app language may differ from the desktop locale used by libadwaita's default title.
    adw_dialog_set_title(dialog, L10n.text(.ui_preferences))
    adw_dialog_set_content_width(dialog, 640)
    adw_dialog_set_content_height(dialog, 720)
    let page = adw_preferences_page_new()!
    adw_preferences_page_set_title(page.cast(), L10n.text(.linux_general))
    adw_preferences_page_set_icon_name(page.cast(), "preferences-system-symbolic")

    let demoGroup = preferencesGroup(title: nil)
    let demo = adw_switch_row_new()!
    adw_preferences_row_set_title(demo.cast(), L10n.text(.linux_demo_mode))
    // The demo-data notice belongs to the preview window only; the real app describes the option.
    adw_action_row_set_subtitle(demo.cast(), L10n.text(controller.isDemo ? .ui_demo_data_no_real_card_pin_or_signatures : .linux_demo_mode_description))
    adw_switch_row_set_active(demo.opaque, controller.isDemo ? 1 : 0)
    gtk_widget_set_sensitive(demo, controller.isSigning || controller.bridgeSigning ? 0 : 1)
    var updatingDemo = false
    onSignal(demo, "notify::active") { _ in
        let enabled = adw_switch_row_get_active(demo.opaque) != 0
        // Resetting the switch below may notify again after `updatingDemo` is cleared: only a change of mode counts.
        guard !updatingDemo, enabled != controller.isDemo else { return }
        controller.requestDemoMode?(enabled)
        // The preview has its own window and cannot modify real settings or saved PINs.
        updatingDemo = true
        adw_switch_row_set_active(demo.opaque, controller.isDemo ? 1 : 0)
        updatingDemo = false
    }
    groupAdd(demoGroup, demo)
    if controller.isDemo && DemoMode.screenshotCapture { setVisible(demoGroup, false) }
    adw_preferences_page_add(page.cast(), demoGroup.cast())

    let signingGroup = preferencesGroup(title: L10n.text(.settings_signing))
    let source = comboRow(title: L10n.text(.phone_source_label),
                          labels: [L10n.text(.phone_source_reader), L10n.text(.phone_source_phone)],
                          selected: controller.usesPhone ? 1 : 0)
    groupAdd(signingGroup, source)
    setVisible(source, controller.offersPhone)
    setVisible(signingGroup, controller.offersPhone)
    adw_preferences_page_add(page.cast(), signingGroup.cast())

    let cardsGroup = preferencesGroup(title: L10n.text(.settings_card_reader))
    let cards = preferencesAction(title: L10n.text(.ui_card), icon: "auth-smartcard-symbolic") {
        presentCardSettings(parent: parent, controller: controller)
    }
    groupAdd(cardsGroup, cards)
    let tokenSettings = preferencesAction(title: L10n.text(.token_native_title),
                                         subtitle: L10n.text(.token_settings_detail), icon: "drive-removable-media-symbolic") {
        presentUSBTokenSettings(parent: parent, controller: controller)
    }
    groupAdd(cardsGroup, tokenSettings)
    groupAdd(cardsGroup, preferencesAction(title: L10n.text(.linux_saved_cards), icon: "folder-symbolic") {
        showSavedCards(parent: parent, controller: controller)
    })
    // PS-12: the demo has no phone (it never uses Bluetooth)
    if !controller.isDemo {
        groupAdd(cardsGroup, preferencesAction(title: L10n.text(.phone_settings_title), icon: "phone-symbolic") {
            presentPhoneSettings(parent: parent, controller: controller)
        })
    }
    adw_preferences_page_add(page.cast(), cardsGroup.cast())

    let stampSettings = StampSettings(parent: parent, controller: controller) { text in
        adw_preferences_dialog_add_toast(dialog.cast(), adw_toast_new(escapeMarkup(text)))
    }
    adw_preferences_page_add(page.cast(), stampSettings.group.cast())

    let bridge = preferencesGroup(title: L10n.text(.ui_browser_connection),
                                  description: L10n.text(.ui_allows_government_sites_e_g_msign_gov_md_to_request_signatures) +
                                               L10n.text(.ui_just_like_moldsign_desktop_each_request_requires_your_consent))
    let bridgeRow = adw_switch_row_new()!
    adw_preferences_row_set_title(bridgeRow.cast(), L10n.text(.ui_browser_connection))
    groupAdd(bridge, bridgeRow)
    let stamps = adw_switch_row_new()!
    adw_preferences_row_set_title(stamps.cast(), L10n.text(.stamp_browser))
    adw_action_row_set_subtitle(stamps.cast(), L10n.text(.stamp_batch_hint))
    groupAdd(stampSettings.group, stamps)
    let retry = button(L10n.text(.ui_restart), classes: ["flat"]) { controller.restartBridge() }
    gtk_widget_set_valign(retry, GTK_ALIGN_CENTER)
    adw_action_row_add_suffix(bridgeRow.cast(), retry)

    let legacy = adw_switch_row_new()!
    adw_preferences_row_set_title(legacy.cast(), L10n.text(.legacy_client_title))
    adw_action_row_set_subtitle(legacy.cast(), L10n.text(.legacy_client_description))
    let bridgeDetails = technicalDetailsDisclosure()
    adw_expander_row_add_row(bridgeDetails.cast(), legacy)

    let identityRow = actionRow(title: L10n.text(.ui_moldsign_https_identity),
        subtitle: L10n.text(.ui_the_bundled_identity_is_used_automatically_import_only_to_replace_it),
        icon: "network-server-symbolic")
    let importIdentity = button(L10n.text(.ui_import), classes: ["flat"]) {
        chooseBridgeIdentity(parent: parent, controller: controller)
    }
    gtk_widget_set_valign(importIdentity, GTK_ALIGN_CENTER)
    adw_action_row_add_suffix(identityRow.cast(), importIdentity)
    adw_expander_row_add_row(bridgeDetails.cast(), identityRow)
    groupAdd(bridge, bridgeDetails)

    let automation = preferencesGroup(title: L10n.text(.automation_title))
    let agents = preferencesAction(title: L10n.text(.automation_mcp_title), icon: "network-server-symbolic") {
        presentMCPSettings(parent: parent, controller: controller)
    }
    groupAdd(automation, agents)

    let background = preferencesGroup(title: L10n.text(.ui_background))
    let backgroundRow = adw_switch_row_new()!
    adw_preferences_row_set_title(backgroundRow.cast(), L10n.text(.ui_run_in_the_background))
    adw_action_row_set_subtitle(backgroundRow.cast(), L10n.text(.ui_the_browser_connection_remains_active_after_closing_the_window))
    groupAdd(background, backgroundRow)
    let login = adw_switch_row_new()!
    adw_preferences_row_set_title(login.cast(), L10n.text(.ui_start_at_sign_in))
    adw_action_row_set_subtitle(login.cast(), L10n.text(.ui_start_in_the_background_to_detect_inserted_cards))
    groupAdd(background, login)
    let launchWindow = adw_switch_row_new()!
    adw_preferences_row_set_title(launchWindow.cast(), L10n.text(.startup_show_main_window))
    groupAdd(background, launchWindow)

    let appearance = preferencesGroup(title: L10n.text(.ui_appearance))
    func choice(_ title: String, values: [String], labels: [String], current: String,
                changed: @escaping (String) -> Void) {
        let row = adw_combo_row_new()!
        adw_preferences_row_set_title(row.cast(), title)
        withCStringArray(labels) { strings in
            let model = gtk_string_list_new(strings)!
            adw_combo_row_set_model(row.cast(), model.opaque)
            g_object_unref(model.raw)
        }
        adw_combo_row_set_selected(row.cast(), UInt32(values.firstIndex(of: current) ?? 0))
        onSignal(row, "notify::selected") { _ in
            let index = Int(adw_combo_row_get_selected(row.cast()))
            if values.indices.contains(index) { changed(values[index]) }
        }
        groupAdd(appearance, row)
    }
    choice(L10n.text(.ui_theme), values: ["system", "light", "dark"], labels: [L10n.text(.ui_system), L10n.text(.ui_light), L10n.text(.ui_dark)],
           current: controller.settings.theme, changed: controller.setTheme)
    choice(L10n.text(.ui_language), values: ["system", "ro", "en", "ru"], labels: [L10n.text(.ui_system), L10n.text(.ui_romanian), "English", "Русский"],
           current: controller.settings.language, changed: controller.setLanguage)
    let insertion = adw_switch_row_new()!
    adw_preferences_row_set_title(insertion.cast(), L10n.text(.ui_show_the_app_when_a_card_is_inserted))
    adw_action_row_set_subtitle(insertion.cast(), L10n.text(.ui_works_while_the_app_runs_in_the_background))
    adw_switch_row_set_active(insertion.opaque, controller.settings.showOnCardInsertion ? 1 : 0)
    onSignal(insertion, "notify::active") { _ in
        controller.setShowOnCardInsertion(adw_switch_row_get_active(insertion.opaque) != 0)
    }
    groupAdd(background, insertion)

    adw_preferences_page_add(page.cast(), appearance.cast())
    adw_preferences_page_add(page.cast(), background.cast())
    adw_preferences_page_add(page.cast(), bridge.cast())
    adw_preferences_page_add(page.cast(), automation.cast())

    let diagnostics = diagnosticsGroup(parent: parent, controller: controller) { text in
        adw_preferences_dialog_add_toast(dialog.cast(), adw_toast_new(escapeMarkup(text)))
    }
    adw_preferences_page_add(page.cast(), diagnostics.group.cast())

    let about = preferencesGroup(title: nil)
    groupAdd(about, preferencesAction(title: L10n.text(.ui_about_esemnbun), icon: "help-about-symbolic") {
        presentAbout(parent: parent)
    })
    adw_preferences_page_add(page.cast(), about.cast())
    adw_preferences_dialog_add(dialog.cast(), page.cast())

    var updating = false
    let token = controller.observe {
        updating = true
        adw_combo_row_set_selected(source.cast(), controller.usesPhone ? 1 : 0)
        setSensitive(source, !controller.isSigning && !controller.bridgeSigning)
        adw_action_row_set_subtitle(cards.cast(), escapeMarkup(controller.status.title))
        adw_action_row_set_subtitle(agents.cast(), controller.mcp.status)
        gtk_widget_set_sensitive(agents, controller.isDemo ? 0 : 1)
        adw_switch_row_set_active(stamps.opaque, controller.settings.browserStampsEnabled ? 1 : 0)
        adw_switch_row_set_active(bridgeRow.opaque, controller.settings.bridgeEnabled ? 1 : 0)
        adw_switch_row_set_active(legacy.opaque, controller.settings.legacyDesktopClientEnabled ? 1 : 0)
        let nameBlocked = controller.bridgeState == .running && controller.bridgeNameBlocked
        adw_action_row_set_subtitle(bridgeRow.cast(), escapeMarkup(nameBlocked ? L10n.text(.bridge_name_blocked) : controller.bridgeState.description))
        setVisible(retry, controller.settings.bridgeEnabled && controller.bridgeState != .running)
        adw_switch_row_set_active(backgroundRow.opaque, controller.settings.runInBackground ? 1 : 0)
        adw_switch_row_set_active(login.opaque, controller.settings.launchAtLogin ? 1 : 0)
        gtk_widget_set_sensitive(login, controller.configuringLoginStartup || controller.isDemo ? 0 : 1)
        let shown = controller.settings.showWindowAtLaunch
        let obstacle = controller.launchWindowObstacle
        adw_switch_row_set_active(launchWindow.opaque, shown ? 1 : 0)
        adw_action_row_set_subtitle(launchWindow.cast(), L10n.text(launchWindowDetail(shown: shown, obstacle: obstacle)))
        gtk_widget_set_sensitive(launchWindow, obstacle == .cannotReopen ? 0 : 1)
        stampSettings.refresh()
        diagnostics.refresh()
        updating = false
    }
    onSignal(source, "notify::selected") { _ in
        guard !updating else { return }
        controller.setSigningSource(phone: adw_combo_row_get_selected(source.cast()) == 1)
    }
    onSignal(stamps, "notify::active") { _ in
        guard !updating else { return }
        controller.setBrowserStampsEnabled(adw_switch_row_get_active(stamps.opaque) != 0)
    }
    onSignal(bridgeRow, "notify::active") { _ in
        guard !updating else { return }
        controller.setBridgeEnabled(adw_switch_row_get_active(bridgeRow.opaque) != 0)
    }
    onSignal(legacy, "notify::active") { _ in
        guard !updating else { return }
        controller.setLegacyDesktopClientEnabled(adw_switch_row_get_active(legacy.opaque) != 0)
    }
    onSignal(login, "notify::active") { _ in
        guard !updating else { return }
        controller.setLaunchAtLogin(adw_switch_row_get_active(login.opaque) != 0)
    }
    onSignal(backgroundRow, "notify::active") { _ in
        guard !updating else { return }
        controller.setRunInBackground(adw_switch_row_get_active(backgroundRow.opaque) != 0)
    }
    onSignal(launchWindow, "notify::active") { _ in
        guard !updating else { return }
        controller.setShowWindowAtLaunch(adw_switch_row_get_active(launchWindow.opaque) != 0)
    }
    onSignal(dialog, "closed") { controller.unobserve(token) }
    adw_dialog_present(dialog, parent)
}

/// What the row "Show the window when the app starts" says under its title: what the choice does, or why
/// the window comes anyway.
func launchWindowDetail(shown: Bool, obstacle: LaunchWindowPolicy.Obstacle?) -> L10n.Key {
    switch obstacle {
    case .cannotReopen: return .startup_show_main_window_unavailable
    case .noBackgroundWork where !shown: return .startup_show_main_window_needs_background
    default: return .startup_show_main_window_detail
    }
}

/// A full-row action opens a focused native dialog without replacing the preferences page.
private func preferencesAction(title: String, subtitle: String? = nil, icon: String, action: @escaping () -> Void) -> Widget {
    let row = actionRow(title: title, subtitle: subtitle, icon: icon, suffix: [image("go-next-symbolic")])
    gtk_list_box_row_set_activatable(row.cast(), 1)
    onSignal(row, "activated", action)
    return row
}

func chooseBridgeIdentity(parent: Widget, controller: AppController) {
    chooseFiles(parent: parent.cast(), title: L10n.text(.ui_moldsign_https_identity), multiple: false,
                filters: [(name: "PKCS#12", suffixes: ["p12", "pfx"])]) { paths in
        if let path = paths.first { controller.importBridgeIdentity(from: URL(fileURLWithPath: path)) }
    }
}

// MARK: - About

func presentAbout(parent: Widget) {
    let about = adw_about_dialog_new()!
    adw_about_dialog_set_application_name(about.opaque, "eSemnBun")
    adw_about_dialog_set_application_icon(about.opaque, "md.moldsign.MoldSign")
    adw_about_dialog_set_version(about.opaque, UpdateChecker.currentVersion)
    adw_about_dialog_set_developer_name(about.opaque, "Nicolae Ghimbovschi")
    adw_about_dialog_set_website(about.opaque, "https://esemnbun.md")
    adw_about_dialog_set_comments(about.opaque,
        L10n.text(.ui_electronic_signature_using_the_republic_of_moldova_identity_card_idemia_cosmox_id_a_card) +
        L10n.text(.ui_pades_and_xades_and_the_browser_connection_for_msign_gov_md))
    let language = L10n.language ?? Locale.current.language.languageCode?.identifier ?? "ro"
    let legalBase = "https://esemnbun.md" + (["ro", "ru"].contains(language) ? "/\(language)" : "")
    // Link titles are Pango markup: "Terms & Conditions" would otherwise render empty.
    adw_about_dialog_add_legal_section(about.opaque, L10n.text(.about_legal_title), nil,
                                     GTK_LICENSE_CUSTOM, escapeMarkup(L10n.text(.about_disclaimer_body)))
    adw_about_dialog_add_link(about.opaque, escapeMarkup(L10n.text(.about_terms)), legalBase + "/terms/")
    adw_about_dialog_add_link(about.opaque, escapeMarkup(L10n.text(.about_privacy)), legalBase + "/privacy/")
    adw_about_dialog_add_link(about.opaque, escapeMarkup(L10n.text(.about_disclaimer)), legalBase + "/terms/")
    adw_dialog_present(about, parent)
}

/// Card management is reachable from Preferences or the signing card without a main Card tab.
func presentCardSettings(parent: Widget, controller: AppController) {
    let dialog = adw_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.settings_card_reader))
    adw_dialog_set_content_width(dialog, 620)
    adw_dialog_set_content_height(dialog, 640)
    let toolbar = adw_toolbar_view_new()!
    let header = adw_header_bar_new()!
    adw_toolbar_view_add_top_bar(toolbar.opaque, header)
    var cardPage: CardPage? = CardPage(controller: controller)
    var phonePanel = controller.offersPhone ? PhonePanel(controller: controller, inSettings: true) : nil
    let owner = UUID()
    if let panel = phonePanel {
        panel.onConnect = { presentPhonePairing(parent: parent, controller: controller) }
        let stack = adw_view_stack_new()!
        let switcher = adw_view_switcher_new()!
        adw_view_stack_add_titled_with_icon(stack.opaque, cardPage!.root, "reader", L10n.text(.phone_source_reader), "auth-smartcard-symbolic")
        adw_view_stack_add_titled_with_icon(stack.opaque, scrolledPage(panel.root), "phone", L10n.text(.phone_source_phone), "phone-symbolic")
        adw_view_switcher_set_stack(switcher.opaque, stack.opaque)
        adw_view_switcher_set_policy(switcher.opaque, ADW_VIEW_SWITCHER_POLICY_WIDE)
        adw_header_bar_set_title_widget(header.opaque, switcher)
        onSignal(stack, "notify::visible-child-name") { _ in
            let phone = adw_view_stack_get_visible_child_name(stack.opaque).map { String(cString: $0) } == "phone"
            controller.setIdentityPhoneWanted(phone, owner: owner)
        }
        if controller.usesPhone { adw_view_stack_set_visible_child_name(stack.opaque, "phone") }
        adw_toolbar_view_set_content(toolbar.opaque, stack)
    } else {
        adw_toolbar_view_set_content(toolbar.opaque, cardPage!.root)
    }
    adw_dialog_set_child(dialog, toolbar)
    // Retain the live page until its dialog closes; its model observer is weak.
    onSignal(dialog, "closed") {
        phonePanel = nil
        cardPage = nil
        controller.setIdentityPhoneWanted(false, owner: owner)
    }
    adw_dialog_present(dialog, parent)
}
