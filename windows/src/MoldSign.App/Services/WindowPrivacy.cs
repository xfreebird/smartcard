namespace MoldSign.App.Services;

/// <summary>
/// Whether the main window is the one in use. A card's photo and details are hidden while it is not, so that they do
/// not stay readable behind another program or in a shared screen.
/// </summary>
internal static class WindowPrivacy
{
    internal static bool IsActive { get; private set; } = true;
    private static bool _trayActive;
    internal static bool CanShowPortrait => IsActive || _trayActive;
    internal static event Action? Changed;

    // The flyout is another surface of this app. It can show the same portrait,
    // but only an active main window can offer an automatic local unlock.
    internal static void SetTray(bool active)
    {
        if (_trayActive == active) return;
        _trayActive = active;
        Changed?.Invoke();
    }

    internal static void Set(bool active)
    {
        if (IsActive == active) return;
        IsActive = active;
        Changed?.Invoke();
    }
}
