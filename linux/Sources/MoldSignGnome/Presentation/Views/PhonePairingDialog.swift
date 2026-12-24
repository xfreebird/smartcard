import CAdwaita
import Foundation
import MoldSignKit

// Connecting a phone (PS-12, spec/phone-signer.md §3): a code to scan with the phone's camera, then six digits
// to type on the phone. The dialog only shows what the controller decided; closing it withdraws the code.

/// The connection dialog. Bluetooth is used while it is open, also when "Card reader" is chosen.
func presentPhonePairing(parent: Widget?, controller: AppController) {
    let dialog = adw_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.phone_pair_title))
    adw_dialog_set_content_width(dialog, 420)
    let toolbar = adw_toolbar_view_new()!
    adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)
    var view: PhonePairingContent? = PhonePairingContent(newCode: { controller.beginPhonePairing() })
    adw_toolbar_view_set_content(toolbar.opaque, view!.root)
    adw_dialog_set_child(dialog, toolbar)

    var closed = false
    let token = controller.observe {
        guard !closed, let pairing = controller.phonePairing else { return }
        if pairing.kind == .done {
            // Paired: the Sign page takes over ("‹phone› is connected").
            closed = true
            controller.toast?(localized(.phone_status_connected, pairing.phone))
            _ = adw_dialog_close(dialog)
            return
        }
        view?.show(pairing)
    }
    onSignal(dialog, "closed") {
        closed = true
        controller.unobserve(token)
        controller.endPhonePairing()
        view = nil
    }
    controller.beginPhonePairing()
    if let pairing = controller.phonePairing { view?.show(pairing) }
    adw_dialog_present(dialog, parent)
}

/// The body of the connection dialog; rebuilt only when what it shows changes.
final class PhonePairingContent {
    let root: Widget
    private let newCode: () -> Void
    private var shown: PhoneSignerPairingView?
    private var qr: QRCode?

    init(newCode: @escaping () -> Void) {
        self.newCode = newCode
        root = vbox(spacing: 14)
        margins(root, 24)
        gtk_widget_set_margin_top(root, 6)
        let waiting = gtk_spinner_new()!
        gtk_spinner_start(waiting.opaque)
        gtk_widget_set_halign(waiting, GTK_ALIGN_CENTER)
        gtk_widget_set_margin_top(waiting, 48)
        gtk_widget_set_margin_bottom(waiting, 48)
        append(root, waiting)
    }

    func show(_ pairing: PhoneSignerPairingView) {
        guard pairing != shown else { return }
        shown = pairing
        clearBox(root)
        switch pairing.kind {
        case .scan: scan(pairing)
        case .code: code(pairing)
        case .done: break
        case .expired: notice("alarm-symbolic", L10n.text(.phone_pair_expired), nil, offersNewCode: true)
        case .failed: notice("dialog-warning-symbolic", L10n.text(.phone_pair_failed), nil, offersNewCode: true)
        case .unavailable: notice("dialog-warning-symbolic", L10n.text(.phone_pair_unavailable), nil, offersNewCode: false)
        case .bluetoothOff:
            notice("bluetooth-disabled-symbolic", L10n.text(.phone_bluetooth_off), L10n.text(.phone_bluetooth_off_hint), offersNewCode: false)
        case .bluetoothDenied:
            notice("bluetooth-disabled-symbolic", L10n.text(.phone_bluetooth_denied), L10n.text(.phone_bluetooth_denied_hint), offersNewCode: false)
        case .noBluetooth:
            notice("bluetooth-disabled-symbolic", L10n.text(.phone_bluetooth_missing), L10n.text(.phone_bluetooth_missing_hint), offersNewCode: false)
        }
    }

