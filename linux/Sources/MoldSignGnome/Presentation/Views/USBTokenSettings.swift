import CAdwaita
import MoldSignKit

/// The single settings destination for native token support and token credentials. Token accounts
/// remain manageable when the device is disconnected or native support is switched off.
func presentUSBTokenSettings(parent: Widget, controller: AppController) {
    let dialog = adw_preferences_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.token_native_title))
    adw_dialog_set_content_width(dialog, 600)
    adw_dialog_set_content_height(dialog, 680)
    let page = adw_preferences_page_new()!

    func tokenSwitch(_ group: Widget, _ title: L10n.Key, _ detail: L10n.Key) -> Widget {
        let row = adw_switch_row_new()!
        adw_preferences_row_set_title(row.cast(), L10n.text(title))
        adw_action_row_set_subtitle(row.cast(), L10n.text(detail))
        addClasses(row, ["token-settings-row"])
        groupAdd(group, row)
        return row
    }
    let support = preferencesGroup(title: L10n.text(.token_support_section))
    let native = tokenSwitch(support, .token_native_title, .token_native_detail)
    let mpass = tokenSwitch(support, .token_mpass_title, .token_mpass_detail)
    let help = actionRow(title: L10n.text(.token_pin_change_help_title),
        subtitle: L10n.text(.token_pin_change_help_settings_detail), icon: "help-about-symbolic",
        suffix: [image("go-next-symbolic")])
    addClasses(help, ["token-settings-row"])
    gtk_list_box_row_set_activatable(help.cast(), 1)
    onSignal(help, "activated") {
        presentTokenPINHelp(parent: parent, controller: controller, offersManagement: false)
    }
    groupAdd(support, help)
    adw_preferences_page_add(page.cast(), support.cast())

    let saved = preferencesGroup(title: L10n.text(.token_saved_pins_title))
    let savedBody = vbox(spacing: 12)
    groupAdd(saved, savedBody)
    adw_preferences_page_add(page.cast(), saved.cast())

    let installed = preferencesGroup(title: L10n.text(.token_installed_clients_section))
    let experimental = tokenSwitch(installed, .token_experimental_title, .token_experimental_detail)
    let safeNet = tokenSwitch(installed, .token_safenet_client_title, .token_safenet_client_detail)
    let cryptoMate = tokenSwitch(installed, .token_cryptomate_client_title, .token_cryptomate_client_detail)
    for row in [experimental, safeNet, cryptoMate] { setVisible(row, controller.offersTokenClients) }
    // Informational vendor pages remain reachable when support is off or unavailable in this package.
    for download in TokenClientDownloads.all {
        let link = gtk_link_button_new_with_label(download.url, L10n.text(download.title))!
        gtk_widget_set_halign(link, GTK_ALIGN_START)
        groupAdd(installed, link)
    }
    adw_preferences_page_add(page.cast(), installed.cast())
    adw_preferences_dialog_add(dialog.cast(), page.cast())

    let directory = controller.identityCards
    directory.refresh()
    var updating = false
    var rendered = -1
    var insertions = [CardSlot]()
    var previousBusy: Bool?
    let token = controller.observe {
        updating = true
        adw_switch_row_set_active(native.opaque, controller.settings.nativeTokensEnabled ? 1 : 0)
        adw_switch_row_set_active(mpass.opaque, controller.settings.safeNetMPassEnabled ? 1 : 0)
        setSensitive(mpass, controller.settings.nativeTokensEnabled || controller.settings.safeNetMPassEnabled)
        adw_switch_row_set_active(experimental.opaque, controller.settings.experimentalTokensEnabled ? 1 : 0)
        adw_switch_row_set_active(safeNet.opaque, controller.settings.safeNetClientEnabled ? 1 : 0)
        adw_switch_row_set_active(cryptoMate.opaque, controller.settings.cryptoMateClientEnabled ? 1 : 0)
        for row in [safeNet, cryptoMate] {
            setSensitive(row, controller.offersTokenClients && controller.settings.experimentalTokensEnabled)
        }
        updating = false

        let busy = controller.isSigning || controller.bridgeSigning || directory.busy || controller.phone.stage != nil
        guard rendered != directory.revision || insertions != controller.cards || previousBusy != busy else { return }
        rendered = directory.revision
        insertions = controller.cards
        previousBusy = busy
        clearBox(savedBody)
        if directory.tokenPINs.isEmpty {
            let list = boxedList()
            gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.token_saved_pins_empty),
                                                       icon: "dialog-password-symbolic"))
            append(savedBody, list)
        }
        for entry in controller.orderedTokenPINs {
            let list = savedTokenPINList(parent: parent, controller: controller, entry: entry)
            setSensitive(list, !busy)
            append(savedBody, list)
        }
        if !directory.tokenPINs.isEmpty, directory.savedPINCount > 1 {
            let all = deleteAllPINsList(parent: parent, controller: controller)
            setSensitive(all, !busy)
            append(savedBody, all)
        }
    }
    onSignal(native, "notify::active") { _ in
        guard !updating else { return }
        controller.setNativeTokensEnabled(adw_switch_row_get_active(native.opaque) != 0)
    }
    onSignal(mpass, "notify::active") { _ in
        guard !updating else { return }
        controller.setSafeNetMPassEnabled(adw_switch_row_get_active(mpass.opaque) != 0)
    }
    onSignal(experimental, "notify::active") { _ in
        guard !updating else { return }
        controller.setExperimentalTokensEnabled(adw_switch_row_get_active(experimental.opaque) != 0)
    }
    onSignal(safeNet, "notify::active") { _ in
        guard !updating else { return }
        controller.setSafeNetClientEnabled(adw_switch_row_get_active(safeNet.opaque) != 0)
    }
    onSignal(cryptoMate, "notify::active") { _ in
        guard !updating else { return }
        controller.setCryptoMateClientEnabled(adw_switch_row_get_active(cryptoMate.opaque) != 0)
    }
    onSignal(dialog, "closed") { controller.unobserve(token) }
    adw_dialog_present(dialog, parent)
}

