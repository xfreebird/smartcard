import CAdwaita
import CPoppler
import Foundation
import MoldSignKit

/// The stamp alone, as the signing code draws it (`PDFStampPlacement.preview`): Poppler paints that one-page
/// PDF once, and each page preview shows the picture at the stamp's place. What the editor shows is what
/// the signed document will show: the reason, the picture and the lines.
enum StampArtwork {
    /// Pixels per unit of the stamp's 240 × 96 box.
    static let scale = 4.0
    static let width = 240.0
    static let height = 96.0

    /// What changes the drawing. Position, size and pages do not.
    static func key(_ placement: PDFStampPlacement, holder: String) -> String {
        if let key = placement.handwritingPreviewKey { return String(key) }
        let picture: String
        switch placement.emblem {
        case .coatOfArms: picture = "arms"
        case .none: picture = "none"
        case .raster(let data): picture = "png\(data.count)-\(data.hashValue)"
        case .svg(let data): picture = "svg\(data.count)-\(data.hashValue)"
        }
        return [placement.reason?.storedValue ?? "", picture, placement.showsAppName ? "1" : "0",
                placement.language.rawValue, placement.country.rawValue, holder].joined(separator: "|")
    }

    /// A transparent picture of the stamp, or nil when Poppler cannot read `pdf`. The caller destroys it
    /// with `cairo_surface_destroy`. Main thread only: Poppler and cairo objects stay on it.
    static func surface(pdf: Data) -> OpaquePointer? {
        let bytes = pdf.withUnsafeBytes { g_bytes_new($0.baseAddress, UInt($0.count)) }!
        defer { g_bytes_unref(bytes) }
        guard let document = poppler_document_new_from_bytes(bytes, nil, nil) else { return nil }
        defer { g_object_unref(document.raw) }
        guard let page = poppler_document_get_page(document, 0) else { return nil }
        defer { g_object_unref(page.raw) }
        guard let surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, Int32(width * scale), Int32(height * scale)) else { return nil }
        guard cairo_surface_status(surface) == CAIRO_STATUS_SUCCESS, let context = cairo_create(surface) else {
            cairo_surface_destroy(surface)
            return nil
        }
        cairo_scale(context, scale, scale)
        poppler_page_render(page, context)
        cairo_destroy(context)
        cairo_surface_flush(surface)
        return surface
    }
}

/// Poppler paints a preview only; all saved changes are made by the core's incremental signer.
private final class StampState {
    let document: OpaquePointer
    let pageCount: Int
    /// The placement, its pages and what every gesture does to them (`StampEditing` has no GTK in it).
    var editing: StampEditing
    var placement: PDFStampPlacement { get { editing.placement } set { editing.placement = newValue } }
    var pages: StampPageChoice { get { editing.pages } set { editing.pages = newValue } }
    var enabled = true
    /// Redraws the editor. Nil once the window is gone.
    var changed: (() -> Void)?
    private(set) var artwork: OpaquePointer?
    private var artworkKey: String?
    private var artworkBusy = false
    /// The holder's name for the drawing that follows the one being made, when the look changed meanwhile.
    private var artworkWaiting: String?

    /// A document without a stamp starts from `look`, the last choices; a stamp it has is edited as it is.
    /// The stamp is the one the signing card's country has (`item.signerCountry`): a Romanian card's shows
    /// no Moldovan coat of arms and no Moldovan lines. A handwritten signature keeps what it came with.
    init?(item: SignItem, look: StampLook) {
        guard let data = item.previewPDF ?? (try? Data(contentsOf: item.url)) else { return nil }
        let bytes = data.withUnsafeBytes { g_bytes_new($0.baseAddress, UInt($0.count)) }!
        defer { g_bytes_unref(bytes) }
        guard let document = poppler_document_new_from_bytes(bytes, nil, nil) else { return nil }
        self.document = document
        pageCount = Int(poppler_document_get_n_pages(document))
        var start = PDFStampPlacement()
        if let existing = item.stamp { start = existing } else { look.apply(to: &start) }
        start.language = PDFStampLanguage(localeIdentifier: L10n.language ?? Locale.current.identifier)
        if !start.isHandwritten {
            start.country = item.signerCountry
            if item.signerCountry == .romania, start.emblem == .coatOfArms { start.emblem = .none }
        }
        editing = StampEditing(placement: start.bound(to: data), pageCount: pageCount)
    }

