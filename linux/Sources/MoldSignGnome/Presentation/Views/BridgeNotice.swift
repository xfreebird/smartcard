import CAdwaita

/// The Browser page says when sites cannot reach the card because the browser connection is off, and starts it.
/// Busy ports and a missing HTTPS identity have the window's banner with their own way out, so nothing is
/// repeated here for them.
final class BridgeNotice {
    enum Content: Equatable {
        case hidden
        /// Off: Start turns it on.
        case off
        /// On, but it could not start: the reason, and another attempt.
        case failed(String)

        init(enabled: Bool, state: BridgeState) {
            switch state {
            case .running: self = .hidden
            case .portBusy, .identityRequired: self = enabled ? .hidden : .off
            case .failed: self = enabled ? .failed(state.description) : .off
            case .stopped: self = .off
            }
        }
    }

    let root: Widget
    private let detail = label("", classes: ["dim-label"], wrap: true)
    private let action: Widget
    private var content = Content.hidden

    init(start: @escaping () -> Void, retry: @escaping () -> Void) {
        let title = label(L10n.text(.browser_service_off_title), classes: ["heading"], wrap: true)
        let words = vbox(spacing: 3, [title, detail])
        gtk_widget_set_hexpand(words, 1)
        gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
        action = gtk_button_new_with_label(L10n.text(.browser_start))!
        addClasses(action, ["suggested-action"])
        gtk_widget_set_valign(action, GTK_ALIGN_CENTER)
        let row = hbox(spacing: 12, [image("dialog-warning-symbolic", size: 24, classes: ["warning"]), words, action])
        margins(row, 12)
        root = vbox(classes: ["card", "bridge-notice"], [row])
        setVisible(root, false)
        onSignal(action, "clicked") { [weak self] in
            if case .failed = self?.content { retry() } else { start() }
        }
    }

    func show(_ next: Content) {
        guard next != content else { return }
        content = next
        setVisible(root, next != .hidden)
        switch next {
        case .hidden: break
        case .off:
            setLabel(detail, L10n.text(.browser_service_off_body))
            gtk_button_set_label(action.cast(), L10n.text(.browser_start))
        case .failed(let reason):
            setLabel(detail, reason)
            gtk_button_set_label(action.cast(), L10n.text(.ui_try_again))
        }
    }
}
