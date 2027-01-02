import CAdwaita
import Foundation
import MoldSignKit

/// docs/10 §4.2 + §0 "Card" (LNX-09, UX-02, UX-07): the card wallet (pick the card here as well), then the selected
/// card's certificate, its stored PIN and troubleshooting. No card: an `AdwStatusPage` whose illustration is the
/// placeholder card (empty states are cards too) with a re-read action.
final class CardPage {
    let root: Widget
    let wallet: CardWallet
    private let controller: AppController
    private let stack: OpaquePointer
    private let empty: Widget
    private let emptyArt = PlaceholderCard(showsText: false)
    private let emptyRetry: Widget
    private let certGroup: Widget
    private let certificate = adw_expander_row_new()!
    private let organizationRow: Widget
    private let issuerRow: Widget
    private let validRow: Widget
    private let serialRow: Widget
    private let sha1Row: Widget
    private let sha256Row: Widget
    private let readerRow: Widget
    private let pinGroup: Widget
    private let pinRow: Widget
    private let forget: Widget
    private let setPIN: Widget
    private let replacePINRow: Widget
    private let changePINRow: Widget
    private let newPINRow: Widget
    private var displayedTarget: AppController.PINChangeTarget?
    private var changePIN: ChangePINDialog?
    private let cardTips: Widget
    /// "PIN blocked: unblock it at CEV" is the Moldovan card's way; a Romanian card does not get it.
    private let unblockTip: Widget

    init(controller: AppController) {
        self.controller = controller

        // Empty state
        emptyRetry = button(L10n.text(.ui_read_again), classes: ["pill"]) { controller.retryCard() }
        gtk_widget_set_halign(emptyRetry, GTK_ALIGN_CENTER)
        gtk_widget_set_halign(emptyArt.root, GTK_ALIGN_CENTER)
        let emptyTips = adw_clamp_new()!
        adw_clamp_set_maximum_size(emptyTips.opaque, 600)
        adw_clamp_set_child(emptyTips.opaque, tipsGroup().group)
        gtk_widget_set_margin_top(emptyTips, 12)
        empty = adw_status_page_new()!
        adw_status_page_set_child(empty.opaque, vbox(spacing: 24, [emptyArt.root, emptyRetry, emptyTips]))
        addClasses(empty, ["card-empty"])

        // Cards
        wallet = CardWallet(controller: controller, opensDetailsOnSelectedCard: false)

        certGroup = preferencesGroup(title: L10n.text(.ui_signing_certificate))
        adw_preferences_row_set_title(certificate.cast(), L10n.text(.ui_signing_certificate))
        adw_expander_row_add_prefix(certificate.cast(), image("security-high-symbolic"))
        func field(_ key: L10n.Key, value: @escaping () -> String?) -> Widget {
            let title = L10n.text(key)
            let copy = iconButton("edit-copy-symbolic", tooltip: localized(.identity_copy_value, title)) {
                if let text = value() { copyToClipboard(text) }
            }
            return actionRow(title: title, suffix: [copy], subtitleSelectable: true)
        }
        organizationRow = field(.cert_label_organization) { controller.selectedCard?.certificate?.organization }
        issuerRow = field(.ui_issuer_2) { controller.selectedCard?.certificate?.issuerName }
        validRow = field(.ui_valid_until) { controller.selectedCard?.certificate?.notAfter.map(Format.longDate) }
        serialRow = field(.ui_serial_number) { controller.selectedCard?.certificate?.serialDecimal }
        sha1Row = field(.ui_sha_1_fingerprint) { controller.selectedCard?.certificate?.sha1Hex }
        sha256Row = field(.cert_label_sha_256_fingerprint) { controller.selectedCard?.certificate?.der.sha256().hexString.uppercased() }
        readerRow = field(.ui_reader) { controller.selectedCard?.reader }
        addClasses(sha1Row, ["monospace-subtitle"])
        addClasses(sha256Row, ["monospace-subtitle"])
        for row in [organizationRow, issuerRow, validRow, serialRow, sha1Row, sha256Row, readerRow] {
            addClasses(row, ["property"])
            adw_expander_row_add_row(certificate.cast(), row)
        }
        groupAdd(certGroup, certificate)

        pinGroup = preferencesGroup(title: L10n.text(.ui_pin), description: L10n.text(.ui_a_saved_pin_is_stored_in_gnome_keyring_and_linked_to_this_card) +
                                                              L10n.text(.ui_pin_confirmation_scope_help))
        forget = iconButton("user-trash-symbolic", tooltip: L10n.text(.ui_delete_the_saved_pin), classes: ["flat", "error"]) {
            controller.forgetPIN()
        }
        setPIN = button(L10n.text(.linux_set_pin)) { controller.saveCurrentPIN() }
        pinRow = actionRow(title: "", icon: "dialog-password-symbolic", suffix: [setPIN, forget])
        let pinList = boxedList()
        gtk_list_box_append(pinList.opaque, pinRow)
        replacePINRow = savedPINActionRow(.saved_pin_change, detail: .saved_pin_change_detail,
                                          icon: "dialog-password-symbolic", enabled: true) {
            guard let account = controller.selectedCard?.certificate?.linuxPINCredentialID else { return }
            controller.replaceSavedPIN(account: account)
        }
        gtk_list_box_append(pinList.opaque, replacePINRow)
        // The card in the reader only: never a card on a paired phone.
        changePINRow = actionRow(title: L10n.text(.pin_change_title), icon: "document-edit-symbolic",
                                 suffix: [image("go-next-symbolic")])
        gtk_list_box_row_set_activatable(changePINRow.cast(), 1)
        gtk_list_box_append(pinList.opaque, changePINRow)
        newPINRow = actionRow(title: L10n.text(.token_new_pin_with_puk_stub), icon: "changes-allow-symbolic")
        setSensitive(newPINRow, false)
        gtk_list_box_append(pinList.opaque, newPINRow)
        groupAdd(pinGroup, pinList)

        let tips = tipsGroup()
        cardTips = tips.group
        unblockTip = tips.unblock
        let content = vbox(spacing: 24, [pinGroup, certGroup, cardTips])
        gtk_widget_set_margin_top(wallet.root, 12)
        gtk_widget_set_margin_top(content, 6)
        gtk_widget_set_margin_bottom(content, 24)
        gtk_widget_set_margin_start(content, 24)
        gtk_widget_set_margin_end(content, 24)

        stack = OpaquePointer(gtk_stack_new()!)
        gtk_stack_set_transition_type(stack, GTK_STACK_TRANSITION_TYPE_CROSSFADE)
        gtk_stack_add_named(stack, empty, "empty")
        gtk_stack_add_named(stack, scrolledPage(content, top: wallet.root), "cards")
        root = stack.widget

        onSignal(changePINRow, "activated") { [weak self] in self?.showChangePIN() }
        controller.observe { [weak self] in self?.render() }
    }