    deinit {
        g_object_unref(document.raw)
        if let artwork { cairo_surface_destroy(artwork) }
    }

    /// Draws the stamp again when its look changed. The PDF is built off the main thread (the font and the
    /// picture make it a few hundred kilobytes); Poppler paints it on the main one. One drawing at a time:
    /// a reason typed letter by letter would otherwise start a drawing per letter, and the last one, the
    /// only one that counts, would wait for all of them. A look that changed meanwhile is drawn next.
    func refreshArtwork(holder: String) {
        let key = StampArtwork.key(placement, holder: holder)
        guard key != artworkKey else { return }
        artworkKey = key
        guard !artworkBusy else { artworkWaiting = holder; return }
        drawArtwork(holder: holder)
    }

    private func drawArtwork(holder: String) {
        artworkBusy = true
        let current = placement
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pdf = try? current.preview(holder: holder)
            onMain {
                guard let self else { return }
                self.artworkBusy = false
                // The window may be gone.
                guard self.changed != nil else { return }
                if let old = self.artwork { cairo_surface_destroy(old) }
                // Nil when the picture cannot be used: the frame alone is shown.
                self.artwork = pdf.flatMap { StampArtwork.surface(pdf: $0) }
                if let next = self.artworkWaiting {
                    self.artworkWaiting = nil
                    self.drawArtwork(holder: next)
                }
                self.changed?()
            }
        }
    }
}

private final class StampPreview {
    let area: Widget
    let state: StampState
    let index: Int
    var document: OpaquePointer { state.document }
    var enabled: Bool { state.enabled }
    /// This page shows the stamp.
    var shown: Bool { state.enabled && state.editing.shows(index) }
    var origin = (0.0, 0.0)
    var size = (1.0, 1.0)
    init(state: StampState, index: Int) {
        self.state = state; self.index = index
        area = gtk_drawing_area_new()!
        var w = 595.0, h = 842.0
        if let page = poppler_document_get_page(state.document, Int32(index)) {
            poppler_page_get_size(page, &w, &h); g_object_unref(page.raw)
            state.editing.displayedSizes[index] = (w, h)
        }
        gtk_drawing_area_set_content_width(area.cast(), 240)
        gtk_drawing_area_set_content_height(area.cast(), Int32(240 * h / max(w, 1)))
    }

