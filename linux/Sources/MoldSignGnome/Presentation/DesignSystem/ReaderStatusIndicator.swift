import CAdwaita

/// Shared footer status for the signing workspace and the browser launcher.
struct ReaderStatusIndicator {
    let root: Widget
    private let dot = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)!
    private let text = label("")

    init() {
        addClasses(dot, ["status-dot"])
        gtk_widget_set_valign(dot, GTK_ALIGN_CENTER)
        gtk_label_set_ellipsize(text.opaque, PANGO_ELLIPSIZE_END)
        root = hbox(spacing: 8, [dot, text])
    }

    func update(_ status: StatusLight) {
        setLabel(text, status.text)
        gtk_widget_set_tooltip_text(text, status.text)
        for name in ["ready", "reader", "busy", "error"] {
            setClass(dot, name, status.light.rawValue == name)
        }
        setVisible(dot, status.light != .idle)
    }
}
