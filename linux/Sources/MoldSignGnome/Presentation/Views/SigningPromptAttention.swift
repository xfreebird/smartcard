import CAdwaita

/// A website's request opens its own window. Wayland decides whether a window that nobody clicked for gets the
/// focus: when it does not, a desktop notification says so, and its click carries the activation token that
/// brings the window to the front. Nothing is sent while the prompt has the focus.
enum SigningPromptAttention {
    static let action = "show-signing-request"
    static let notificationID = "signing-request"
    /// Set by the application: `title` is the prompt's heading, without document names.
    static var notify: ((_ title: String) -> Void)?
    static var withdraw: (() -> Void)?
    private static var waiting: UnsafeMutablePointer<GtkWindow>?

    static func watch(_ prompt: UnsafeMutablePointer<GtkWindow>, title: String) {
        waiting = prompt
        var notified = false
        onSignal(prompt, "destroy") {
            if waiting == prompt { waiting = nil }
            if notified { withdraw?() }
        }
        onSignal(prompt, "notify::is-active") { _ in
            guard notified, waiting == prompt, gtk_window_is_active(prompt) != 0 else { return }
            notified = false
            withdraw?()
        }
        // The compositor answers a new window's focus request within a few frames.
        after(milliseconds: 700) {
            guard waiting == prompt, gtk_window_is_active(prompt) == 0 else { return }
            notified = true
            notify?(title)
        }
    }

    /// The notification was clicked.
    static func present() {
        if let waiting { gtk_window_present(waiting) }
    }
}