    func install() {
        let data = Unmanaged.passRetained(self).toOpaque()
        gtk_drawing_area_set_draw_func(area.cast(), { _, context, width, height, raw in
            guard let context, let raw else { return }
            let preview = Unmanaged<StampPreview>.fromOpaque(raw).takeUnretainedValue()
            guard let page = poppler_document_get_page(preview.document, Int32(preview.index)) else { return }
            defer { g_object_unref(page.raw) }
            var w = 0.0, h = 0.0; poppler_page_get_size(page, &w, &h)
            guard w > 0, h > 0 else { return }
            let scale = min(Double(width) / w, Double(height) / h)
            let ox = (Double(width) - w * scale) / 2, oy = (Double(height) - h * scale) / 2
            preview.origin = (ox, oy); preview.size = (w * scale, h * scale)
            cairo_save(context)
            cairo_translate(context, ox, oy); cairo_scale(context, scale, scale)
            cairo_set_source_rgb(context, 1, 1, 1); cairo_rectangle(context, 0, 0, w, h); cairo_fill(context)
            poppler_page_render(page, context)
            if preview.shown {
                // Where the stamp stands on this page: the shared place, or the page's own.
                let p = preview.state.editing.place(on: preview.index)
                if let artwork = preview.state.artwork {
                    cairo_save(context)
                    cairo_translate(context, w*p.x, h*p.y)
                    cairo_scale(context, w*p.width / (StampArtwork.width * StampArtwork.scale),
                                h*p.height / (StampArtwork.height * StampArtwork.scale))
                    cairo_set_source_surface(context, artwork, 0, 0)
                    cairo_paint(context)
                    cairo_restore(context)
                }
                cairo_set_source_rgb(context, 0, 0.45, 0.5); cairo_set_line_width(context, 0.75/scale)
                cairo_rectangle(context, w*p.x, h*p.y, w*p.width, h*p.height); cairo_stroke(context)
                for corner in 0..<4 {
                    let x = w * (p.x + (corner % 2 == 1 ? p.width : 0))
                    let y = h * (p.y + (corner >= 2 ? p.height : 0))
                    cairo_set_source_rgb(context, 0.15, 0.45, 0.85)
                    cairo_arc(context, x, y, 4.5/scale, 0, 2 * Double.pi); cairo_fill_preserve(context)
                    cairo_set_source_rgb(context, 1, 1, 1); cairo_set_line_width(context, 1/scale); cairo_stroke(context)
                }
            }
            cairo_restore(context)
        }, data, { raw in if let raw { Unmanaged<StampPreview>.fromOpaque(raw).release() } })
        let drag = gtk_gesture_drag_new()!
        onDragCoordinates(drag, "drag-begin") { [weak self] x, y in
            guard let self, self.enabled else { return }
            // The pointer in fractions of the page, as the placement counts; a corner is caught within 14 pixels.
            // The page being worked on carries the signature. With a list of pages it joins the list.
            let u = (x - self.origin.0) / self.size.0
            let v = (y - self.origin.1) / self.size.1
            self.state.editing.press(page: self.index, u: u, v: v, reachU: 14 / self.size.0, reachV: 14 / self.size.1)
            gtk_widget_grab_focus(self.area); self.state.changed?()
        }
        onDragCoordinates(drag, "drag-update") { [weak self] dx, dy in
            guard let self, self.enabled else { return }
            self.state.editing.drag(page: self.index, du: dx / self.size.0, dv: dy / self.size.1)
            self.state.changed?()
        }
        gtk_widget_add_controller(area, drag)
        gtk_widget_set_focusable(area, 1)
        setAccessibleLabel(area, L10n.text(.stamp_move_hint))
        let keys = gtk_event_controller_key_new()!
        onKeyPressed(keys) { [weak self] key, _ in
            guard let self, self.enabled, key == 43 || key == 45 else { return false }
            guard self.state.editing.resize(page: self.index, by: key == 43 ? 0.02 : -0.02) else { return false }
            self.state.changed?(); return true
        }
        gtk_widget_add_controller(area, keys)

    }
}

/// The visible-signature editor. `memory`: what a new stamp starts from (the last reason, picture and app
/// line) and where the saved stamp leaves its choices for the next one.
@discardableResult
func presentPDFStampEditor(parent: UnsafeMutablePointer<GtkWindow>?, item: SignItem, holder: String,
                           requester: String? = nil,
                           memory: StampEditorMemory = StampEditorMemory(),
                           cancelled: (() -> Void)? = nil,
                           applyQueue: ((PDFStampPlacement?) -> Void)? = nil,
                           customImage: (() -> Void)? = nil,
                           completion: @escaping (PDFStampPlacement?) -> Void) -> () -> Void {
    presentStampReview(parent: parent, items: [item], holder: holder, requester: requester,
                       memory: memory, cancelled: cancelled, applyQueue: applyQueue, customImage: customImage) { completion($0[0]) }
}

