import CAdwaita
import Foundation

/// A keyboard-accessible card face with a separate details action and portrait.
final class CardItem {
    /// Leave room for the focus ring and shadow inside the carousel.
    static let margin = (top: Int32(4), bottom: Int32(8), start: Int32(12), end: Int32(12))

    let reader: String
    let root: Widget
    let button: Widget
    /// A sibling overlay, so activation never also clicks the card face.
    let optionsButton: Widget
    let identity = CardIdentityOverlay()
    var onMenu: ((_ x: Double?, _ y: Double?) -> Void)?

    private let area: Widget
    private var face: CardArt.Face
    private var compact: Bool

    init(reader: String, compact: Bool) {
        self.reader = reader
        self.compact = compact
        face = CardArt.Face(surname: nil, givenNames: nil, validUntil: nil, issuer: nil, state: .reading, reader: reader,
                            hueShift: CardArt.hueShift(sha1Hex: nil, fallback: reader), showsReader: !compact,
                            reservesDisclosure: false)

        area = gtk_drawing_area_new()!
        button = gtk_button_new()!
        gtk_button_set_child(button.cast(), area)
        addClasses(button, ["wallet-card"])
        gtk_widget_set_margin_top(button, Self.margin.top)
        gtk_widget_set_margin_bottom(button, Self.margin.bottom)
        gtk_widget_set_margin_start(button, Self.margin.start)
        gtk_widget_set_margin_end(button, Self.margin.end)

        root = gtk_overlay_new()!
        gtk_overlay_set_child(root.opaque, button)
        identity.attach(to: root, insideWallet: true)
        optionsButton = gtk_button_new_from_icon_name("view-more-symbolic")!
        addClasses(optionsButton, ["circular"])
        gtk_widget_set_halign(optionsButton, GTK_ALIGN_END)
        gtk_widget_set_valign(optionsButton, GTK_ALIGN_START)
        gtk_overlay_add_overlay(root.opaque, optionsButton)
        setVisible(optionsButton, false)
        onSignal(optionsButton, "clicked") { [weak self] in self?.onMenu?(nil, nil) }
        addClasses(root, ["wallet-item"])

        setDrawFunc(area) { [weak self] cr, width, height in
            guard let self else { return }
            let font = pango_context_get_font_description(gtk_widget_get_pango_context(self.area))
            CardArt.drawIDCard(cr, width: Double(width), height: Double(height), face: self.face, font: font)
        }

        // context menu: right click and long press (touch)
        let rightClick = gtk_gesture_click_new()!
        gtk_gesture_single_set_button(rightClick.opaque, 3)
        onClickPressed(rightClick) { [weak self] x, y in self?.onMenu?(x, y) }
        gtk_widget_add_controller(button, rightClick.opaque)
        let longPress = gtk_gesture_long_press_new()!
        gtk_gesture_single_set_touch_only(longPress.opaque, 1)
        onLongPressed(longPress) { [weak self] x, y in self?.onMenu?(x, y) }
        gtk_widget_add_controller(button, longPress.opaque)

        setCompact(compact)
    }

    func setCompact(_ on: Bool) {
        compact = on
        let size = on ? CardArt.compact : CardArt.large
        gtk_drawing_area_set_content_width(area.cast(), size.width)
        gtk_drawing_area_set_content_height(area.cast(), size.height)
        setClass(button, "compact", on)
        identity.resize(compact: on)
        placeOptions()
        face.showsReader = !on && !face.carousel
        gtk_widget_queue_draw(area)
    }

    /// A token has the corner free. On an ID card the button lies between the heading and the chip, beside the
    /// name: it covers no text, and the status line and "View details" keep the bottom.
    private func placeOptions() {
        let token = face.token != nil
        let width = Double((compact ? CardArt.compact : CardArt.large).width)
        let side: Int32 = token ? 32 : compact ? 24 : 28
        setClass(optionsButton, "token-options", token)
        setClass(optionsButton, "card-options", !token)
        setClass(optionsButton, "compact", compact)
        gtk_widget_set_size_request(optionsButton, side, side)
        gtk_widget_set_margin_top(optionsButton, Self.margin.top + (token ? 8 : Int32(CardArt.optionsTop(width: width, side: Double(side)))))
        gtk_widget_set_margin_end(optionsButton, Self.margin.end + Int32(width * (token ? 0.055 : 0.045)))
        let title = L10n.text(token ? .token_options : .card_actions)
        setAccessibleLabel(optionsButton, title)
        gtk_widget_set_tooltip_text(optionsButton, title)
    }

    func update(_ content: CardItemContent, enabled: Bool = true) {
        var next = content.face
        next.showsReader = !compact && !next.carousel
        if next != face {
            let kindChanged = (next.token == nil) != (face.token == nil)
            face = next
            if kindChanged { placeOptions() }
            gtk_widget_queue_draw(area)
        }
        setClass(button, "chosen", content.selected && content.expanded)
        setAccessibleLabel(button, content.label)
        setAccessibleState(button, GTK_ACCESSIBLE_STATE_SELECTED, content.selected)
        gtk_widget_set_tooltip_text(button, content.tooltip)
        setVisible(optionsButton, content.selected && !reader.isEmpty)
        setSensitive(optionsButton, enabled)
    }
}
