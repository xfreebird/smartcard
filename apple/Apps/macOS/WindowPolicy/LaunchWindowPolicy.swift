/// Whether a starting app puts its main window on screen by itself or stays in the menu bar.
/// A start that asks for the window (an opened document, the insertion helper, a shortcut) and a click on the
/// Dock icon of the running app request it as an explicit `MainWindowTrigger`, whatever this answers.
enum LaunchWindowPolicy {
    /// Preference key of Settings › General › "Show the window when the app starts".
    static let showsAtLaunchKey = "showWindowAtLaunch"
    /// Off: a plain start stays in the menu bar, as it did before the setting existed.
    static let showsAtLaunchDefault = false

    /// - Parameters:
    ///   - firstRun: the main window has never been presented; the welcome sheet opens over it.
    ///   - showsAtLaunch: the user's setting.
    ///   - atSignIn: started by the sign-in item ("Start at sign-in"), not by the user.
    static func showsMainWindow(firstRun: Bool, showsAtLaunch: Bool, atSignIn: Bool) -> Bool {
        firstRun || (showsAtLaunch && !atSignIn)
    }
}
