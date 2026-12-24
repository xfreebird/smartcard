import CAdwaita
import Foundation

/// The portrait is a non-interactive layer over the illustration. The details button has its
/// own keyboard focus, and keeps the card's ordinary click and selection actions intact.
final class CardIdentityOverlay {
    enum Action {
        case read, unlock, view, importPhone

        var title: String {
            switch self {
            case .read: return L10n.text(.linux_read_details)
            case .unlock: return L10n.text(.linux_unlock_details)
            case .view: return L10n.text(.linux_view_details)
            case .importPhone: return L10n.text(.phone_preview_short)
            }
        }

        var fullTitle: String {
            switch self {
            case .read: return title
            case .unlock: return L10n.text(.identity_preview_open)
            case .view: return L10n.text(.linux_cards_show)
            case .importPhone: return L10n.text(.phone_preview_get)
            }
        }

        var icon: String {
            switch self {
            case .read: return "camera-photo-symbolic"
            case .unlock: return "changes-prevent-symbolic"
            case .view: return "dialog-information-symbolic"
            case .importPhone: return "document-save-symbolic"
            }
        }
    }

    let button = gtk_button_new()!
    private let picture = gtk_picture_new()!
    private let icon = image("dialog-information-symbolic")
    private let caption = label("", classes: ["caption", "heading"])
    private var previous: Data?
    private var compact = false
    private var action: Action?
    private var inset: Int32 = 0

    func attach(to overlay: Widget, insideWallet: Bool) {
        gtk_widget_set_can_target(picture, 0)
        gtk_picture_set_content_fit(picture.opaque, GTK_CONTENT_FIT_COVER)
        gtk_widget_set_overflow(picture, GTK_OVERFLOW_HIDDEN)
        addClasses(picture, ["identity-portrait"])
        gtk_overlay_add_overlay(overlay.opaque, picture)
        setVisible(picture, false)
        gtk_button_set_child(button.cast(), hbox(spacing: 4, [icon, caption]))
        addClasses(button, ["identity-details"])
        gtk_widget_set_halign(button, GTK_ALIGN_END)
        gtk_widget_set_valign(button, GTK_ALIGN_END)
        gtk_overlay_add_overlay(overlay.opaque, button)
        setVisible(button, false)
        inset = insideWallet ? CardItem.margin.start : 0
        resize(compact: false)
    }

    func resize(compact: Bool) {
        self.compact = compact
        let size = compact ? CardArt.compact : CardArt.large
        let top = inset == 0 ? 0 : CardItem.margin.top
        let bottom = inset == 0 ? 0 : CardItem.margin.bottom
        let left = Int32((Double(size.width) * 0.045).rounded())
        let y = Int32((Double(size.height) * 0.30).rounded())
        gtk_widget_set_margin_start(picture, inset + left)
        gtk_widget_set_margin_end(picture, inset + size.width - left - size.width / 5)
        gtk_widget_set_margin_top(picture, top + y)
        gtk_widget_set_margin_bottom(picture, bottom + size.height - y - size.width / 3)
        gtk_widget_set_margin_end(button, inset + (compact ? 8 : 11))
        gtk_widget_set_margin_bottom(button, bottom + (compact ? 5 : 9))
        setClass(button, "compact", compact)
        updateCaption()
    }

    private func updateCaption() {
        setVisible(caption, !compact)
        guard !compact, action != nil else { return }
        var natural: Int32 = 0
        gtk_widget_measure(button, GTK_ORIENTATION_HORIZONTAL, -1, nil, &natural, nil, nil)
        // Keep the icon and accessible name when a translation or text scale needs extra room.
        // Keep a clear gap between the status and the pill, including the end margin.
        setVisible(caption, natural <= Int32(CardArt.detailsReserve) + inset - 6)
    }

    func show(action: Action?, portrait: Data?, enabled: Bool, decode: (Data) -> OpaquePointer?) {
        if previous != portrait {
            previous = portrait
            let texture = portrait.flatMap(decode)
            gtk_picture_set_paintable(picture.opaque, texture)
            setVisible(picture, texture != nil)
            if let texture { g_object_unref(texture.raw) }
        }
        setSensitive(button, enabled)
        guard self.action != action else { return }
        self.action = action
        setVisible(button, action != nil)
        guard let action else { return }
        gtk_image_set_from_icon_name(icon.opaque, action.icon)
        setLabel(caption, action.title)
        gtk_widget_set_tooltip_text(button, action == .importPhone ? L10n.text(.phone_preview_hint) : action.fullTitle)
        setAccessibleLabel(button, action.fullTitle)
        updateCaption()
    }
}
