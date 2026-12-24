/// What AppKit reports about one of the app's windows when its Dock presence is decided.
struct AppWindowState: Equatable {
    /// `NSWindow.isVisible`: ordered into the window list. AppKit answers `false` for a miniaturized window.
    var isOrderedIn: Bool
    var isMiniaturized: Bool
    /// `NSWindow.canBecomeMain`. AppKit answers `false` for every window that is not ordered in, so a
    /// miniaturized window never passes this check.
    var canBecomeMain: Bool
    /// Titled, not a panel and not the menu-bar item's own window.
    var isStandardWindow: Bool
    /// The window of the close notification being handled: still ordered in, gone when the handler returns.
    var isClosing: Bool = false
}

/// A menu-bar agent (LSUIElement) has no Dock icon. The app joins the Dock and Command-Tab while one of its
/// windows is open, and stays there while a window is miniaturized: the Dock holds that window, and it
/// disappears from there together with the app's icon.
enum DockPresencePolicy {
    enum Presence: Equatable {
        /// `NSApplication.ActivationPolicy.regular`.
        case dock
        /// `NSApplication.ActivationPolicy.accessory`.
        case menuBarOnly
    }

    /// `pendingRequest`: a window was asked for and SwiftUI has not supplied it yet.
    static func presence(windows: [AppWindowState], pendingRequest: Bool) -> Presence {
        pendingRequest || windows.contains(where: keepsAppInDock) ? .dock : .menuBarOnly
    }

    static func keepsAppInDock(_ window: AppWindowState) -> Bool {
        guard window.isStandardWindow, !window.isClosing else { return false }
        if window.isMiniaturized { return true }
        return window.isOrderedIn && window.canBecomeMain
    }
}
