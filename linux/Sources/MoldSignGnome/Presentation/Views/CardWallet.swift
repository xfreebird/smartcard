import CAdwaita
import Foundation

/// A native swipe carousel. The Sign page can also browse disconnected
/// accounts. Management and the bridge keep their own live reader selection.
final class CardWallet {
    let root: Widget
    private let controller: AppController
    private let opensDetailsOnSelectedCard: Bool
    private let stack: OpaquePointer
    private let carousel: Widget
    private let previousButton: Widget
    private let nextButton: Widget
    private let pageDots: Widget
    /// The rows under the card keep their height whatever is inserted or chosen, so the page does not move.
    private let below = OpaquePointer(gtk_stack_new()!)
    private let guidance: Widget
    private let certificatePicker = gtk_drop_down_new(nil, nil)!
    private var choiceKey: String?
    private struct CertificateChoice {
        let der: Data
        let holder: String
        let expiry: String?
        let fingerprint: String
        /// The closed control has one line; the list shows the whole fingerprint.
        let shortFingerprint: String
    }
    private var choices = [CertificateChoice]()
    private var updatingChoice = false
    private let placeholder: PlaceholderCard
    private let popover: Widget
    private var items = [CardItem]()
    private var dots = [Widget]()
    private var pages = [SigningWallet.Page]()
    private var compact = false
    private var rendering = false
    private var aligning = false
    private var lastSelected: String?

    /// Reader whose context menu is open.
    private var menuReader: String?
    private let selectAction: OpaquePointer    // "s": "Semnează cu …" in the context menu
    private let rereadAction: OpaquePointer    // the context-menu card
    private let changePINAction: OpaquePointer
    private let tokenPINHelpAction: OpaquePointer
    private let newPINWithPUKAction: OpaquePointer    // a stub: never enabled
    private let savePINAction: OpaquePointer
    private let replacePINAction: OpaquePointer
    private let deletePINAction: OpaquePointer
    private var menuPINChangeTarget: AppController.PINChangeTarget?
    private var menuTokenPINHelp: SavedTokenPIN?
    private var changePIN: ChangePINDialog?

