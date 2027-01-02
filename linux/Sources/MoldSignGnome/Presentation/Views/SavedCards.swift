import CAdwaita
import Foundation
import MoldSignKit

/// Returns a retained GdkTexture, shared by the card artwork and the details sheet.
func identityTexture(_ portrait: Data) -> OpaquePointer? {
    portrait.withUnsafeBytes { bytes in
        ms_portrait_texture(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)?.opaque
    }
}

/// Identity cards only.
func showSavedCards(parent: Widget, controller: AppController) {
    let dialog = adw_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.linux_cards_title))
    adw_dialog_set_content_width(dialog, 560)
    adw_dialog_set_content_height(dialog, 590)
    let toolbar = adw_toolbar_view_new()!
    let header = adw_header_bar_new()!
    /// A Romanian card's photo and handwritten signature, in the place of a Moldovan card's details.
    func showRomanianImages(_ id: String) {
        guard let window = gtk_widget_get_root(parent) else { return }
        presentRomanianImages(parent: window.widget.cast(), controller: controller, account: id)
    }
    let add = button(L10n.text(.linux_cards_add), classes: ["suggested-action"]) {
        // The card in the reader says which card it is.
        if let selected = controller.usesPhone ? controller.phone.certificate : controller.certificate, selected.country == .romania {
            return showRomanianImages(selected.sha1Hex)
        }
        IdentitySheet(controller, phone: controller.usesPhone).present(parent)
    }
    adw_header_bar_pack_end(header.opaque, add)
    adw_toolbar_view_add_top_bar(toolbar.opaque, header)
    let body = vbox(spacing: 18)
    margins(body, 20)
    let toasts = adw_toast_overlay_new()!
    adw_toast_overlay_set_child(toasts.opaque, scrolledPage(body))
    adw_toolbar_view_set_content(toolbar.opaque, toasts)
    adw_dialog_set_child(dialog, toolbar)

    let directory = controller.identityCards
    directory.refresh()
    var rendered = -1
    var insertions = [CardSlot]()
    var previousBusy: Bool?
    var phoneSelection: PhoneCardSelection?
    var changePIN: ChangePINDialog?
    let token = controller.observe {
        let busy = controller.isSigning || controller.bridgeSigning || directory.busy || controller.phone.stage != nil
        let selection = PhoneCardSelection(controller)
        guard rendered != directory.revision || insertions != controller.cards ||
              previousBusy != busy || phoneSelection != selection else { return }
        rendered = directory.revision
        insertions = controller.cards
        previousBusy = busy
        phoneSelection = selection
        setSensitive(add, !busy && (!controller.isDemo || !directory.demoCards.isEmpty))
        clearBox(body)
        if directory.index.cards.isEmpty {
            let placeholder = adw_status_page_new()!
            adw_status_page_set_icon_name(placeholder.opaque, "avatar-default-symbolic")
            adw_status_page_set_title(placeholder.opaque, L10n.text(.linux_cards_empty))
            adw_status_page_set_description(placeholder.opaque, L10n.text(controller.isDemo ? .linux_demo_mode : .linux_cards_hint))
            append(body, placeholder)
        }
        for card in directory.index.cards {
            let slot = controller.cards.first { $0.certificate?.sha1Hex == card.id && $0.certificate?.isUSBToken == false }
            // A Romanian card is a saved card like any other: the same rows, with its photo and handwritten
            // signature where a Moldovan card has its details, and without what it does not offer.
            let romanian = card.isRomanian || slot?.certificate?.country == .romania
            let images = romanian && directory.ceiImages?.certificate.sha1Hex == card.id ? directory.ceiImages : nil
            let onPhone = selection?.certificate.sha1Hex == card.id && (controller.usesPhone || slot == nil)
            let live = !romanian && onPhone ? selection : nil
            let phone = live != nil
            let preview = directory.preview(card.id)
            // Step by step: the CI toolchain (Swift 6.2) is slow to infer one long chain.
            let known = slot?.certificate ?? preview?.certificate ?? images?.certificate
            let certificate = known ?? (phone ? controller.phone.certificate : nil)
            let list = boxedList()
            let menu = gtk_menu_button_new()!
            gtk_menu_button_set_icon_name(menu.opaque, "view-more-symbolic")
            gtk_widget_add_css_class(menu, "flat")
            setAccessibleLabel(menu, L10n.text(.linux_card_details))
            let popover = gtk_popover_new()!
            let actions = vbox(spacing: 2)
            gtk_popover_set_child(popover.cast(), actions)
            gtk_menu_button_set_popover(menu.opaque, popover.cast())
            func option(_ key: L10n.Key, destructive: Bool = false, _ action: @escaping () -> Void) {
                append(actions, button(L10n.text(key), classes: destructive ? ["flat", "error"] : ["flat"]) {
                    gtk_popover_popdown(popover.cast())
                    action()
                })
            }
            func confirmRemoval(entireCard: Bool) {
                let title = L10n.text(entireCard ? .linux_cards_remove : .identity_preview_delete)
                presentConfirmDialog(parent: parent, heading: title,
                    body: L10n.text(entireCard ? .linux_cards_remove_warning : .linux_cards_delete_warning),
                    action: title, defaultApprove: false, destructive: true) { approved in
                    guard approved else { return }
                    controller.removeIdentity(card.id, entireCard: entireCard) { success in
                        if !success { controller.toast?(L10n.text(.identity_access_delete_failed)) }
                    }
                }
            }
            let isDefault = directory.index.preferred == card.id
            if !isDefault { option(.linux_cards_make_default) { controller.preferCard(card.id) } }
            if card.preview {
                if !romanian { option(.linux_cards_refresh) { IdentitySheet(controller, phone: phone, id: card.id).present(parent) } }
                option(.identity_preview_delete, destructive: true) { confirmRemoval(entireCard: false) }
            }
            option(.linux_cards_remove, destructive: true) { confirmRemoval(entireCard: true) }
            let title = certificate?.holder ?? L10n.text(.linux_cards_card)
            let subtitle = [String(card.id.suffix(8)).uppercased(), isDefault ? L10n.text(.linux_cards_default) : nil]
                .compactMap { $0 }.joined(separator: " · ")
            gtk_list_box_append(list.opaque, actionRow(title: title, subtitle: subtitle,
                icon: isDefault ? "starred-symbolic" : "avatar-default-symbolic", iconClasses: ["accent"], suffix: [menu]))
            let opened = romanian ? images != nil : preview != nil
            let titleKey: L10n.Key = opened ? .linux_cards_show : card.preview ? .identity_preview_open : .identity_read
            let view = button(live?.action?.fullTitle ?? L10n.text(titleKey)) {
                if romanian {
                    showRomanianImages(card.id)
                } else if let live, live.action != nil {
                    showPhoneDetails(parent: parent, controller: controller, selection: live)
                } else {
                    IdentitySheet(controller, phone: false, id: card.id).present(parent, open: true)
                }
            }
            // Away and with nothing kept: there is nothing to open until the card is in a reader again.
            if romanian { setSensitive(view, opened || card.preview || controller.canReadRomanianImages(card.id) || (onPhone && selection?.supportsImport == true)) }
            gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.identity_title), icon: "avatar-default-symbolic", suffix: [view]))
            var suffix = [Widget]()
            if controller.isDemo {
                suffix.append(label(L10n.text(.linux_pin_not_saved), classes: ["dim-label"]))
            } else if card.pin {
                suffix.append(iconButton("user-trash-symbolic", tooltip: L10n.text(.ui_delete_the_saved_pin)) {
                    presentConfirmDialog(parent: parent, heading: L10n.text(.ui_delete_the_saved_pin),
                        body: L10n.text(.ui_you_will_enter_the_pin_again_the_next_time_you_sign),
                        action: L10n.text(.ui_delete), defaultApprove: false, destructive: true) { approved in
                        if approved { controller.forgetPIN(forCertificateID: card.id) }
                    }
                })
            } else if let slot {
                suffix.append(button(L10n.text(.linux_cards_set_pin)) { controller.savePINForCard(slot) })
            }
            let pinInfo: L10n.Key? = card.pin ? .ui_the_pin_is_saved_in_gnome_keyring :
                (slot == nil && !controller.isDemo ? .linux_cards_connect : nil)
            gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.linux_cards_pin),
                subtitle: pinInfo.map { L10n.text($0) }, icon: "dialog-password-symbolic", suffix: suffix))
            if card.pin, !controller.isDemo {
                gtk_list_box_append(list.opaque, savedPINActionRow(.saved_pin_change, detail: .saved_pin_change_detail,
                    icon: "dialog-password-symbolic", enabled: controller.canReplaceSavedPIN(card.id)) {
                    controller.replaceSavedPIN(account: card.id)
                })
            }
            if let target = controller.pinChangeTarget, let certificate, target.certificateDER == certificate.der,
               certificate.sha1Hex == card.id {
                let change = button(L10n.text(.pin_change_title)) {
                    guard changePIN == nil else { return }
                    changePIN = ChangePINDialog(controller: controller, target: target, parent: parent) { changePIN = nil }
                }
                setSensitive(change, controller.canChangeCardPIN)
                gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.pin_change_title),
                    icon: "document-edit-symbolic", suffix: [change]))
            }
            if let certificate {
                let details = adw_expander_row_new()!
                adw_preferences_row_set_title(details.cast(), L10n.text(.ui_signing_certificate))
                adw_expander_row_add_prefix(details.cast(), image("security-high-symbolic"))
                func field(_ key: L10n.Key, _ value: String?) {
                    guard let value, !value.isEmpty else { return }
                    let title = L10n.text(key)
                    let copy = iconButton("edit-copy-symbolic", tooltip: localized(.identity_copy_value, title)) {
                        copyToClipboard(value)
                    }
                    adw_expander_row_add_row(details.cast(), actionRow(title: title, subtitle: value, suffix: [copy],
                                                                        subtitleSelectable: true))
                }
                field(.ui_issuer_2, certificate.issuerName)
                field(.ui_valid_until, certificate.notAfter.map(Format.longDate))
                field(.ui_serial_number, certificate.serialDecimal)
                field(.ui_sha_1_fingerprint, certificate.sha1Hex)
                gtk_list_box_append(list.opaque, details)
            }
            append(body, list)
            setSensitive(list, !busy)
        }
        // USB tokens have their own page.
        if directory.index.cards.contains(where: \.pin), directory.savedPINCount > 1 {
            let list = deleteAllPINsList(parent: parent, controller: controller)
            append(body, list)
            setSensitive(list, !busy)
        }
        let privacy = boxedList()
        let minutes = IdentityCards.durations
        let row = comboRow(title: L10n.text(.identity_unlock_duration),
            labels: minutes.map {
                switch $0 {
                case 0: return L10n.text(.identity_unlock_every_time)
                case -1: return L10n.text(.identity_unlock_until_lock)
                default: return localized(.linux_cards_minutes, String($0))
                }
            },
            selected: minutes.firstIndex(of: directory.index.minutes) ?? 3)
        onSignal(row, "notify::selected") { _ in
            let selected = Int(adw_combo_row_get_selected(row.cast()))
            if minutes.indices.contains(selected) { directory.setDuration(minutes[selected]) }
        }
        gtk_list_box_append(privacy.opaque, row)
        if directory.unlocked {
            let lock = button(L10n.text(.identity_lock_now)) { directory.lock() }
            gtk_list_box_append(privacy.opaque, actionRow(title: L10n.text(.identity_title),
                icon: "changes-prevent-symbolic", suffix: [lock]))
        }
        append(body, privacy)
        if !controller.isDemo || !DemoMode.screenshotCapture {
            append(body, label(L10n.text(controller.isDemo ? .ui_demo_data_no_real_card_pin_or_signatures : .linux_cards_privacy),
                               classes: ["dim-label", "caption"], wrap: true))
        }
    }
    onSignal(dialog, "closed") { controller.unobserve(token) }
    adw_dialog_present(dialog, parent)
}