enum TokenClientDownloads {
    struct Link {
        let title: L10n.Key
        let url: String
    }
    static let all = [
        Link(title: .token_download_safenet,
             url: "https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers"),
        Link(title: .token_download_cryptomate,
             url: "https://www.acs.com.hk/en/products/273/acos5-64-client-kit/")
    ]
}

/// The saved PIN of one token is deleted only after this question, wherever it is asked from.
func confirmTokenPINDeletion(parent: Widget, controller: AppController, account: String) {
    presentConfirmDialog(parent: parent, heading: L10n.text(.ui_delete_the_saved_pin),
        body: L10n.text(.ui_you_will_enter_the_pin_again_the_next_time_you_sign),
        action: L10n.text(.ui_delete), defaultApprove: false, destructive: true) { approved in
        if approved { controller.forgetPIN(forCertificateID: account) }
    }
}

/// A full-width action: icon, title and one line that says what it does or why it cannot be used.
func savedPINActionRow(_ title: L10n.Key, detail: L10n.Key? = nil, icon: String, destructive: Bool = false, enabled: Bool,
                       action: @escaping () -> Void) -> Widget {
    let suffix = destructive || !enabled ? [] : [image("go-next-symbolic")]
    let row = actionRow(title: L10n.text(title), subtitle: detail.map { L10n.text($0) }, icon: icon, suffix: suffix)
    addClasses(row, destructive ? ["saved-pin-action", "error"] : ["saved-pin-action"])
    gtk_list_box_row_set_activatable(row.cast(), 1)
    setSensitive(row, enabled)
    onSignal(row, "activated", action)
    return row
}

/// One saved token PIN as a group: whose it is, its actions, and the technical details behind a disclosure.
/// The forms belong to the window: a PIN change deletes this entry and the open form stays.
func savedTokenPINList(parent: Widget, controller: AppController, entry: SavedTokenPIN) -> Widget {
    let certificate = controller.cards.flatMap(\.availableCertificates).first { entry.matches($0) }
    let list = boxedList()
    gtk_list_box_append(list.opaque, savedTokenIdentity(entry, certificate: certificate))

    if entry.isNative {
        let target = entry.isNativeUserPIN ? controller.pinChangeTarget(for: entry) : nil
        let reason: L10n.Key?
        if entry.signaturePIN { reason = .token_change_signature_refused }
        else if certificate == nil { reason = .token_change_connect }
        else { reason = target == nil ? .token_change_unsupported : nil }
        gtk_list_box_append(list.opaque, savedPINActionRow(.token_change_pin, detail: reason ?? .token_change_pin_detail,
            icon: "document-edit-symbolic", enabled: target.map(controller.canChangePIN) == true) {
            guard let target else { return }
            showChangePIN(controller: controller, target: target, parent: parent)
        })
        gtk_list_box_append(list.opaque, savedPINActionRow(.saved_pin_change, detail: .saved_pin_change_detail,
            icon: "dialog-password-symbolic", enabled: controller.canReplaceSavedPIN(entry.id)) {
            controller.replaceSavedPIN(account: entry.id)
        })
    }
    gtk_list_box_append(list.opaque, savedPINActionRow(.ui_delete_the_saved_pin,
        detail: .ui_you_will_enter_the_pin_again_the_next_time_you_sign, icon: "user-trash-symbolic",
        destructive: true, enabled: true) {
        confirmTokenPINDeletion(parent: parent, controller: controller, account: entry.id)
    })

    let details = adw_expander_row_new()!
    adw_preferences_row_set_title(details.cast(), L10n.text(.token_row_details))
    adw_expander_row_add_prefix(details.cast(), image("dialog-information-symbolic"))
    let copy = iconButton("edit-copy-symbolic", tooltip: localized(.identity_copy_value,
        L10n.text(.cert_label_sha_256_fingerprint))) { copyToClipboard(entry.fingerprint.uppercased()) }
    let fingerprint = actionRow(title: L10n.text(.cert_label_sha_256_fingerprint),
        subtitle: Format.fingerprint(entry.fingerprint), suffix: [copy], subtitleSelectable: true)
    addClasses(fingerprint, ["token-settings-row", "monospace-subtitle"])
    adw_expander_row_add_row(details.cast(), fingerprint)
    adw_expander_row_add_row(details.cast(), actionRow(title: L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)))
    gtk_list_box_append(list.opaque, details)
    return list
}