/// A batch has one modal review. Only the current PDF has a live Poppler document and GTK tree.
/// Keep per-document edits, including an explicitly disabled stamp, when stepping back and forth.
func presentStampReview(parent: UnsafeMutablePointer<GtkWindow>?, items: [SignItem], holder: String,
                        requester: String?, details: [String] = [], memory: StampEditorMemory,
                        cancelled: (() -> Void)? = nil, applyQueue: ((PDFStampPlacement?) -> Void)? = nil,
                        customImage: (() -> Void)? = nil,
                        completion: @escaping ([PDFStampPlacement?]) -> Void) -> () -> Void {
    let count = items.count
    let multiple = count > 1
    guard count > 0, !multiple || (details.count == count && items.allSatisfy({ $0.previewPDF != nil })) else {
        cancelled?()
        return {}
    }
    let window = gtk_window_new()!
    let title = multiple ? String(format: L10n.text(.automation_mcp_batch_title), count)
        : L10n.text(items[0].stamp?.isHandwritten == true ? .ro_position_handwriting : .stamp_title)
    gtk_window_set_title(window.cast(), title)
    gtk_window_set_default_size(window.cast(), 860, 700)
    gtk_window_set_modal(window.cast(), 1)
    if let parent { gtk_window_set_transient_for(window.cast(), parent) }
    let content = vbox(spacing: 12); margins(content, 20)
    gtk_window_set_child(window.cast(), content)
    var answered = false
    var active: StampState?
    var edits = [StampEditing?](repeating: nil, count: count)
    var enabled = items.map(\.startsWithStamp)
    func cancel() {
        guard !answered else { return }
        answered = true
        active?.changed = nil
        cancelled?()
        gtk_window_destroy(window.cast())
    }
    func show(_ index: Int) {
        active?.changed = nil
        clearBox(content)
        var navigation: Widget?
        if multiple {
            let heading = [requester, holder].compactMap { $0 }.joined(separator: " · ")
            append(content, label(heading, classes: ["heading"], wrap: true))
            append(content, label(L10n.text(.automation_mcp_batch_review), classes: ["dim-label"], wrap: true))
            let position = String(format: L10n.text(.automation_mcp_batch_document), index + 1, count)
            let expander = gtk_expander_new(position)!
            gtk_expander_set_child(expander.opaque, label(details[index], classes: ["caption"], wrap: true, selectable: true))
            gtk_widget_set_hexpand(expander, 1)
            let bar = hbox(spacing: 12, [expander])
            append(content, bar)
            navigation = bar
        } else if let requester {
            append(content, label(requester, wrap: true))
        }
        let last = index + 1 == count
        var action = L10n.text(.stamp_save)
        if multiple {
            action = last ? String(format: L10n.text(.automation_mcp_batch_approve), count)
                          : L10n.text(.automation_mcp_batch_next)
        }
        let item = items[index]
        guard let state = StampState(item: item, look: memory.look), state.pageCount > 0 else {
            append(content, label(L10n.text(.stamp_unavailable), wrap: true))
            append(content, button(L10n.text(.ui_cancel)) { cancel() })
            return
        }
        active = state
        state.enabled = enabled[index]
        if let edit = edits[index] { state.editing = edit }
        installStampWorkspace(window: window, content: content, item: item, holder: holder, state: state,
                              memory: memory, action: action, navigation: navigation, last: last, hasPrevious: index > 0,
                              offersQueue: applyQueue != nil, customImage: customImage,
                              cancel: cancel) { back, apply in
            guard !answered, state === active else { return }
            edits[index] = state.editing
            enabled[index] = state.enabled
            if back { show(index - 1); return }
            if !last { show(index + 1); return }
            answered = true
            state.changed = nil
            let placements: [PDFStampPlacement?] = edits.indices.map { enabled[$0] ? edits[$0]?.saved : nil }
            if !multiple, let placement = placements[0], !placement.isHandwritten {
                var kept = placement
                // A Romanian card's stamp has no coat of arms. That is the card's, not a choice: the next
                // stamp of a Moldovan card still starts with it.
                if item.signerCountry == .romania, kept.emblem == .none, memory.look.emblem == .coatOfArms {
                    kept.emblem = .coatOfArms
                }
                memory.remember(kept)
            }
            completion(placements)
            if apply { applyQueue?(placements[0]) }
            gtk_window_destroy(window.cast())
        }
    }
    show(0)
    onSignalBool(window, "close-request") {
        active?.changed = nil
        if !answered { answered = true; cancelled?() }
        return false
    }
    gtk_window_present(window.cast())
    if let requester {
        SigningPromptAttention.watch(window.cast(), title: localized(.linux_consent_heading, requester))
    }
    return cancel
}

