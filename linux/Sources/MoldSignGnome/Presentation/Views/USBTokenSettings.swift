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
        groupAdd(group, row)
        return row
    }
    let support = preferencesGroup(title: L10n.text(.token_support_section))
    let native = tokenSwitch(support, .token_native_title, .token_native_detail)
    let mpass = tokenSwitch(support, .token_mpass_sac_title, .token_mpass_sac_detail)
    setVisible(mpass, controller.offersTokenClients)
    let help = actionRow(title: L10n.text(.token_pin_change_help_title),
        subtitle: L10n.text(.token_pin_change_help_settings_detail), icon: "help-about-symbolic",
        suffix: [image("go-next-symbolic")])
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
        setSensitive(mpass, controller.offersTokenClients &&
            (controller.settings.nativeTokensEnabled || controller.settings.safeNetMPassEnabled))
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
        for entry in directory.tokenPINs {
            let list = savedTokenPINList(parent: parent, controller: controller, entry: entry)
            setSensitive(list, !busy)
            append(savedBody, list)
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

/// Shared with Saved cards so an account has the same identity and deletion policy at either entry.
func savedTokenPINList(parent: Widget, controller: AppController, entry: SavedTokenPIN) -> Widget {
    let certificate = controller.cards.flatMap(\.availableCertificates).first { entry.matches($0) }
    let list = boxedList()
    let role = entry.roleLabel
    let title = certificate?.holder ?? entry.holder ?? entry.displayName
    let subtitle = [entry.displayName, L10n.text(role),
        (certificate?.notAfter ?? entry.notAfter).map(Format.longDate)].compactMap { $0 }.joined(separator: " · ")
    gtk_list_box_append(list.opaque, actionRow(title: title, subtitle: subtitle, icon: "dialog-password-symbolic"))
    let remove = iconButton("user-trash-symbolic", tooltip: L10n.text(.ui_delete_the_saved_pin)) {
        presentConfirmDialog(parent: parent, heading: L10n.text(.ui_delete_the_saved_pin),
            body: L10n.text(.ui_you_will_enter_the_pin_again_the_next_time_you_sign),
            action: L10n.text(.ui_delete), defaultApprove: false, destructive: true) { approved in
            if approved { controller.forgetPIN(forCertificateID: entry.id) }
        }
    }
    gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.token_saved_title),
        subtitle: L10n.text(.ui_the_pin_is_saved_in_gnome_keyring), suffix: [remove]))
    gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.cert_label_sha_256_fingerprint),
        subtitle: entry.fingerprint.uppercased(), subtitleSelectable: true))
    return list
}
