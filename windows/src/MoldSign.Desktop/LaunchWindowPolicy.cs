namespace MoldSign.Desktop;

/// <summary>
/// Whether a starting app opens its main window or stays in the notification area. A plain start (Start menu,
/// desktop shortcut, the executable itself) follows <see cref="DesktopPreferences.ShowWindowAtLaunch"/>; a start
/// that asks for the window opens it whatever the setting says; a start at sign-in stays in the notification
/// area. The first run and demo mode always open the window.
/// A second start never comes here: it hands its request to the running app, which opens the window.
/// </summary>
public static class LaunchWindowPolicy
{
    /// <summary>Sign documents: Explorer's verb and the taskbar task.</summary>
    public const string SignArgument = "--sign";

    /// <summary>Verify documents: Explorer's verb and the taskbar task.</summary>
    public const string VerifyArgument = "--verify";

    /// <summary>The insertion helper's request (a reader or a card was connected).</summary>
    public const string OpenArgument = "--open";

    /// <summary>True when the command line (without the executable) names something to show.</summary>
    public static bool AsksForWindow(IEnumerable<string> arguments) =>
        arguments.Any(argument => argument is SignArgument or VerifyArgument or OpenArgument);

    /// <param name="preferences">The user's settings; the first run always shows the window for the onboarding.</param>
    /// <param name="demo">Demo mode has no tray-only start.</param>
    /// <param name="atSignIn">Started by the Run key or the startup task (<c>--autostart</c>).</param>
    /// <param name="asksForWindow"><see cref="AsksForWindow"/> of this start's command line.</param>
    public static bool ShowsMainWindow(DesktopPreferences preferences, bool demo, bool atSignIn, bool asksForWindow) =>
        demo || !preferences.FirstRunDone || (!atSignIn && (preferences.ShowWindowAtLaunch || asksForWindow));
}
