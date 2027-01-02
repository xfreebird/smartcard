import CAdwaita
import Foundation
import MoldSignKit

/// Sign page while "Phone" is chosen (PS-12, spec/phone-signer.md): the card that is on the phone, where a
/// reader's card would be, one status line and at most one action. The PIN is typed on the phone; nothing here
/// asks for it.
final class PhonePanel {
    let root: Widget
    /// "Connect a phone…" / "Connect another phone…".
    var onConnect: (() -> Void)?

    private let controller: AppController
    private let inSettings: Bool
    private var selection: PhoneCardSelection?
    private let card = gtk_drawing_area_new()!
    private let cardFrame = gtk_overlay_new()!
    private let identity = CardIdentityOverlay()
    private let placeholder: Widget
    private let placeholderFrame = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
    private let placeholderIcon: Widget
    private let placeholderTitle: Widget
    private let placeholderCaption: Widget
    private let connect: Widget
    private let statusRow: Widget
    private let spinner = gtk_spinner_new()!
    private let dot = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)!
    private let status = label("", classes: ["phone-status"], xalign: 0.5, wrap: true)
    private let hint = label("", classes: ["dim-label", "caption"], xalign: 0.5, wrap: true)
    private let options = gtk_menu_button_new()!
    private let optionsList = vbox(spacing: 4)
    private let popover = gtk_popover_new()!

    private var content: PhonePanelContent?
    private var optionsKey: String?
    private var compact = false

    init(controller: AppController, inSettings: Bool = false) {
        self.controller = controller
        self.inSettings = inSettings

        addClasses(card, ["phone-card"])
        gtk_widget_set_halign(cardFrame, GTK_ALIGN_CENTER)
        gtk_overlay_set_child(cardFrame.opaque, card)
        identity.attach(to: cardFrame, insideWallet: false)

        placeholderIcon = image("phone-symbolic", size: 40, classes: ["dim-label"])
        placeholderTitle = label("", classes: ["placeholder-title"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(placeholderTitle.opaque, GTK_JUSTIFY_CENTER)
        placeholderCaption = label("", classes: ["placeholder-caption"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(placeholderCaption.opaque, GTK_JUSTIFY_CENTER)
        gtk_label_set_lines(placeholderCaption.opaque, 3)
        gtk_label_set_ellipsize(placeholderCaption.opaque, PANGO_ELLIPSIZE_END)
        connect = button(L10n.text(.phone_connect_action), classes: ["pill", "suggested-action"]) {}
        gtk_widget_set_halign(connect, GTK_ALIGN_CENTER)
        gtk_widget_set_margin_top(connect, 6)
        let inside = vbox(spacing: 4, [placeholderIcon, placeholderTitle, placeholderCaption, connect])
        gtk_widget_set_valign(inside, GTK_ALIGN_CENTER)
        gtk_widget_set_margin_start(inside, 16)
        gtk_widget_set_margin_end(inside, 16)
        // The frame alone gives the size (a card's footprint); the text is laid over it and wraps inside.
        let overlay = gtk_overlay_new()!
        gtk_overlay_set_child(overlay.opaque, placeholderFrame)
        gtk_overlay_add_overlay(overlay.opaque, inside)
        placeholder = overlay
        addClasses(placeholder, ["phone-placeholder"])
        gtk_widget_set_halign(placeholder, GTK_ALIGN_CENTER)

        addClasses(dot, ["status-dot"])
        gtk_widget_set_valign(dot, GTK_ALIGN_CENTER)
        gtk_label_set_justify(status.opaque, GTK_JUSTIFY_CENTER)
        gtk_label_set_justify(hint.opaque, GTK_JUSTIFY_CENTER)
        gtk_label_set_max_width_chars(hint.opaque, 52)

        gtk_menu_button_set_icon_name(options.opaque, "view-more-symbolic")
        addClasses(options, ["flat", "circular"])
        gtk_widget_set_tooltip_text(options, L10n.text(.phone_options))
        setAccessibleLabel(options, L10n.text(.phone_options))
        margins(optionsList, 8)
        gtk_popover_set_child(popover.cast(), optionsList)
        gtk_menu_button_set_popover(options.opaque, popover.cast())

        statusRow = hbox(spacing: 8, [spinner, dot, status, options])
        gtk_widget_set_halign(statusRow, GTK_ALIGN_CENTER)

        // The same room around the card as in the wallet, so the page keeps its height between sources.
        let top = vbox(spacing: 0, [cardFrame, placeholder])
        gtk_widget_set_margin_top(top, CardItem.margin.top + 12)
        gtk_widget_set_margin_bottom(top, CardItem.margin.bottom)
        root = vbox(spacing: 4, [top, statusRow, hint])
        gtk_widget_set_margin_start(root, 12)
        gtk_widget_set_margin_end(root, 12)
        gtk_widget_set_margin_bottom(root, 6)

        setDrawFunc(card) { [weak self] cr, width, height in
            guard let self, let face = self.content?.face else { return }
            let font = pango_context_get_font_description(gtk_widget_get_pango_context(self.card))
            CardArt.drawIDCard(cr, width: Double(width), height: Double(height), face: face, font: font)
        }
        onSignal(identity.button, "clicked") { [weak self] in
            guard let self, self.controller.usesPhone || self.inSettings,
                  let parent = gtk_widget_get_root(self.root)?.widget else { return }
            if self.controller.isDemo {
                showIdentityDetails(parent: parent, controller: self.controller, usingPhone: true)
            } else if let selection = self.selection {
                showPhoneDetails(parent: parent, controller: self.controller, selection: selection)
            }
        }
        onSignal(connect, "clicked") { [weak self] in self?.onConnect?() }
        setCompact(false)
        controller.observe { [weak self] in self?.render() }
        render()
    }

    func setCompact(_ on: Bool) {
        compact = on
        identity.resize(compact: on)
        let size = on ? CardArt.compact : CardArt.large
        gtk_drawing_area_set_content_width(card.cast(), size.width)
        gtk_drawing_area_set_content_height(card.cast(), size.height)
        gtk_widget_set_size_request(placeholderFrame, size.width, size.height)
        setClass(card, "compact", on)
        setClass(placeholder, "compact", on)
        gtk_image_set_pixel_size(placeholderIcon.opaque, on ? 28 : 40)
        content = nil
        render()
    }

    private func render() {
        let c = controller
        guard c.usesPhone || inSettings else {
            selection = nil
            identity.display(c, id: nil, selected: false)
            content = nil
            return
        }
        let panel = c.phonePanel
        var next = PhonePanelContent(panel: panel, stage: c.phone.stage, busy: c.isSigning, changingPIN: c.isChangingPIN)
        selection = panel.kind == .connected ? PhoneCardSelection(c) : nil
        if c.isDemo {
            let id = panel.kind == .connected && panel.token == nil ? panel.certificate?.sha1Hex : nil
            next.face?.documentExpiry = id.flatMap { c.identityCards.expiry(for: $0) }
            next.face?.reservesDetails = id != nil
            identity.display(c, id: id, selected: true)
        } else {
            let document = selection.flatMap { selected -> IdentityDocument? in
                guard selected.action == .view else { return nil }
                if selected.certificate.country == .romania {
                    guard let images = c.identityCards.ceiImages, images.certificate.der == selected.certificate.der else { return nil }
                    return images.document
                }
                return (c.identityCards.shared(on: selected.session) ?? c.identityCards.preview(selected.certificate.sha1Hex))?.document
            }
            next.face?.documentExpiry = document.map { CardDates.display($0.expiryDate, birth: false) }
            next.face?.reservesDetails = selection?.action != nil
            identity.show(action: selection?.action, portrait: document?.portrait,
                          enabled: selection?.canOpen(c) == true, decode: identityTexture)
            if let selection, !c.isSigning, !c.bridgeSigning, c.phone.stage == nil {
                if selection.action == .importPhone {
                    next.hint = L10n.text(selection.certificate.country == .romania ? .ro_phone_images : .phone_preview_hint)
                }
                if selection.action == nil { next.hint = L10n.text(.card_phone_no_import) }
            }
        }
        renderOptions()
        setSensitive(options, !c.isSigning)
        guard next != content else { return }
        content = next

        let hasCard = next.face != nil
        setVisible(cardFrame, hasCard)
        setVisible(placeholder, !hasCard)
        setClass(card, "away", next.away)
        gtk_widget_queue_draw(card)

        // Without a card the placeholder says it; with one, the line under the card does.
        gtk_image_set_from_icon_name(placeholderIcon.opaque, next.icon)
        // A compact card has room for the words and the button, not for the picture too.
        setVisible(placeholderIcon, !(compact && next.offersConnect))
        setLabel(placeholderTitle, next.title)
        setLabel(placeholderCaption, next.hint)
        setVisible(connect, next.offersConnect)
        let line = hasCard ? next.title : next.placeholderStatus
        setLabel(status, line)
        setVisible(status, !line.isEmpty)
        setLabel(hint, hasCard ? next.hint : "")
        setVisible(hint, hasCard && !next.hint.isEmpty)

        let working = next.indicator == .working
        setVisible(spinner, working)
        if working { gtk_spinner_start(spinner.opaque) } else { gtk_spinner_stop(spinner.opaque) }
        var light: StatusLight.Light?
        if case .light(let value) = next.indicator { light = value }
        setVisible(dot, light != nil)
        for name in ["ready", "reader", "busy", "error"] { setClass(dot, name, light?.rawValue == name) }
        setVisible(options, next.offersOptions)
        setVisible(statusRow, hasCard || next.offersOptions)

        setAccessibleLabel(hasCard ? card : placeholder, next.label)
        // The stage changes while the owner looks at the phone: say it.
        if working { announce(root, next.title) }
    }

    /// "Connect another phone…" and one "Forget ‹name›" per paired phone.
    private func renderOptions() {
        let phones = controller.phone.phones
        let key = phones.map { "\($0.id)\($0.name)" }.joined(separator: "|")
        guard key != optionsKey else { return }
        optionsKey = key
        clearBox(optionsList)
        let another = button(L10n.text(.phone_menu_another), classes: ["flat"]) { [weak self] in
            guard let self else { return }
            gtk_popover_popdown(self.popover.cast())
            self.onConnect?()
        }
        append(optionsList, another)
        for phone in phones {
            append(optionsList, button(localized(.phone_menu_forget, phone.name), classes: ["flat", "error"]) { [weak self] in
                guard let self else { return }
                gtk_popover_popdown(self.popover.cast())
                self.controller.forgetPhone(phone)
            })
        }
    }
}
