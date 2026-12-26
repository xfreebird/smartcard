using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using static MoldSign.Core.GattNative;

namespace MoldSign.Core;

internal sealed class WindowsGattService(SafeFileHandle file, CancellationToken token) : IWindowsGattService
{
    // Windows can dispatch a notification during teardown. Keep a static thunk
    // and retire its opaque ID rather than dereferencing a freed GCHandle.
    private static readonly ConcurrentDictionary<IntPtr, WindowsGattService> Listeners = new();
    private static readonly Callback ChangedCallback = ChangedValue;
    private static int _nextId;
    private IntPtr _context, _cookie;
    private Characteristic _write, _notify;
    private Descriptor _config;
    private Action<byte[]>? _receive;
    private bool _enabled;
    private readonly object _notifications = new();

    public void Subscribe(Action<byte[]> receive)
    {
        Bounded(() =>
        {
            var profile = Discover(file);
            // During setup the OS may rebuild its table after Service Changed.
            // Use the refreshed handles, never a mixture of both generations.
            var refreshed = Discover(file);
            if (!profile.Equals(refreshed)) profile = refreshed;
            (_write, _notify, _config) = profile;
            token.ThrowIfCancellationRequested();
            _receive = receive;
            var next = new IntPtr(Interlocked.Increment(ref _nextId));
            if (next == IntPtr.Zero || !Listeners.TryAdd(next, this)) throw new IOException();
            _context = next;
            var registration = new Registration { Count = 1, Characteristic = _notify };
            Check(BluetoothGATTRegisterEvent(file, 0, ref registration, ChangedCallback, _context,
                out var cookie, 0));
            _cookie = cookie;
            token.ThrowIfCancellationRequested();
            var value = new Configuration { Type = 2, Notify = 1 };
            Check(BluetoothGATTSetDescriptorValue(file, ref _config, ref value, 0));
            _enabled = true;
        });
    }

    public void Write(byte[] value) => Bounded(() => Send(file, ref _write, value));

    public void CheckSubscription() => Bounded(() =>
    {
        if (!Discover(file).Equals((_write, _notify, _config))) throw new IOException();
        uint size = (uint)Marshal.SizeOf(typeof(Configuration));
        // Force a remote CCCD read: an entry in the Windows cache does not prove liveness.
        Check(BluetoothGATTGetDescriptorValue(file, ref _config, size, out var config, out ushort actual, 4));
        if (actual < 26 || actual > size || config.Type != 2 || config.Notify != 1 || config.Indicate != 0)
            throw new IOException();
    });

    private void Bounded(Action action)
    {
        token.ThrowIfCancellationRequested();
        // Win32 BluetoothGATT* is synchronous. Request cancellation of pending
        // I/O and discard late results even when a driver ignores cancellation.
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(token, CancellationToken.None);
        using var abort = limit.Token.Register(() => CancelIoEx(file, IntPtr.Zero));
        limit.CancelAfter(10_000);
        action();
        token.ThrowIfCancellationRequested();
        if (limit.IsCancellationRequested) throw new IOException();
    }

    private static void ChangedValue(int type, IntPtr info, IntPtr context)
    {
        if (!Listeners.TryGetValue(context, out var service)) return;
        lock (service._notifications)
        {
            if (service._receive is not { } receive || service.IsStopped) return;
            try
            {
                if (type != 0 || info == IntPtr.Zero) throw new IOException();
                var changed = Marshal.PtrToStructure<Changed>(info);
                receive(Notification(changed, service._notify));
            }
            catch (Exception)
            {
                // Fail the stream on a malformed event. Never unwind into Windows.
                try { receive(Array.Empty<byte>()); } catch (Exception) { }
            }
        }
    }

    private bool IsStopped => token.IsCancellationRequested;

    public void Dispose()
    {
        if (_context != IntPtr.Zero) Listeners.TryRemove(_context, out _);
        lock (_notifications) _receive = null;
        try
        {
            if (_cookie != IntPtr.Zero) BluetoothGATTUnregisterEvent(_cookie, 0);
            if (_enabled)
            {
                var off = new Configuration { Type = 2 };
                BluetoothGATTSetDescriptorValue(file, ref _config, ref off, 0);
            }
        }
        finally { file.Dispose(); }
    }
}