/// Picture, name, holder, PIN and expiry, then what is true of it now.
private func savedTokenIdentity(_ entry: SavedTokenPIN, certificate: SigningService.CertificateSummary?) -> Widget {
    let expiry = (certificate?.notAfter ?? entry.notAfter).map {
        L10n.text(.ui_valid_until) + " " + Format.cardDate($0)
    }
    let texts = vbox(spacing: 2, [label(entry.displayName, classes: ["heading"], wrap: true)])
    gtk_widget_set_hexpand(texts, 1)
    if let holder = certificate?.holder ?? entry.holder, !holder.isEmpty { append(texts, label(holder, wrap: true)) }
    append(texts, label(L10n.text(entry.roleLabel), classes: ["dim-label", "caption"], wrap: true))
    if let expiry { append(texts, label(expiry, classes: ["dim-label", "caption"], wrap: true)) }
    let badges = hbox(spacing: 6, [label(L10n.text(.token_pin_saved), classes: ["chip"])])
    if certificate != nil { append(badges, label(L10n.text(.token_status_connected), classes: ["chip", "connected"])) }
    gtk_widget_set_margin_top(badges, 6)
    append(texts, badges)
    let content = hbox(spacing: 14, [tokenIllustration(entry.family), texts])
    margins(content, 12)
    let row = gtk_list_box_row_new()!
    gtk_list_box_row_set_child(row.cast(), content)
    gtk_list_box_row_set_activatable(row.cast(), 0)
    addClasses(row, ["saved-token-identity"])
    return row
}

/// Deletes the PINs of ID cards and tokens alike. Offered on either page while it lists one of several.
func deleteAllPINsList(parent: Widget, controller: AppController) -> Widget {
    let list = boxedList()
    gtk_list_box_append(list.opaque, savedPINActionRow(.ui_delete_all_pins, icon: "user-trash-symbolic",
                                                       destructive: true, enabled: true) {
        presentConfirmDialog(parent: parent, heading: L10n.text(.ui_delete_all_saved_pins),
            body: L10n.text(.ui_you_will_enter_the_pin_again_the_next_time_you_sign),
            action: L10n.text(.ui_delete), defaultApprove: false, destructive: true) { approved in
            if approved { controller.forgetAllPINs() }
        }
    })
    return list
}

/// Reuse the wallet's immutable device illustration. No generic key stands in
/// for a known token family and no identity or credential is read to render it.
func tokenIllustration(_ token: TokenFamily) -> Widget {
    let family: CardArt.USBToken
    switch token {
    case .ePass2003: family = .ePass2003
    case .idPrime, .safeNetJava: family = .safeNet
    case .cryptoMate64: family = .cryptoMate64
    }
    guard let illustration = family.illustration else {
        return image("drive-removable-media-symbolic", size: 48)
    }
    let art = gtk_drawing_area_new()!
    gtk_drawing_area_set_content_width(art.cast(), 88)
    gtk_drawing_area_set_content_height(art.cast(), 48)
    gtk_widget_set_valign(art, GTK_ALIGN_CENTER)
    gtk_widget_set_can_target(art, 0)
    addClasses(art, ["saved-token-art"])
    setDrawFunc(art) { cr, width, height in
        let sourceWidth = Double(cairo_image_surface_get_width(illustration))
        let sourceHeight = Double(cairo_image_surface_get_height(illustration))
        let scale = min(Double(width) / sourceWidth, Double(height) / sourceHeight)
        cairo_save(cr)
        cairo_translate(cr, (Double(width) - sourceWidth * scale) / 2,
                        (Double(height) - sourceHeight * scale) / 2)
        cairo_scale(cr, scale, scale)
        cairo_set_source_surface(cr, illustration, 0, 0)
        cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BEST)
        cairo_paint(cr)
        cairo_restore(cr)
    }
    return art
}