    func showChangePIN() {
        guard changePIN == nil, let displayedTarget else { return }
        changePIN = ChangePINDialog(controller: controller, target: displayedTarget, parent: root) { [weak self] in
            self?.changePIN = nil
        }
    }

    private func render() {
        let c = controller
        displayedTarget = c.pinChangeTarget
        let signaturePIN = c.selectedCard?.certificate.map { $0.isIDPrime && $0.usesSignaturePIN } == true
        setVisible(changePINRow, displayedTarget != nil || signaturePIN)
        setVisible(newPINRow, displayedTarget != nil || signaturePIN)
        setSensitive(changePINRow, displayedTarget.map(c.canChangePIN) == true)
        adw_preferences_row_set_title(changePINRow.cast(),
            escapeMarkup(L10n.text(c.selectedCard?.isUSBToken == true ? .token_change_pin : .pin_change_title)))
        adw_action_row_set_subtitle(changePINRow.cast(),
            signaturePIN ? escapeMarkup(L10n.text(.token_change_signature_refused)) : "")
        guard !c.cards.isEmpty else {
            let status = c.status
            emptyArt.show(content: .init(status: status), retry: nil)
            let title: String
            let description: String
            switch status {
            case .empty(let reader):
                title = L10n.text(.ui_insert_the_card)
                description = reader + "\n" + L10n.text(.ui_the_certificate_is_read_without_a_pin)
            case .error(let message, let recovery):
                title = message
                description = recovery
            default:
                title = L10n.text(.ui_connect_the_reader)
                description = L10n.text(.ui_a_usb_card_reader_e_g_bit4id_minilector_on_linux_the_pcscd_service_must_be_running)
            }
            adw_status_page_set_title(empty.opaque, escapeMarkup(title))
            adw_status_page_set_description(empty.opaque, escapeMarkup(description))
            setClass(empty, "error-state", { if case .error = status { return true }; return false }())
            gtk_stack_set_visible_child_name(stack, "empty")
            return
        }
        gtk_stack_set_visible_child_name(stack, "cards")
        setVisible(cardTips, c.selectedCard?.isUSBToken != true)
        setVisible(unblockTip, c.selectedCard?.certificate?.country != .romania)

        guard let card = c.selectedCard, let cert = card.certificate else {
            setVisible(certGroup, false)
            setVisible(pinGroup, false)
            return
        }
        setVisible(certGroup, true)
        setVisible(pinGroup, cert.supportsLinuxSavedPIN)
        let pinTitle: L10n.Key = cert.isIDPrime
            ? (cert.usesSignaturePIN ? .token_safenet_signature_pin_hint : .token_safenet_pin_hint)
            : cert.country == .romania ? .ro_signing_pin : .ui_pin
        adw_preferences_group_set_title(pinGroup.cast(), L10n.text(pinTitle))
        adw_preferences_group_set_title(certGroup.cast(), escapeMarkup(localized(.ui_certificate_for_value, cert.holder)))
        let summary = [cert.issuerName, cert.notAfter.map(Format.longDate)].compactMap { $0 }.joined(separator: " · ")
        adw_expander_row_set_subtitle(certificate.cast(), escapeMarkup(summary))
        setVisible(organizationRow, cert.organization != nil)
        adw_action_row_set_subtitle(organizationRow.cast(), escapeMarkup(cert.organization ?? ""))
        adw_action_row_set_subtitle(issuerRow.cast(), escapeMarkup(cert.issuerName))
        adw_action_row_set_subtitle(validRow.cast(), cert.notAfter.map(Format.longDate) ?? "—")
        adw_action_row_set_subtitle(serialRow.cast(), escapeMarkup(cert.serialDecimal))
        setVisible(sha1Row, !cert.isUSBToken)
        setVisible(sha256Row, cert.isUSBToken)
        if cert.isUSBToken { adw_action_row_set_subtitle(sha256Row.cast(), Format.fingerprint(cert.der.sha256().hexString)) }
        else { adw_action_row_set_subtitle(sha1Row.cast(), cert.sha1Hex) }
        adw_action_row_set_subtitle(readerRow.cast(), escapeMarkup(card.reader))

        let pinText: String
        // Demo's disabled vault is a global mode, not a problem or option for each card.
        if !c.isDemo, let problem = c.vaultProblem {
            pinText = problem
        } else {
            pinText = c.hasStoredPIN ? L10n.text(.ui_the_pin_is_saved_in_gnome_keyring) : L10n.text(.linux_pin_not_saved)
        }
        adw_preferences_row_set_title(pinRow.cast(), escapeMarkup(pinText))
        adw_action_row_set_subtitle(pinRow.cast(), cert.isUSBToken && !c.hasStoredPIN ? escapeMarkup(L10n.text(.token_save_on_sign_detail)) : "")
        setVisible(forget, c.hasStoredPIN)
        let account = cert.linuxPINCredentialID
        let replaceable = c.hasStoredPIN && account.map { SavedTokenPIN(id: $0)?.isNative ?? true } == true
        setVisible(replacePINRow, replaceable)
        setSensitive(replacePINRow, account.map(c.canReplaceSavedPIN) == true)
        setVisible(setPIN, !cert.isUSBToken && !c.isDemo && !c.hasStoredPIN && c.vaultProblem == nil)
        setSensitive(setPIN, !c.isSigning && !c.bridgeSigning && !c.identityCards.busy)
    }
}

