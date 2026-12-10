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

    /// The dot's colour (a `status-dot` style class); none hides the dot. The text always says the same.
    enum Tone: String, CaseIterable { case ready, reader, busy, error }

    func update(text value: String, tone: Tone?) {
        setLabel(text, value)
        gtk_widget_set_tooltip_text(text, value)
        for each in Tone.allCases {
            setClass(dot, each.rawValue, each == tone)
        }
        setVisible(dot, tone != nil)
    }
}