    init(controller: AppController, opensDetailsOnSelectedCard: Bool = true) {
        self.controller = controller
        self.opensDetailsOnSelectedCard = opensDetailsOnSelectedCard

        placeholder = PlaceholderCard()
        gtk_widget_set_halign(placeholder.root, GTK_ALIGN_CENTER)
        gtk_widget_set_margin_top(placeholder.root, CardItem.margin.top)
        gtk_widget_set_margin_bottom(placeholder.root, CardItem.margin.bottom)

        stack = OpaquePointer(gtk_stack_new()!)
        gtk_stack_set_transition_type(stack, GTK_STACK_TRANSITION_TYPE_CROSSFADE)
        gtk_stack_set_vhomogeneous(stack, 0)
        gtk_stack_set_interpolate_size(stack, 1)
        carousel = adw_carousel_new()!
        setAccessibleLabel(carousel, L10n.text(.linux_signing_card))
        adw_carousel_set_allow_mouse_drag(carousel.opaque, 1)
        adw_carousel_set_allow_scroll_wheel(carousel.opaque, 0)
        adw_carousel_set_reveal_duration(carousel.opaque, 0)
        gtk_widget_set_overflow(carousel, GTK_OVERFLOW_HIDDEN)
        let cardOverlay = gtk_overlay_new()!
        gtk_overlay_set_child(cardOverlay.opaque, carousel)
        previousButton = gtk_button_new_from_icon_name("go-previous-symbolic")!
        nextButton = gtk_button_new_from_icon_name("go-next-symbolic")!
        for (button, alignment, title) in [(previousButton, GTK_ALIGN_START, L10n.text(.ui_previous_card)),
                                            (nextButton, GTK_ALIGN_END, L10n.text(.ui_next_card))] {
            addClasses(button, ["circular", "card-disclosure"])
            gtk_widget_set_halign(button, alignment)
            gtk_widget_set_valign(button, GTK_ALIGN_CENTER)
            gtk_widget_set_margin_start(button, 8)
            gtk_widget_set_margin_end(button, 8)
            gtk_widget_set_size_request(button, 32, 32)
            setAccessibleLabel(button, title)
            setVisible(button, false)
            gtk_overlay_add_overlay(cardOverlay.opaque, button)
        }
        let clamp = adw_clamp_new()!
        adw_clamp_set_maximum_size(clamp.opaque, 484)
        adw_clamp_set_tightening_threshold(clamp.opaque, 444)
        adw_clamp_set_child(clamp.opaque, cardOverlay)
        gtk_stack_add_named(stack, clamp, "cards")
        gtk_stack_add_named(stack, placeholder.root, "placeholder")

        pageDots = hbox(spacing: 0)
        gtk_widget_set_halign(pageDots, GTK_ALIGN_CENTER)
        let dotsRow = gtk_overlay_new()!
        let dotSpace = label("●", classes: ["wallet-dot"], xalign: 0.5)
        gtk_widget_set_opacity(dotSpace, 0)
        setAccessibleState(dotSpace, GTK_ACCESSIBLE_STATE_HIDDEN, true)
        gtk_overlay_set_child(dotsRow.opaque, dotSpace)
        gtk_overlay_add_overlay(dotsRow.opaque, pageDots)
        gtk_overlay_set_measure_overlay(dotsRow.opaque, pageDots, 1)
        gtk_widget_set_margin_top(dotsRow, 2)
        gtk_widget_set_margin_bottom(dotsRow, 2)
        guidance = label(L10n.text(.linux_wallet_insert), classes: ["dim-label"], xalign: 0.5, wrap: true)
        gtk_widget_set_valign(guidance, GTK_ALIGN_START)
        gtk_widget_set_halign(certificatePicker, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(certificatePicker, GTK_ALIGN_START)
        gtk_widget_set_margin_top(certificatePicker, 6)
        gtk_widget_set_size_request(certificatePicker, CardArt.large.width, 38)
        gtk_stack_set_vhomogeneous(below, 1)
        for (name, child) in [("none", vbox()), ("guidance", guidance), ("certificate", certificatePicker)] {
            gtk_stack_add_named(below, child, name)
        }
        root = vbox(spacing: 0, classes: ["wallet"], [stack.widget, dotsRow, below.widget])
        gtk_widget_set_margin_bottom(root, 6)

        // Context menu: actions live on the wallet (`wallet.*`); the popover is a child of `root`.
        let group = g_simple_action_group_new()!
        let stringType = g_variant_type_new("s")
        selectAction = g_simple_action_new("select", stringType)!
        g_variant_type_free(stringType)
        rereadAction = g_simple_action_new("reread", nil)!
        changePINAction = g_simple_action_new("change-pin", nil)!
        tokenPINHelpAction = g_simple_action_new("token-pin-help", nil)!
        newPINWithPUKAction = g_simple_action_new("new-pin-puk", nil)!
        g_simple_action_set_enabled(newPINWithPUKAction, 0)
        savePINAction = g_simple_action_new("save-pin", nil)!
        replacePINAction = g_simple_action_new("change-saved-pin", nil)!
        deletePINAction = g_simple_action_new("delete-pin", nil)!
        g_action_map_add_action(group.opaque, selectAction)
        g_action_map_add_action(group.opaque, rereadAction)
        g_action_map_add_action(group.opaque, changePINAction)
        g_action_map_add_action(group.opaque, tokenPINHelpAction)
        g_action_map_add_action(group.opaque, newPINWithPUKAction)
        g_action_map_add_action(group.opaque, savePINAction)
        g_action_map_add_action(group.opaque, replacePINAction)
        g_action_map_add_action(group.opaque, deletePINAction)
        gtk_widget_insert_action_group(root, "wallet", group.opaque)
        g_object_unref(group.raw)
        popover = gtk_popover_menu_new_from_model(nil)!
        gtk_widget_set_parent(popover, root)

        onSignal(carousel, "notify::position") { [weak self] _ in self?.fadeNeighbours() }
        onCarouselPageChanged(carousel) { [weak self] index in
            guard let self, !self.rendering, !self.aligning, self.pages.indices.contains(index),
                  self.pages[index].key != self.lastSelected else { return }
            self.select(index)
        }
        onSignal(previousButton, "clicked") { [weak self] in self?.selectAdjacent(-1) }
        onSignal(nextButton, "clicked") { [weak self] in self?.selectAdjacent(1) }
        for menu in [false, true] {
            let factory = gtk_signal_list_item_factory_new()!
            onSignal(factory, "bind") { [weak self] raw in
                guard let self, let item = OpaquePointer(raw) else { return }
                let index = Int(gtk_list_item_get_position(item))
                guard index <= self.choices.count else { return }
                let choice = index == 0 ? nil : self.choices[index - 1]
                gtk_list_item_set_child(item, Self.certificateView(choice, menu: menu))
            }
            if menu { gtk_drop_down_set_list_factory(certificatePicker.opaque, factory) }
            else { gtk_drop_down_set_factory(certificatePicker.opaque, factory) }
            g_object_unref(factory.raw)
        }
        onSignal(certificatePicker, "notify::selected") { [weak self] _ in
            guard let self, !self.updatingChoice, self.canNavigate, let key = self.choiceKey,
                  case .reader(let selected) = self.wallet.selected, selected.key == key else { return }
            let index = Int(gtk_drop_down_get_selected(self.certificatePicker.opaque))
            guard index <= self.choices.count else { return }
            self.controller.selectCertificate(index == 0 ? nil : self.choices[index - 1].der, on: key)
        }

        onSignal(selectAction, "activate") { [weak self] value in
            guard let self, let value, self.canNavigate else { return }
            let reader = String(cString: g_variant_get_string(OpaquePointer(value), nil))
            self.controller.selectCard(reader)
        }
        onSignal(rereadAction, "activate") { [weak self] _ in
            guard let self, self.canNavigate, let reader = self.menuReader else { return }
            self.controller.rereadCard(reader: reader)
        }

        onSignal(changePINAction, "activate") { [weak self] _ in
            guard let self, self.changePIN == nil, let target = self.menuPINChangeTarget,
                  self.menuReader == self.controller.selectedCard?.reader,
                  target == self.controller.pinChangeTarget, self.controller.canChangePIN(for: target) else { return }
            gtk_popover_popdown(self.popover.cast())
            self.changePIN = ChangePINDialog(controller: self.controller, target: target, parent: self.root) { [weak self] in
                self?.changePIN = nil
            }
        }
        // A token's PIN is saved only after a signature proved it: say how.
        onSignal(savePINAction, "activate") { [weak self] _ in
            guard let self, self.canNavigate else { return }
            self.controller.toast?(L10n.text(.token_save_on_sign_detail))
        }
        onSignal(replacePINAction, "activate") { [weak self] _ in
            guard let self, self.canNavigate, let selected = self.menuTokenPINHelp,
                  self.menuReader == self.controller.selectedCard?.reader,
                  self.controller.certificate?.linuxPINCredentialID == selected.id else { return }
            gtk_popover_popdown(self.popover.cast())
            self.controller.replaceSavedPIN(account: selected.id)
        }
        onSignal(deletePINAction, "activate") { [weak self] _ in
            guard let self, self.canNavigate, let selected = self.menuTokenPINHelp,
                  self.menuReader == self.controller.selectedCard?.reader,
                  self.controller.certificate?.linuxPINCredentialID == selected.id,
                  let parent = gtk_widget_get_root(self.root)?.widget else { return }
            gtk_popover_popdown(self.popover.cast())
            confirmTokenPINDeletion(parent: parent, controller: self.controller, account: selected.id)
        }
        onSignal(tokenPINHelpAction, "activate") { [weak self] _ in
            guard let self, self.canNavigate, let selected = self.menuTokenPINHelp,
                  self.menuReader == self.controller.selectedCard?.reader,
                  self.controller.certificate?.linuxPINCredentialID == selected.id,
                  let parent = gtk_widget_get_root(self.root)?.widget else { return }
            gtk_popover_popdown(self.popover.cast())
            presentTokenPINHelp(parent: parent, controller: self.controller, selected: selected)
        }

        let keys = gtk_event_controller_key_new()!
        onKeyPressed(keys) { [weak self] keyval, modifiers in self?.keyPressed(keyval, modifiers) ?? false }
        gtk_widget_add_controller(root, keys)

        // the placeholders follow light/dark (the ID-card face has fixed colors); the style manager outlives
        // this wallet's widgets (card dialogs come and go), so the handler goes with them.
        if let manager = adw_style_manager_get_default() {
            let handler = onSignal(manager, "notify::dark") { [weak self] _ in self?.placeholder.redraw() }
            onSignal(root, "destroy") { g_signal_handler_disconnect(manager.raw, handler) }
        }

        controller.observe { [weak self] in self?.render() }
    }

    /// Narrow windows use compact cards.
    func setCompact(_ on: Bool) {
        guard on != compact else { return }
        compact = on
        items.forEach { $0.setCompact(on) }
        placeholder.setCompact(on)
        render()
    }

    // MARK: - Rendering

    private var wallet: SigningWallet {
        opensDetailsOnSelectedCard ? controller.signingWallet
            : SigningWallet(readers: controller.cards, active: controller.selectedCard)
    }

    private var canNavigate: Bool {
        !controller.isSigning && !controller.bridgeSigning && !controller.identityCards.busy
            && (!opensDetailsOnSelectedCard || !controller.usesPhone)
    }

    private func render() {
        rendering = true
        defer { rendering = false }
        let state = wallet
        if case .reader(let card) = state.selected { renderCertificatePicker(card) }
        else { renderCertificatePicker(nil) }
        let rebuildNeeded = pages.map(\.key) != state.pages.map(\.key)
        pages = state.pages
        if rebuildNeeded {
            rebuild()
            if !pages.isEmpty { alignAfterLayout() }
        }
        let multiple = pages.count > 1
        for widget in [pageDots, previousButton, nextButton] { setVisible(widget, multiple) }
        if case .saved = state.selected { gtk_stack_set_visible_child_name(below, "guidance") }
        else { gtk_stack_set_visible_child_name(below, choiceKey == nil ? "none" : "certificate") }
        guard let selected = state.selected, let current = pages.firstIndex(of: selected) else {
            lastSelected = nil
            placeholder.show(content: .init(status: controller.status), retry: { [weak self] in self?.controller.retryCard() })
            gtk_stack_set_visible_child_name(stack, "placeholder")
            return
        }

        gtk_stack_set_visible_child_name(stack, "cards")
        let enabled = canNavigate
        if !enabled { gtk_popover_popdown(popover.cast()) }
        setSensitive(previousButton, enabled && current > 0)
        setSensitive(nextButton, enabled && current + 1 < pages.count)
        adw_carousel_set_interactive(carousel.opaque, !aligning && enabled && multiple ? 1 : 0)
        let directory = controller.identityCards
        let accounts = Dictionary(grouping: pages.compactMap(\.account), by: { $0 })
        for (index, page) in pages.enumerated() {
            let active = index == current
            let item = items[index]
            let details = active ? page.details(in: directory) : nil
            let cei = active && directory.ceiImages?.certificate.sha1Hex == page.account ? directory.ceiImages : nil
            var action: CardIdentityOverlay.Action?
            if active, let id = page.account {
                if details != nil || cei != nil { action = .view }
                else if directory.isRomanian(id) ? directory.hasCeiCopies(id) : directory.hasSaved(for: id) { action = .unlock }
                else if case .reader = page { action = .read }
            }
            let busy = active && (controller.isSigning || controller.bridgeSigning)
            var content = page.content(index: index, count: pages.count, busy: busy, changingPIN: active && controller.isChangingPIN, selected: active, details: details, cei: cei)
            if case .saved(let id) = page { content.face.isRomanian = directory.isRomanian(id) }
            content.face.documentExpiry = (cei?.document ?? details?.document).map { CardDates.display($0.expiryDate, birth: false) }
            content.face.reservesDetails = action != nil
            if let account = page.account, accounts[account]?.count ?? 0 > 1 {
                content.label += ", " + item.reader
                content.tooltip = item.reader
            } else {
                content.face.carousel = opensDetailsOnSelectedCard
            }
            content.face.chosen = !opensDetailsOnSelectedCard && active && multiple
            content.expanded = !opensDetailsOnSelectedCard && multiple
            item.update(content, enabled: enabled)
            item.identity.show(action: action, portrait: cei?.document?.portrait ?? details?.document.portrait, enabled: enabled, decode: identityTexture)
            if multiple {
                let dot = dots[index]
                setClass(dot, "accent", active)
                setClass(dot, "dim-label", !active)
                setAccessibleLabel(dot, content.label)
                setAccessibleState(dot, GTK_ACCESSIBLE_STATE_SELECTED, active)
                setSensitive(dot, enabled)
            }
            if active && lastSelected != nil && selected.key != lastSelected && gtk_widget_get_mapped(root) != 0 {
                announce(root, content.label)
            }
        }
        if !aligning && lastSelected != selected.key {
            adw_carousel_scroll_to(carousel.opaque, items[current].root, gtk_widget_get_mapped(root))
        }
        lastSelected = selected.key
        fadeNeighbours()
    }

    /// The face already names the selected holder and expiry. Only the menu needs to repeat them.
    private static func certificateView(_ choice: CertificateChoice?, menu: Bool) -> Widget {
        if menu, let choice {
            let title = label(choice.holder, classes: ["heading"])
            gtk_label_set_ellipsize(title.opaque, PANGO_ELLIPSIZE_END)
            gtk_label_set_max_width_chars(title.opaque, 36)
            let subtitle = label(Format.fingerprint(choice.fingerprint), classes: ["caption", "monospace"], wrap: true)
            gtk_label_set_max_width_chars(subtitle.opaque, 36)
            let expiry = choice.expiry.map { label($0, classes: ["caption"]) }
            return vbox(spacing: 3, [title, expiry, subtitle].compactMap { $0 })
        }
        let value = choice.map { "SHA-256  " + $0.shortFingerprint } ?? L10n.text(.token_choose_certificate)
        let title = label(value, classes: choice == nil ? [] : ["monospace"])
        gtk_label_set_single_line_mode(title.opaque, 1)
        gtk_label_set_ellipsize(title.opaque, PANGO_ELLIPSIZE_END)
        gtk_widget_set_hexpand(title, 1)
        let row = hbox(spacing: 8, [image("security-high-symbolic", classes: ["accent"]), title])
        gtk_widget_set_tooltip_text(row, choice.map { Format.fingerprint($0.fingerprint) } ?? value)
        return row
    }

    /// Row zero is a prompt. GTK initially selects the first model entry, which must never authorize a certificate.
    private func renderCertificatePicker(_ card: CardSlot?) {
        updatingChoice = true
        defer { updatingChoice = false }
        guard let card, !card.certificateChoices.isEmpty else {
            if choiceKey != nil {
                choiceKey = nil
                choices.removeAll()
                gtk_drop_down_set_model(certificatePicker.opaque, nil)
            }
            return
        }
        let ders = card.certificateChoices.map(\.der)
        if choiceKey != card.key || choices.map(\.der) != ders {
            choiceKey = card.key
            choices = card.certificateChoices.map {
                CertificateChoice(der: $0.der, holder: [$0.holder, $0.organizationName].compactMap { $0 }.joined(separator: " · "), expiry: $0.notAfter.map(Format.tokenDate),
                                  fingerprint: $0.der.sha256().hexString, shortFingerprint: card.fingerprint($0))
            }
            let labels = [L10n.text(.token_choose_certificate)] + card.certificateChoices.map(card.certificateLabel)
            withCStringArray(labels) { strings in
                let model = gtk_string_list_new(strings)!
                gtk_drop_down_set_model(certificatePicker.opaque, model.opaque)
                g_object_unref(model.raw)
            }
        }
        let selected = card.certificate.flatMap { ders.firstIndex(of: $0.der) }.map { $0 + 1 } ?? 0
        gtk_drop_down_set_selected(certificatePicker.opaque, UInt32(selected))
        setAccessibleLabel(certificatePicker, card.certificate.map(card.certificateLabel) ?? L10n.text(.token_choose_certificate))
        gtk_widget_set_size_request(certificatePicker, compact ? CardArt.compact.width : CardArt.large.width, 38)
        setSensitive(certificatePicker, canNavigate)
    }

    /// New pages have no snap points until GTK allocates them. An early
    /// scroll can silently leave the wrong face over the selected reader.
    private func alignAfterLayout() {
        guard !aligning else { return }
        aligning = true
        gtk_widget_set_opacity(carousel, 0)
        afterLayout(carousel) { [weak self] in
            guard let self else { return }
            if let index = self.pages.firstIndex(where: { $0.key == self.lastSelected }) {
                adw_carousel_scroll_to(self.carousel.opaque, self.items[index].root, 0)
            }
            self.aligning = false
            gtk_widget_set_opacity(self.carousel, 1)
            adw_carousel_set_interactive(self.carousel.opaque, self.canNavigate && self.pages.count > 1 ? 1 : 0)
        }
    }

    private func fadeNeighbours() {
        let position = adw_carousel_get_position(carousel.opaque)
        for (index, item) in items.enumerated() {
            gtk_widget_set_opacity(item.root, 1 - min(1, abs(position - Double(index))) * 0.55)
        }
    }

    private func rebuild() {
        gtk_popover_popdown(popover.cast())
        menuReader = nil
        let previous = items
        items.removeAll()
        for item in previous { adw_carousel_remove(carousel.opaque, item.root) }
        for dot in dots { gtk_box_remove(pageDots.cast(), dot) }
        dots.removeAll()
        for (index, page) in pages.enumerated() {
            let reader: String
            if case .reader(let slot) = page { reader = slot.reader } else { reader = "" }
            let item = CardItem(reader: reader, compact: compact)
            gtk_widget_set_hexpand(item.root, 0)
            gtk_widget_set_halign(item.root, GTK_ALIGN_CENTER)
            onSignal(item.identity.button, "clicked") { [weak self] in self?.showDetails(index) }
            onSignal(item.button, "clicked") { [weak self] in self?.cardClicked(index) }
            if case .reader = page {
                item.onMenu = { [weak self, weak item] x, y in
                    guard let self, let item else { return }
                    self.openMenu(for: item, x: x, y: y)
                }
            }
            adw_carousel_append(carousel.opaque, item.root)
            items.append(item)
            if pages.count > 1 {
                let dot = gtk_button_new_with_label("●")!
                addClasses(dot, ["flat", "wallet-dot"])
                onSignal(dot, "clicked") { [weak self] in self?.select(index) }
                gtk_box_append(pageDots.cast(), dot)
                dots.append(dot)
            }
        }
    }

    private func select(_ index: Int) {
        guard canNavigate, pages.indices.contains(index), wallet.pages == pages else { return }
        if opensDetailsOnSelectedCard {
            controller.selectSigningPage(pages[index])
        } else if case .reader(let slot) = pages[index] {
            controller.selectCard(slot.reader)
        }
    }

    private func selectAdjacent(_ delta: Int) {
        guard let current = pages.firstIndex(where: { $0 == wallet.selected }) else { return }
        select(current + delta)
    }

    private func showDetails(_ index: Int) {
        guard canNavigate, pages.indices.contains(index), pages[index] == wallet.selected,
              let id = pages[index].account, let parent = gtk_widget_get_root(root)?.widget else { return }
        // The same badge opens what the card has: a Romanian card's photo and handwritten signature are read
        // with the number printed on it, a Moldovan card's details with the dates of the document.
        let directory = controller.identityCards
        let romanian: Bool
        switch pages[index] {
        case .reader(let slot): romanian = slot.certificate?.country == .romania
        case .saved: romanian = directory.isRomanian(id)
        }
        if romanian {
            if case .saved = pages[index] {
                guard directory.hasCeiCopies(id) || directory.ceiImages?.certificate.sha1Hex == id else { return }
            }
            presentRomanianImages(parent: parent.cast(), controller: controller, item: nil, account: id)
            return
        }
        if case .saved = pages[index] {
            guard controller.identityCards.hasSaved(for: id) || pages[index].details(in: controller.identityCards) != nil
            else { return }
        }
        IdentitySheet(controller, phone: false, id: id).present(parent, open: true)
    }

    private func cardClicked(_ index: Int) {
        guard canNavigate, pages.indices.contains(index) else { return }
        if pages[index] != wallet.selected {
            select(index)
        } else if opensDetailsOnSelectedCard {
            switch pages[index] {
            case .reader:
                _ = gtk_widget_activate_action_variant(root, "app.page", g_variant_new_string("card"))
            case .saved:
                select(index)
                showDetails(index)
            }
        }
    }

    // MARK: - Keyboard

    private func keyPressed(_ keyval: UInt32, _ modifiers: UInt32) -> Bool {
        guard let current = pages.firstIndex(where: { $0 == wallet.selected }) else { return false }
        let target: Int
        switch keyval {
        case 0xff67: return openMenuForFocusedCard()                 // Menu
        case 0xffc7 where modifiers & 1 != 0: return openMenuForFocusedCard()  // Shift+F10
        case 0xff51, 0xff96: target = current - 1                     // Left, KP_Left
        case 0xff53, 0xff98: target = current + 1                     // Right, KP_Right
        case 0xff50, 0xff95: target = 0                               // Home, KP_Home
        case 0xff57, 0xff9c: target = items.count - 1                 // End, KP_End
        default: return false
        }
        guard canNavigate, items.indices.contains(target) else { return true }
        select(target)
        gtk_widget_grab_focus(items[target].button)
        return true
    }

    private func openMenuForFocusedCard() -> Bool {
        guard let item = items.first(where: {
            gtk_widget_has_focus($0.button) != 0 || gtk_widget_has_focus($0.optionsButton) != 0
        }) else { return false }
        openMenu(for: item, x: nil, y: nil)
        return true
    }

    // MARK: - Context menu ("Recitește cardul", the other cards as "Semnează cu {holder}")

    private func openMenu(for item: CardItem, x: Double?, y: Double?) {
        guard canNavigate, !item.reader.isEmpty else { return }
        menuReader = item.reader
        let menu = g_menu_new()
        let this = g_menu_new()
        menuPINChangeTarget = item.reader == controller.selectedCard?.reader ? controller.pinChangeTarget : nil
        menuTokenPINHelp = item.reader == controller.selectedCard?.reader
            ? controller.certificate.flatMap { SavedTokenPIN($0) } : nil
        let slot = controller.cards.first { $0.reader == item.reader }
        let selected = item.reader == controller.selectedCard?.reader ? slot?.certificate : nil
        let again = g_menu_new()
        g_menu_append(again, L10n.text(.ui_read_the_card_again), "wallet.reread")
        if slot?.isUSBToken == true {
            // The same order as in the other apps.
            if selected?.isEPass2003 == true || selected?.isIDPrime == true {
                var change = L10n.text(.token_change_pin) + "…"
                if selected?.usesSignaturePIN == true { change += " — " + L10n.text(.token_change_signature_refused) }
                g_menu_append(this, change, "wallet.change-pin")
            }
            g_menu_append(this, L10n.text(.token_new_pin_with_puk_stub), "wallet.new-pin-puk")
            if let selected {
                let saved = slot?.hasStoredPIN == true
                    || controller.identityCards.tokenPINs.contains { $0.id == selected.linuxPINCredentialID }
                if saved, menuTokenPINHelp?.isNative == true {
                    g_menu_append(this, L10n.text(.saved_pin_change) + "…", "wallet.change-saved-pin")
                }
                g_menu_append(this, L10n.text(saved ? .ui_delete_the_saved_pin : .token_save_pin_menu),
                              saved ? "wallet.delete-pin" : "wallet.save-pin")
            }
            if menuTokenPINHelp != nil { g_menu_append(this, L10n.text(.token_pin_help), "wallet.token-pin-help") }
            g_menu_append_section(menu, nil, this?.cast())
            g_menu_append_section(menu, nil, again?.cast())
        } else {
            g_menu_append_section(menu, nil, again?.cast())
            if menuPINChangeTarget != nil {
                g_menu_append(this, L10n.text(.pin_change_title), "wallet.change-pin")
                g_menu_append(this, L10n.text(.token_new_pin_with_puk_stub), "wallet.new-pin-puk")
            }
            g_menu_append_section(menu, nil, this?.cast())
        }
        g_simple_action_set_enabled(changePINAction, menuPINChangeTarget.map(controller.canChangePIN) == true ? 1 : 0)
        g_simple_action_set_enabled(replacePINAction, menuTokenPINHelp.map { controller.canReplaceSavedPIN($0.id) } == true ? 1 : 0)
        g_simple_action_set_enabled(deletePINAction, menuTokenPINHelp != nil ? 1 : 0)
        g_simple_action_set_enabled(tokenPINHelpAction, menuTokenPINHelp != nil ? 1 : 0)
        let others = g_menu_new()
        for card in controller.cards where card.reader != controller.selectedCard?.reader {
            guard let holder = card.certificate?.holder else { continue }
            let entry = g_menu_item_new(localized(.linux_sign_with_holder, holder), nil)
            g_menu_item_set_action_and_target_value(entry, "wallet.select", g_variant_new_string(card.reader))
            g_menu_append_item(others, entry)
            g_object_unref(entry?.raw)
        }
        g_menu_append_section(menu, nil, others?.cast())
        gtk_popover_menu_set_menu_model(popover.opaque, menu?.cast())
        for model in [this, again, others, menu] { g_object_unref(model?.raw) }
        g_simple_action_set_enabled(rereadAction, controller.isSigning ? 0 : 1)

        var bounds = graphene_rect_t()
        guard gtk_widget_compute_bounds(item.button, root, &bounds) != 0 else { return }
        var rect: GdkRectangle
        if let x, let y {
            rect = GdkRectangle(x: Int32(Double(bounds.origin.x) + x), y: Int32(Double(bounds.origin.y) + y), width: 1, height: 1)
        } else {
            rect = GdkRectangle(x: Int32(bounds.origin.x), y: Int32(bounds.origin.y),
                                width: Int32(bounds.size.width), height: Int32(bounds.size.height))
        }
        gtk_popover_set_pointing_to(popover.cast(), &rect)
        gtk_popover_popup(popover.cast())
    }
}
