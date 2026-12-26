using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Windows.Threading;
using Microsoft.Win32.SafeHandles;
using MoldSign.Core;

namespace MoldSign.Legacy;

// Keep the x86 and x64 builds in the same interactive session. Neither the modern
// app nor another user's session is an endpoint for this protocol.
internal static class ActivationSession
{
    internal static readonly SecurityIdentifier User;
    internal static readonly int Session;
    internal static readonly string Key;

    static ActivationSession()
    {
        using var identity = WindowsIdentity.GetCurrent();
        User = identity.User ?? throw new UnauthorizedAccessException();
        using var process = Process.GetCurrentProcess();
        Session = process.SessionId;
        Key = $"MoldSign.Legacy.v1-{User.Value}-{Session}";
    }

    internal static Mutex Lifetime(string role, out bool created)
    {
        var acl = new MutexSecurity();
        acl.SetAccessRuleProtection(true, false);
        acl.AddAccessRule(new MutexAccessRule(User, MutexRights.FullControl, AccessControlType.Allow));
        return new Mutex(false, @"Local\" + Key + role, out created, acl);
    }
}

/// <summary>
/// One desktop window per user and session. Only the foreground app owns a WPF dispatcher.
/// The pipe accepts one bounded navigation or file-selection message per connection.
/// </summary>
internal sealed class ActivationHost : IDisposable
{
    private const int TimeoutMs = 3000;
    private const int MaxPending = 16;
    private readonly Mutex _lifetime;
    private readonly NamedPipeServerStream _pipe;
    private volatile bool _disposed;
    private int _pending;
    internal ActivationRequest Initial { get; }

    private ActivationHost(Mutex lifetime, ActivationRequest initial)
    {
        _lifetime = lifetime;
        Initial = initial;
        // PipeOptions.CurrentUserOnly does not exist on CLR 4. Explicitly reject
        // network logons, allow just this Windows SID and check the session at both ends.
        var security = new PipeSecurity();
        security.SetOwner(ActivationSession.User);
        security.SetAccessRuleProtection(true, false);
        security.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null),
            PipeAccessRights.FullControl, AccessControlType.Deny));
        security.AddAccessRule(new PipeAccessRule(ActivationSession.User, PipeAccessRights.FullControl, AccessControlType.Allow));
        _pipe = new NamedPipeServerStream(ActivationSession.Key, PipeDirection.InOut, 1,
            PipeTransmissionMode.Message, PipeOptions.Asynchronous, ActivationRequest.MaxMessageBytes, 16, security);
    }

    // Full process arguments, after the separate PDF worker check. A secondary
    // process never constructs a window, tray, bridge or signing service.
    internal static ActivationHost? Start(string[] arguments)
    {
        try
        {
            if (arguments is [_, "--monitor" or "--monitor-start"])
            {
                BackgroundCardMonitor.Run(atLogin: arguments[1] == "--monitor");
                return null;
            }
            var request = ActivationRequest.Parse(arguments.Skip(1).ToArray());
            if (request == null) { Environment.ExitCode = 2; return null; }
            if (request.Action == ActivationAction.Card && !BackgroundCardMonitor.Enabled) return null;

            var lifetime = ActivationSession.Lifetime(".Window", out var created);
            if (created)
            {
                try { return new ActivationHost(lifetime, request); }
                catch { lifetime.Dispose(); throw; }
            }
            lifetime.Dispose();
            if (request.Action != ActivationAction.Autostart && !Forward(request)) Environment.ExitCode = 1;
        }
        catch (Exception) { Environment.ExitCode = 1; }
        return null;
    }

    private static bool Forward(ActivationRequest request)
    {
        using var client = new NamedPipeClientStream(".", ActivationSession.Key, PipeDirection.InOut,
            PipeOptions.Asynchronous, TokenImpersonationLevel.Identification);
        client.Connect(TimeoutMs);
        // Verify the owner before disclosing any file names, including in a race
        // with the primary closing its pipe. Never delegate impersonation rights.
        if (!ActivationSession.User.Equals(client.GetAccessControl().GetOwner(typeof(SecurityIdentifier))) ||
            !GetNamedPipeServerSessionId(client.SafePipeHandle, out var session) || session != ActivationSession.Session)
            return false;
        if (GetNamedPipeServerProcessId(client.SafePipeHandle, out var pid)) AllowSetForegroundWindow(pid);
        var packet = request.Encode();
        if (!client.WriteAsync(packet, 0, packet.Length).Wait(TimeoutMs)) return false;
        var ack = new byte[1];
        var read = client.ReadAsync(ack, 0, 1);
        return read.Wait(TimeoutMs) && read.Result == 1 && ack[0] == 1;
    }

    internal void Listen(Dispatcher dispatcher, Action<ActivationRequest> handle)
    {
        var thread = new Thread(() => Serve(dispatcher, handle)) { IsBackground = true, Name = "Desktop activation" };
        thread.Start();
    }

    private void Serve(Dispatcher dispatcher, Action<ActivationRequest> handle)
    {
        while (!_disposed)
        {
            try
            {
                _pipe.WaitForConnection();
                try
                {
                    if (!GetNamedPipeClientSessionId(_pipe.SafePipeHandle, out var session) ||
                        session != ActivationSession.Session) continue;
                    var buffer = new byte[ActivationRequest.MaxMessageBytes];
                    var read = _pipe.ReadAsync(buffer, 0, buffer.Length);
                    if (!read.Wait(TimeoutMs) || !_pipe.IsMessageComplete) continue;
                    var request = ActivationRequest.Decode(buffer, read.Result);
                    if (request == null || _disposed || dispatcher.HasShutdownStarted ||
                        Volatile.Read(ref _pending) >= MaxPending) continue;
                    if (request.Action == ActivationAction.Card && !BackgroundCardMonitor.Enabled) continue;
                    Interlocked.Increment(ref _pending);
                    dispatcher.BeginInvoke(new Action(() =>
                    {
                        try { if (!_disposed) handle(request); }
                        finally { Interlocked.Decrement(ref _pending); }
                    }));
                    // DisconnectNamedPipe drops unread responses. Give the sender
                    // time to receive our acknowledgement and close its handle.
                    if (_pipe.WriteAsync(new byte[] { 1 }, 0, 1).Wait(TimeoutMs))
                        _pipe.ReadAsync(buffer, 0, 1).Wait(TimeoutMs);
                }
                finally { _pipe.Disconnect(); }
            }
            catch (Exception)
            {
                // A client may time out or exit partway through a message. Never
                // log the request or replay it. Disposal ends this background thread.
                if (!_disposed) Thread.Sleep(50);
            }
        }
    }

    public void Dispose()
    {
        _disposed = true;
        _pipe.Dispose();
        _lifetime.Dispose();
    }

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool GetNamedPipeServerSessionId(SafePipeHandle pipe, out int session);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool GetNamedPipeClientSessionId(SafePipeHandle pipe, out int session);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out uint pid);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern bool AllowSetForegroundWindow(uint pid);
}