private func installStampWorkspace(window: Widget, content: Widget, item: SignItem, holder: String, state: StampState,
                                   memory: StampEditorMemory, action: String, navigation: Widget?, last: Bool,
                                   hasPrevious: Bool, offersQueue: Bool, customImage: (() -> Void)?,
                                   cancel: @escaping () -> Void, navigate: @escaping (Bool, Bool) -> Void) {
    func switchRow(_ title: String, active: Bool = false) -> Widget {
        let row = adw_switch_row_new()!
        adw_preferences_row_set_title(row.cast(), title)
        adw_action_row_set_title_lines(row.cast(), 2)
        adw_switch_row_set_active(row.opaque, active ? 1 : 0)
        return row
    }
    let handwritten = state.placement.isHandwritten
    let visible = switchRow(L10n.text(handwritten ? .ro_handwriting : .stamp_visible), active: state.enabled)
    let queue = offersQueue ? switchRow(L10n.text(.stamp_queue)) : nil
    do {
        let pageCount = state.pageCount
        let previewColumn = vbox(spacing: 16); margins(previewColumn, 16)
        var previews: [StampPreview] = []
        var badges: [Widget] = []
        for index in 0..<pageCount {
            let preview = StampPreview(state: state, index: index)
            preview.install(); previews.append(preview)
            let card = vbox(spacing: 8, [preview.area])
            let badge = label("", classes: ["caption"], xalign: 0.5)
            badges.append(badge); append(card, badge); append(previewColumn, card)
        }
        let scroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(scroll.opaque, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(scroll.opaque, previewColumn)
        gtk_widget_set_size_request(scroll, 272, -1); gtk_widget_set_vexpand(scroll, 1)
        addClasses(scroll, ["view"])

        let options = vbox(spacing: 16); margins(options, 16)
        let rows = boxedList(); append(options, rows)
        gtk_list_box_append(rows.opaque, visible)
        let documentRow = adw_action_row_new()!
        adw_preferences_row_set_title(documentRow.cast(), escapeMarkup(item.url.lastPathComponent))
        adw_action_row_set_title_lines(documentRow.cast(), 2)
        gtk_list_box_append(rows.opaque, documentRow)

        // Which pages: the one being worked on, all of them, or a list typed like in a print dialog.
        let scopeRows = boxedList(); append(options, scopeRows)
        let scope = comboRow(title: L10n.text(.stamp_scope),
                             labels: [L10n.text(.stamp_selected_page), L10n.text(.stamp_all_pages), L10n.text(.stamp_chosen_pages)],
                             selected: state.pages.scope.rawValue)
        gtk_list_box_append(scopeRows.opaque, scope)
        let pagesField = adw_entry_row_new()!
        adw_preferences_row_set_title(pagesField.cast(), escapeMarkup(L10n.text(.stamp_pages_field)))
        gtk_editable_set_text(pagesField.opaque, state.pages.text)
        gtk_list_box_append(scopeRows.opaque, pagesField)
        // Shown while the stamp is on more than one page. Off: each page's stamp is moved by itself.
        let samePlace = switchRow(L10n.text(.stamp_same_place), active: state.editing.samePlace)
        gtk_list_box_append(scopeRows.opaque, samePlace)
        if let queue { gtk_list_box_append(scopeRows.opaque, queue) }
        let pagesNote = label(L10n.text(.stamp_pages_hint), classes: ["caption"], wrap: true)
        append(options, pagesNote)
        let placeNote = label(L10n.text(.stamp_own_place_hint), classes: ["caption", "dim-label"], wrap: true)
        append(options, placeNote)
        // Every page is in the window's scroll, and the page worked on last can be out of sight: the editor says
        // whose place the switch will give to every page before it is turned on.
        let sourceNote = label("", classes: ["caption", "dim-label"], wrap: true)
        append(options, sourceNote)

        // The look, the same on every page: reason, picture, the app's line.
        let lookRows = boxedList(); append(options, lookRows)
        // The standard reason of a Romanian card is the core's "Electronic signature", not "MoldSign signature".
        let romanian = item.signerCountry == .romania
        let language = state.placement.language
        let standardReason = romanian ? PDFSignatureReason.standard.forCountry(.romania, language: language).text(language) : nil
        let reason = SignatureReasonRows(state.placement.reason ?? .standard, standardLabel: standardReason)
        gtk_list_box_append(lookRows.opaque, reason.kind)
        gtk_list_box_append(lookRows.opaque, reason.words)
        // The Moldovan coat of arms is a picture for a Moldovan card only: the other choices move up one.
        let firstPicture = romanian ? 1 : 0
        func pictureIndex(_ emblem: PDFStampEmblem) -> Int {
            switch emblem {
            case .coatOfArms: return 0
            case .none: return 1 - firstPicture
            case .svg, .raster: return 2 - firstPicture
            }
        }
        var pictureLabels = [L10n.text(.stamp_picture_none), L10n.text(.linux_stamp_custom)]
        if !romanian { pictureLabels.insert(L10n.text(.stamp_picture_arms), at: 0) }
        let picture = comboRow(title: L10n.text(.stamp_picture), labels: pictureLabels,
                               selected: pictureIndex(state.placement.emblem))
        gtk_list_box_append(lookRows.opaque, picture)
        let chooseRow = actionRow(title: L10n.text(.stamp_picture_choose), icon: "document-open-symbolic")
        gtk_list_box_row_set_activatable(chooseRow.cast(), 1)
        gtk_list_box_append(lookRows.opaque, chooseRow)
        let appLine = switchRow(L10n.text(.stamp_app_line), active: state.placement.showsAppName)
        gtk_list_box_append(lookRows.opaque, appLine)
        if let customImage, !handwritten {
            append(options, button(L10n.text(.ro_handwriting_from_card)) {
                cancel()
                customImage()
            })
        }
        let pictureNote = label(L10n.text(.linux_stamp_invalid), classes: ["caption", "error"], wrap: true)
        append(options, pictureNote)
        append(options, label(L10n.text(handwritten ? .ro_move_handwriting : .stamp_move_hint), classes: ["dim-label"], wrap: true))
        if handwritten {
            setVisible(scopeRows, false)
            setVisible(lookRows, false)
        }

        let optionsScroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(optionsScroll.opaque, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(optionsScroll.opaque, options)
        gtk_widget_set_hexpand(optionsScroll, 1); gtk_widget_set_vexpand(optionsScroll, 1)

        let save = button(action, classes: last ? ["suggested-action"] : []) {
            guard !state.enabled || state.pages.isValid else { return }
            navigate(false, queue.map { adw_switch_row_get_active($0.opaque) != 0 } ?? false)
        }
        let footer = hbox(spacing: 12, [button(L10n.text(.ui_cancel)) { cancel() }])
        // Navigation stays at the top. A double-click on Next must never activate Sign all.
        if let navigation {
            let previous = button(L10n.text(.automation_mcp_batch_previous)) { navigate(true, false) }
            setSensitive(previous, hasPrevious)
            gtk_widget_set_valign(previous, GTK_ALIGN_START)
            append(navigation, previous)
            if !last {
                gtk_widget_set_valign(save, GTK_ALIGN_START)
                append(navigation, save)
            } else {
                let next = button(L10n.text(.automation_mcp_batch_next)) {}
                setSensitive(next, false)
                gtk_widget_set_valign(next, GTK_ALIGN_START)
                append(navigation, next)
            }
        }
        if last { append(footer, save) }
        gtk_widget_set_halign(footer, GTK_ALIGN_END)
        gtk_widget_set_margin_end(footer, 16)
        let side = vbox(spacing: 12, [optionsScroll, footer])
        let workspace = hbox(spacing: 0, [scroll, side]); gtk_widget_set_vexpand(workspace, 1)
        append(content, workspace)

        // Set while the code moves a control to match the state: such a change is not the person's.
        var syncing = false
        var pictureRefused = false
        // The selected picture: this stamp's own, else the one kept from an earlier stamp.
        var lastPicture = StampPicture.data(state.placement.emblem) ?? memory.picture
        func update() {
            let enabled = state.enabled
            for row in [scope, pagesField, samePlace, picture, chooseRow, appLine] { setSensitive(row, enabled) }
            reason.setSensitive(enabled)
            let listing = state.pages.scope == .chosenPages
            let unreadable = enabled && listing && !state.pages.isValid
            setVisible(pagesField, listing)
            setVisible(pagesNote, listing)
            setLabel(pagesNote, unreadable ? localized(.stamp_pages_invalid, String(pageCount)) : L10n.text(.stamp_pages_hint))
            setClass(pagesNote, "error", unreadable)
            setClass(pagesNote, "dim-label", !unreadable)
            // Touching a page that is not in the list adds it: the field follows.
            if String(cString: gtk_editable_get_text(pagesField.opaque)) != state.pages.text {
                syncing = true
                gtk_editable_set_text(pagesField.opaque, state.pages.text)
                syncing = false
            }
            // The switch says how the pages stand, also after "Selected page" gave the stamp one place again.
            setVisible(samePlace, state.editing.offersOwnPlaces)
            if (adw_switch_row_get_active(samePlace.opaque) != 0) != state.editing.samePlace {
                syncing = true
                adw_switch_row_set_active(samePlace.opaque, state.editing.samePlace ? 1 : 0)
                syncing = false
            }
            setVisible(placeNote, enabled && state.editing.showsOwnPlaces)
            setLabel(sourceNote, localized(.stamp_same_place_source, String(state.editing.pageWorkedOn + 1)))
            setVisible(sourceNote, enabled && state.editing.showsOwnPlaces)
            let ownPicture = StampPicture.data(state.placement.emblem) != nil
            setVisible(chooseRow, ownPicture)
            setVisible(pictureNote, pictureRefused)
            setSensitive(save, !unreadable && (!handwritten || !enabled || state.artwork != nil))
            for (index, preview) in previews.enumerated() {
                setLabel(badges[index], "\(preview.shown ? "✓  " : "")\(index + 1) / \(pageCount)")
                gtk_widget_queue_draw(preview.area)
            }
            state.refreshArtwork(holder: holder)
        }
        /// The picture row says which picture the stamp has, whatever was just picked in it.
        func showPicture() {
            syncing = true
            adw_combo_row_set_selected(picture.cast(), UInt32(pictureIndex(state.placement.emblem)))
            syncing = false
        }
        func choosePicture() {
            chooseFiles(parent: window.cast(), title: L10n.text(.linux_stamp_custom), multiple: false,
                        filters: StampPicture.filters) { paths in
                guard state.changed != nil else { return }   // the editor closed meanwhile
                if let path = paths.first {
                    if let data = StampPicture.usable(at: URL(fileURLWithPath: path)) {
                        pictureRefused = false
                        lastPicture = data
                        state.placement.emblem = StampPicture.emblem(data)
                    } else {
                        pictureRefused = true
                    }
                }
                showPicture(); update()
            }
        }
        state.changed = { [weak state] in if state != nil { update() } }
        // notify:: passes the GParamSpec: the one-argument handler form, or the user data is read from it.
        onSignal(visible, "notify::active") { _ in state.enabled = adw_switch_row_get_active(visible.opaque) != 0; update() }
        onSignal(scope, "notify::selected") { _ in
            guard !syncing else { return }
            let chosen = StampPageChoice.Scope(rawValue: Int(adw_combo_row_get_selected(scope.cast()))) ?? .onePage
            state.editing.select(chosen)
            update()
        }
        onSignal(samePlace, "notify::active") { _ in
            guard !syncing else { return }
            state.editing.setSamePlace(adw_switch_row_get_active(samePlace.opaque) != 0)
            update()
        }
        onSignal(pagesField, "changed") {
            guard !syncing else { return }
            state.pages.text = String(cString: gtk_editable_get_text(pagesField.opaque))
            update()
        }
        reason.changed = { chosen in state.placement.reason = chosen; update() }
        onSignal(picture, "notify::selected") { _ in
            guard !syncing else { return }
            pictureRefused = false
            switch Int(adw_combo_row_get_selected(picture.cast())) + firstPicture {
            case 1: state.placement.emblem = .none
            case 2:
                if StampPicture.data(state.placement.emblem) != nil { break }
                // The file chosen last, else the file chooser. Until a file is accepted the picture stays.
                if let saved = lastPicture.flatMap(StampPicture.usable) {
                    state.placement.emblem = StampPicture.emblem(saved)
                } else {
                    choosePicture()
                }
            default: state.placement.emblem = .coatOfArms
            }
            showPicture(); update()
        }
        onSignal(chooseRow, "activated") { choosePicture() }
        onSignal(appLine, "notify::active") { _ in
            state.placement.showsAppName = adw_switch_row_get_active(appLine.opaque) != 0
            update()
        }
        update()
    }
}
