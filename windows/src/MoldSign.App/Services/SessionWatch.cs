using System.Runtime.InteropServices;

namespace MoldSign.App.Services;

/// <summary>
/// Tells when the computer is locked, another account takes the screen, or it goes to sleep, also while the app has no
/// window open. A hidden message-only window of the UI thread; the callbacks run there.
/// </summary>
internal sealed partial class SessionWatch : IDisposable
{
    private const uint WmPowerBroadcast = 0x0218, WmSessionChange = 0x02B1;
    private const nuint Suspend = 4, ResumeAutomatic = 0x12, ConsoleDisconnect = 2, RemoteDisconnect = 4, SessionLock = 7;
    private static readonly nint s_messageOnly = -3;

    private delegate nint SubclassProc(nint window, uint message, nuint wParam, nint lParam, nuint id, nuint data);

    private readonly SubclassProc _procedure;
    private readonly Action _ended, _woke;
    private nint _window, _power;

    private SessionWatch(Action ended, Action woke)
    {
        (_ended, _woke) = (ended, woke);
        _procedure = OnMessage;
    }

    internal static SessionWatch Start(Action ended, Action woke)
    {
        var watch = new SessionWatch(ended, woke);
        watch._window = CreateWindowEx(0, "STATIC", "eSemnBun session", 0, 0, 0, 0, 0, s_messageOnly, 0, 0, 0);
        if (watch._window == 0 || !SetWindowSubclass(watch._window, watch._procedure, 1, 0)
            || !WTSRegisterSessionNotification(watch._window, 0))
            AppLog.Error(new System.ComponentModel.Win32Exception());
        if (watch._window != 0) watch._power = RegisterSuspendResumeNotification(watch._window, 0);
        return watch;
    }

    private nint OnMessage(nint window, uint message, nuint wParam, nint lParam, nuint id, nuint data)
    {
        try
        {
            if (message == WmSessionChange && (wParam is SessionLock or ConsoleDisconnect or RemoteDisconnect)) _ended();
            else if (message == WmPowerBroadcast && wParam == Suspend) _ended();
            else if (message == WmPowerBroadcast && wParam == ResumeAutomatic) _woke();
        }
        catch (Exception error) { AppLog.Error(error); }
        return DefSubclassProc(window, message, wParam, lParam);
    }

    public void Dispose()
    {
        if (_window == 0) return;
        if (_power != 0) UnregisterSuspendResumeNotification(_power);
        WTSUnRegisterSessionNotification(_window);
        RemoveWindowSubclass(_window, _procedure, 1);
        DestroyWindow(_window);
        _window = 0;
    }

    [DllImport("user32", EntryPoint = "CreateWindowExW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern nint CreateWindowEx(uint extendedStyle, string className, string name, uint style, int x, int y, int width, int height,
                                              nint parent, nint menu, nint instance, nint parameter);
    [DllImport("user32")] private static extern bool DestroyWindow(nint window);
    [DllImport("user32", SetLastError = true)] private static extern nint RegisterSuspendResumeNotification(nint recipient, uint flags);
    [DllImport("user32")] private static extern bool UnregisterSuspendResumeNotification(nint handle);
    [DllImport("wtsapi32", SetLastError = true)] private static extern bool WTSRegisterSessionNotification(nint window, uint flags);
    [DllImport("wtsapi32")] private static extern bool WTSUnRegisterSessionNotification(nint window);
    [DllImport("comctl32")] private static extern bool SetWindowSubclass(nint window, SubclassProc procedure, nuint id, nuint data);
    [DllImport("comctl32")] private static extern bool RemoveWindowSubclass(nint window, SubclassProc procedure, nuint id);
    [DllImport("comctl32")] private static extern nint DefSubclassProc(nint window, uint message, nuint wParam, nint lParam);
}