func showPhoneDetails(parent: Widget, controller: AppController, selection: PhoneCardSelection) {
    guard selection.canOpen(controller), selection.action != nil else { return }
    if selection.certificate.country == .romania, let window = gtk_widget_get_root(parent) {
        return presentRomanianImages(parent: window.widget.cast(), controller: controller, account: selection.certificate.sha1Hex)
    }
    IdentitySheet(controller, phone: true, id: selection.certificate.sha1Hex)
        .present(parent, open: true, requested: selection)
}

func showIdentityDetails(parent: Widget, controller: AppController, usingPhone: Bool) {
    if usingPhone, !controller.isDemo {
        guard let selection = PhoneCardSelection(controller) else { return }
        return showPhoneDetails(parent: parent, controller: controller, selection: selection)
    }
    let cert = usingPhone ? controller.phonePanel.certificate : controller.certificate
    // The same entry opens what the card has: a Romanian card's photo and handwritten signature.
    if !usingPhone, let cert, cert.country == .romania {
        guard let window = gtk_widget_get_root(parent) else { return }
        return presentRomanianImages(parent: window.widget.cast(), controller: controller, account: cert.sha1Hex)
    }
    IdentitySheet(controller, phone: usingPhone, id: cert?.sha1Hex).present(parent, open: true)
}
