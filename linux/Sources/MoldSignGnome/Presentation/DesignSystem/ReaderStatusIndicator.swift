import CAdwaita
import Foundation

/// Shared footer status for the signing workspace and the browser launcher.
struct ReaderStatusIndicator {
    let root: Widget
    private let dot = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)!
    private let text = label("")
    private let detail = label("", classes: ["dim-label", "caption"])
    private let count = label("", classes: ["dim-label", "caption"])

    init() {
        addClasses(dot, ["status-dot"])
        gtk_widget_set_valign(dot, GTK_ALIGN_CENTER)
        gtk_label_set_wrap(text.opaque, 1)
        gtk_label_set_wrap_mode(text.opaque, PANGO_WRAP_WORD_CHAR)
        gtk_label_set_wrap(detail.opaque, 1)
        gtk_label_set_wrap_mode(detail.opaque, PANGO_WRAP_WORD_CHAR)
        gtk_label_set_lines(detail.opaque, 2)
        gtk_label_set_ellipsize(detail.opaque, PANGO_ELLIPSIZE_END)
        gtk_label_set_max_width_chars(detail.opaque, 36)
        gtk_widget_set_hexpand(detail, 1)
        // The count belongs to the status, so it follows the text on the left; the far side is the Sign button's.
        gtk_widget_set_halign(count, GTK_ALIGN_START)
        gtk_widget_set_margin_start(count, 4)
        gtk_label_set_single_line_mode(count.opaque, 1)
        let header = hbox(spacing: 8, [dot, text, count])
        gtk_widget_set_margin_start(detail, 16)
        root = vbox(spacing: 2, [header, detail])
        gtk_widget_set_hexpand(root, 1)
        gtk_widget_set_valign(root, GTK_ALIGN_CENTER)
        setVisible(dot, false)
        setVisible(detail, false)
        setVisible(count, false)
    }

    /// The dot's colour (a `status-dot` style class); none hides the dot. The text always says the same.
    enum Tone: String, CaseIterable { case ready, reader, busy, error }

    func update(text value: String, tone: Tone?, detail secondary: String? = nil,
                count countText: String? = nil, accessibleText: String? = nil) {
        setLabel(text, value)
        setLabel(detail, secondary ?? "")
        setLabel(count, countText ?? "")
        setVisible(detail, secondary?.isEmpty == false)
        let hasHeadline = !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        setVisible(count, hasHeadline && countText?.isEmpty == false)
        gtk_widget_set_tooltip_text(detail, secondary ?? "")
        gtk_widget_set_tooltip_text(root, accessibleText ?? value)
        setAccessibleLabel(root, accessibleText ?? value)
        for each in Tone.allCases {
            setClass(dot, each.rawValue, each == tone)
        }
        setVisible(dot, tone != nil && hasHeadline)
    }
}
