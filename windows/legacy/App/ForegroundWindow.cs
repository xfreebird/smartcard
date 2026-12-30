using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace MoldSign.Legacy;

/// <summary>
/// Shows a question that another program asked for (a browser, an MCP client) above that program and gives it the
/// keyboard. Windows refuses the foreground to a program the person is not using, so the PIN window opened behind
/// the browser, and digits typed then would have gone to the web page.
/// </summary>
internal static class ForegroundWindow
{
    /// <returns>Whether the person has had the window in front long enough to answer it. A key pressed for the
    /// program that was in front a moment ago must not approve anything.</returns>
    internal static Func<bool> Present(Window window)
    {
        var shown = new Stopwatch();
        window.Topmost = true;
        window.ContentRendered += (_, _) => { Activate(window); shown.Restart(); };
        return () => shown.IsRunning && shown.ElapsedMilliseconds >= 600;
    }

    internal static void Activate(Window window)
    {
        var handle = new WindowInteropHelper(window).Handle;
        var front = GetForegroundWindow();
        if (handle == IntPtr.Zero || front == handle) return;
        // Sharing input with the program in front for this one call is what lets Windows hand over the keyboard.
        var other = front == IntPtr.Zero ? 0 : GetWindowThreadProcessId(front, IntPtr.Zero);
        var own = GetCurrentThreadId();
        var joined = other != 0 && other != own && !IsHungAppWindow(front) && AttachThreadInput(own, other, true);
        try { SetForegroundWindow(handle); }
        finally { if (joined) AttachThreadInput(own, other, false); }
        window.Activate();
        if (GetForegroundWindow() == handle) return;
        // Still refused: the window is above the others, and flashes until it is clicked.
        var flash = new FlashInfo { Size = (uint)Marshal.SizeOf(typeof(FlashInfo)), Window = handle, Flags = 15 };
        FlashWindowEx(ref flash);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct FlashInfo { public uint Size; public IntPtr Window; public uint Flags, Count, Timeout; }

    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr process);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern bool IsHungAppWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint thread, uint to, bool attach);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool FlashWindowEx(ref FlashInfo info);
}
