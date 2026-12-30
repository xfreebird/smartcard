import CAdwaita
import Foundation
import MoldSignKit

/// Read-only issuer guidance. The selected context contains public certificate metadata only.
/// Changing a token PIN and removing saved credentials always remain separate user actions.
func presentTokenPINHelp(parent: Widget, controller: AppController, selected: SavedTokenPIN? = nil,
                         offersManagement: Bool = true) {
    let dialog = adw_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.token_pin_change_help_title))
    adw_dialog_set_content_width(dialog, 580)
    adw_dialog_set_content_height(dialog, 570)
    let toolbar = adw_toolbar_view_new()!
    adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)
    let body = vbox(spacing: 18)
    margins(body, 20)

    if let selected {
        let identity = boxedList()
        let role: L10n.Key = selected.signaturePIN ? .token_pin_role_signature : .token_pin_role_user
        gtk_list_box_append(identity.opaque, actionRow(title: selected.displayName,
            subtitle: L10n.text(role), icon: "drive-removable-media-symbolic"))
        let holder = selected.holder.flatMap { $0.isEmpty ? nil : $0 } ?? L10n.text(.ui_signing_certificate)
        gtk_list_box_append(identity.opaque, actionRow(title: holder))
        let fingerprint = actionRow(title: L10n.text(.cert_label_sha_256_fingerprint),
            subtitle: Format.fingerprint(selected.fingerprint), subtitleSelectable: true)
        addClasses(fingerprint, ["monospace-subtitle"])
        gtk_list_box_append(identity.opaque, fingerprint)
        append(body, identity)
    }
    func paragraph(_ key: L10n.Key) { append(body, label(L10n.text(key), wrap: true)) }
    paragraph(.token_pin_change_help_detail)
    if let selected {
        paragraph(selected.family == .ePass2003 ? .token_pin_change_help_epass :
            selected.signaturePIN ? .token_pin_change_help_safenet_signature : .token_pin_change_help_safenet_user)
        if selected.family == .idPrime { paragraph(.token_pin_change_help_linked) }
    } else {
        paragraph(.token_pin_change_help_epass)
        paragraph(.token_pin_change_help_safenet)
        paragraph(.token_pin_change_help_linked)
    }
    paragraph(.token_pin_change_help_saved)
    adw_toolbar_view_set_content(toolbar.opaque, scrolledPage(body))

    var openManagement = false
    let actions = hbox(spacing: 12)
    margins(actions, 12)
    gtk_widget_set_halign(actions, GTK_ALIGN_END)
    if offersManagement {
        append(actions, button(L10n.text(.token_manage_saved_pins)) {
            openManagement = true
            adw_dialog_close(dialog)
        })
    }
    let close = button(L10n.text(.ui_close)) { adw_dialog_close(dialog) }
    append(actions, close)
    adw_toolbar_view_add_bottom_bar(toolbar.opaque, actions)
    adw_dialog_set_child(dialog, toolbar)
    adw_dialog_set_focus(dialog, close)
    onSignal(dialog, "closed") {
        if openManagement { presentUSBTokenSettings(parent: parent, controller: controller) }
    }
    adw_dialog_present(dialog, parent)
}