    /// The code for the phone's camera, three steps, and that the computer is waiting.
    private func scan(_ pairing: PhoneSignerPairingView) {
        qr = pairing.url.flatMap { QRCode(text: $0.absoluteString) }
        let area = gtk_drawing_area_new()!
        gtk_drawing_area_set_content_width(area.cast(), 208)
        gtk_drawing_area_set_content_height(area.cast(), 208)
        setDrawFunc(area) { [weak self] cr, width, height in
            guard let code = self?.qr else { return }
            PhonePairingContent.draw(code, cr, Double(width), Double(height))
        }
        setAccessibleLabel(area, L10n.text(.phone_pair_qr_label))
        let tile = vbox(classes: ["pair-qr"], [area])
        gtk_widget_set_halign(tile, GTK_ALIGN_CENTER)
        append(root, tile)

        let steps = vbox(spacing: 8)
        for (index, text) in [L10n.text(.phone_pair_step_camera), L10n.text(.phone_pair_step_scan),
                              L10n.text(.phone_pair_step_confirm)].enumerated() {
            let number = label(String(index + 1), classes: ["pair-step-number"], xalign: 0.5)
            gtk_widget_set_valign(number, GTK_ALIGN_START)
            let line = label(text, wrap: true)
            gtk_widget_set_hexpand(line, 1)
            append(steps, hbox(spacing: 10, [number, line]))
        }
        append(root, steps)

        let spinner = gtk_spinner_new()!
        gtk_spinner_start(spinner.opaque)
        let waiting = hbox(spacing: 8, [spinner, label(L10n.text(.phone_pair_waiting), classes: ["dim-label"])])
        gtk_widget_set_halign(waiting, GTK_ALIGN_CENTER)
        append(root, waiting)
        let privacy = label(L10n.text(.phone_pair_privacy), classes: ["dim-label", "caption"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(privacy.opaque, GTK_JUSTIFY_CENTER)
        append(root, privacy)
    }

    /// The six digits the owner types on the phone.
    private func code(_ pairing: PhoneSignerPairingView) {
        let title = label(localized(.phone_pair_code_title, pairing.phone), classes: ["title-3"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(title.opaque, GTK_JUSTIFY_CENTER)
        gtk_widget_set_margin_top(title, 18)
        let digits = label(pairing.spacedCode, classes: ["pair-code"], xalign: 0.5, selectable: false)
        gtk_widget_set_margin_top(digits, 6)
        gtk_widget_set_margin_bottom(digits, 6)
        // Read digit by digit, not as one number.
        setAccessibleLabel(digits, pairing.code.map(String.init).joined(separator: " "))
        let body = label(L10n.text(.phone_pair_code_body), classes: ["dim-label"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(body.opaque, GTK_JUSTIFY_CENTER)
        for widget in [title, digits, body] { append(root, widget) }
        if let left = pairing.attemptsLeft {
            let wrong = label(localized(.phone_pair_code_wrong, String(left)), classes: ["warning"], xalign: 0.5, wrap: true)
            gtk_label_set_justify(wrong.opaque, GTK_JUSTIFY_CENTER)
            append(root, wrong)
            announce(root, localized(.phone_pair_code_wrong, String(left)))
        }
        let bottom = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
        gtk_widget_set_size_request(bottom, -1, 12)
        append(root, bottom)
    }

    private func notice(_ icon: String, _ title: String, _ hint: String?, offersNewCode: Bool) {
        let picture = image(icon, size: 48, classes: ["dim-label"])
        gtk_widget_set_margin_top(picture, 24)
        append(root, picture)
        let heading = label(title, classes: ["title-3"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(heading.opaque, GTK_JUSTIFY_CENTER)
        append(root, heading)
        if let hint {
            let body = label(hint, classes: ["dim-label"], xalign: 0.5, wrap: true)
            gtk_label_set_justify(body.opaque, GTK_JUSTIFY_CENTER)
            append(root, body)
        }
        if offersNewCode {
            let again = button(L10n.text(.phone_pair_new_code), classes: ["pill", "suggested-action"]) { [newCode] in newCode() }
            gtk_widget_set_halign(again, GTK_ALIGN_CENTER)
            gtk_widget_set_margin_top(again, 6)
            append(root, again)
        }
        let bottom = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
        gtk_widget_set_size_request(bottom, -1, 18)
        append(root, bottom)
        announce(root, title)
    }

    /// Black modules on white with the quiet zone, on whole pixels so a camera sees sharp edges.
    static func draw(_ code: QRCode, _ cr: OpaquePointer, _ width: Double, _ height: Double) {
        let modules = Double(code.size + 2 * QRCode.quietZone)
        let scale = max(1, (min(width, height) / modules).rounded(.down))
        let side = scale * modules
        let left = ((width - side) / 2).rounded(.down), top = ((height - side) / 2).rounded(.down)
        cairo_set_source_rgb(cr, 1, 1, 1)
        cairo_rectangle(cr, 0, 0, width, height)
        cairo_fill(cr)
        cairo_set_source_rgb(cr, 0, 0, 0)
        for (y, row) in code.modules.enumerated() {
            for (x, dark) in row.enumerated() where dark {
                cairo_rectangle(cr, left + Double(x + QRCode.quietZone) * scale, top + Double(y + QRCode.quietZone) * scale, scale, scale)
            }
        }
        cairo_fill(cr)
    }
}

/// Preferences › Phone for signing: the paired phones, each with "Forget", and how to connect one.
func presentPhoneSettings(parent: Widget, controller: AppController) {
    let dialog = adw_preferences_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.phone_settings_title))
    adw_dialog_set_content_width(dialog, 540)
    adw_dialog_set_content_height(dialog, 360)
    let page = adw_preferences_page_new()!
    let phones = preferencesGroup(title: nil, description: L10n.text(.phone_intro_body))
    let list = boxedList()
    groupAdd(phones, list)
    let connect = button("", classes: ["pill"]) {
        // One dialog at a time: the connection code replaces this list.
        _ = adw_dialog_close(dialog)
        presentPhonePairing(parent: parent, controller: controller)
    }
    gtk_widget_set_halign(connect, GTK_ALIGN_CENTER)
    gtk_widget_set_margin_top(connect, 18)
    groupAdd(phones, connect)
    adw_preferences_page_add(page.cast(), phones.cast())
    adw_preferences_dialog_add(dialog.cast(), page.cast())

    var key: String?
    var previous: PhoneCardSelection?
    let render = {
        let paired = controller.phone.phones
        let live = PhoneCardSelection(controller)
        let busy = controller.isSigning || controller.bridgeSigning || controller.identityCards.busy || controller.phone.stage != nil
        let next = paired.map { "\($0.id)\($0.name)" }.joined(separator: "|") + "\(busy)"
        guard next != key || previous != live else { return }
        previous = live
        key = next
        setSensitive(connect, !busy)
        clearList(list)
        for phone in paired {
            let forget = iconButton("user-trash-symbolic", tooltip: localized(.phone_menu_forget, phone.name), classes: ["flat", "error"]) {
                controller.forgetPhone(phone)
            }
            setSensitive(forget, !busy)
            gtk_list_box_append(list.opaque, actionRow(title: phone.name,
                subtitle: localized(.phone_settings_paired, Format.longDate(phone.pairedAt)), icon: "phone-symbolic", suffix: [forget]))
            if let live, live.session.phoneKey == phone.key {
                let suffix = live.action.map { action in
                    button(action.fullTitle) { showPhoneDetails(parent: parent, controller: controller, selection: live) }
                }
                let row = actionRow(title: live.certificate.holder,
                    subtitle: live.action == nil ? L10n.text(.card_phone_no_import) : L10n.text(.identity_title),
                    icon: "auth-smartcard-symbolic", suffix: suffix.map { [$0] } ?? [])
                setSensitive(row, !busy)
                gtk_list_box_append(list.opaque, row)
            }
        }
        if paired.isEmpty {
            gtk_list_box_append(list.opaque, actionRow(title: L10n.text(.phone_settings_none), icon: "phone-symbolic"))
        }
        gtk_button_set_label(connect.cast(), L10n.text(paired.isEmpty ? .phone_connect_action : .phone_menu_another))
    }
    let token = controller.observe(render)
    render()
    onSignal(dialog, "closed") { controller.unobserve(token) }
    adw_dialog_present(dialog, parent)
}
