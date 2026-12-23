namespace MoldSign.App.Services;

/// <summary>
/// Whether the main window is the one in use. A card's photo and details are hidden while it is not, so that they do
/// not stay readable behind another program or in a shared screen.
/// </summary>
internal static class WindowPrivacy
{
    internal static bool IsActive { get; private set; } = true;
    internal static event Action? Changed;

    internal static void Set(bool active)
    {
        if (IsActive == active) return;
        IsActive = active;
        Changed?.Invoke();
    }
}