/// "Probleme cu cardul?" (shown under the wallet and on the empty state).
private func tipsGroup() -> (group: Widget, unblock: Widget) {
    let tips = preferencesGroup(title: nil)
    let tipsList = boxedList()
    let disclosure = adw_expander_row_new()!
    adw_preferences_row_set_title(disclosure.cast(), L10n.text(.ui_card_problems))
    adw_expander_row_add_prefix(disclosure.cast(), image("help-browser-symbolic"))
    let tipRows: [(String, String, String)] = [
        (L10n.text(.ui_signing_fails_repeatedly), L10n.text(.ui_remove_and_reinsert_the_card_then_try_again), "view-refresh-symbolic"),
        (L10n.text(.ui_the_pin_is_not_retried_automatically), L10n.text(.ui_too_many_incorrect_attempts_block_the_card), "dialog-warning-symbolic"),
        (L10n.text(.linux_pin_blocked), L10n.text(.linux_pin_unblock_cev), "changes-prevent-symbolic"),
        (L10n.text(.linux_reader_missing), L10n.text(.ui_start_the_service_sudo_systemctl_enable_now_pcscd_socket_pcscd_and_libccid_packages),
         "auth-smartcard-symbolic"),
    ]
    var rows = [Widget]()
    for (title, subtitle, icon) in tipRows {
        let row = actionRow(title: title, subtitle: subtitle, icon: icon, subtitleSelectable: true)
        adw_expander_row_add_row(disclosure.cast(), row)
        rows.append(row)
    }
    gtk_list_box_append(tipsList.opaque, disclosure)
    groupAdd(tips, tipsList)
    return (tips, rows[2])
}
