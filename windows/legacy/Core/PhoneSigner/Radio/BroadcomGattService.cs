using System.Collections.Concurrent;
using System.Runtime.InteropServices;

namespace MoldSign.Core;

internal sealed class BroadcomGattService : IWindowsGattService
{
    private readonly IBroadcomGattApi _api;
    private readonly ulong _address;
    private readonly CancellationToken _token;
    internal BroadcomGattService(IBroadcomGattApi api, ulong address, CancellationToken token)
    { _api = api; _address = address; _token = token; }
    private static readonly ConcurrentDictionary<IntPtr, BroadcomGattService> Listeners = new();
    private static readonly object ListenerGate = new();
    private static readonly BroadcomGattNative.ConnectCallback Connected = ConnectionChanged;
    private static readonly BroadcomGattNative.CompleteCallback Completed = BroadcomOperation.Completed;
    private static readonly BroadcomGattNative.RequestCallback Requested = ValueChanged;
    private static int _nextListener;
    private readonly object _gate = new();
    private readonly TaskCompletionSource<bool> _connection = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private IntPtr _context, _registration;
    private Action<byte[]>? _receive;
    private bool _connecting, _connected, _failed, _disposed, _enabled;
    private (ushort Service, ushort Write, ushort Notify, ushort Config) _profile;
    private static readonly Guid Service = BroadcomGattNative.NativeGuid(PhoneGatt.Service);
    private static readonly Guid WriteUuid = BroadcomGattNative.NativeGuid(PhoneGatt.ToPhone);
    private static readonly Guid Notify = BroadcomGattNative.NativeGuid(PhoneGatt.ToComputer);
    // The vendor API keeps standard 16-bit Bluetooth UUIDs in the ordinary
    // Bluetooth base GUID; only custom 128-bit UUIDs use its byte-reversal ABI.
    private static readonly Guid Configuration = new("00002902-0000-1000-8000-00805F9B34FB");
    private static readonly Guid Gatt = new("00001801-0000-1000-8000-00805F9B34FB");
    private static readonly Guid Changed = new("00002A05-0000-1000-8000-00805F9B34FB");

    public void Subscribe(Action<byte[]> receive)
    {
        _token.ThrowIfCancellationRequested();
        lock (_gate)
        {
            if (_disposed || _registration != IntPtr.Zero) throw new IOException();
            lock (ListenerGate)
            {
                if (Listeners.Count >= 8) throw new IOException();
                int next = Interlocked.Increment(ref _nextListener);
                if (next <= 0) throw new IOException();
                _context = new IntPtr(next);
                if (!Listeners.TryAdd(_context, this)) throw new IOException();
            }
        }
        Check(_api.Register(_address, Connected, Completed, Requested, _context, out var registration));
        if (registration == IntPtr.Zero || registration == new IntPtr(-1)) throw new IOException();
        _registration = registration;
        lock (_gate) _connecting = true;
        Start(_api.Connect(registration, _address));
        if (!_connection.Task.Wait(10_000, _token) || !_connection.Task.Result) throw new IOException();
        EnsureConnected();
        _profile = Discover();
        lock (_gate) _receive = receive;
        Operation([1, 0], (value, context) => _api.WriteConfiguration(registration, _address, Service, Notify, Configuration, value, context));
        lock (_gate) _enabled = true;
    }

    public void Write(byte[] value)
    {
        EnsureConnected();
        if (!_enabled || value.Length is 0 or > 20) throw new IOException();
        Operation(value, (buffer, context) => _api.Write(_registration, _address, Service, WriteUuid, buffer, context));
    }

    public void CheckSubscription()
    {
        EnsureConnected();
        if (!_enabled || !Discover().Equals(_profile)) throw new IOException();
        byte[] value = Operation(null, (_, context) => _api.ReadConfiguration(_registration, _address, Service, Notify, Configuration, context));
        if (value.Length != 2 || value[0] != 1 || value[1] != 0) throw new IOException();
    }

    private byte[] Operation(byte[]? value, Func<IntPtr, IntPtr, uint> start)
    {
        try
        {
            EnsureConnected();
            using var pending = new BroadcomOperation(value);
            uint status;
            try { status = start(pending.Buffer, pending.Context); }
            catch { pending.Rejected(); throw; }
            if (status != 0 && status != 997) { pending.Rejected(); Check(status); }
            byte[] result = pending.Wait(_token);
            EnsureConnected();
            return result;
        }
        catch
        {
            lock (_gate) Fail();
            throw;
        }
    }

    private (ushort, ushort, ushort, ushort) Discover()
    {
        ushort service = 0, write = 0, notify = 0, config = 0;
        Enumerate(64, i =>
        {
            uint result = _api.Service(_address, i, out Guid uuid, out ushort handle);
            if (result == 0 && uuid == Service)
            {
                if (service != 0 || handle == 0) throw new IOException();
                service = handle;
            }
            return result;
        });
        if (service == 0) throw new IOException();
        Enumerate(128, i =>
        {
            uint result = _api.Characteristic(_address, service, i, out Guid uuid, out ushort handle);
            if (result == 0 && (uuid == WriteUuid || uuid == Notify))
            {
                if (handle == 0 || uuid == WriteUuid && write != 0 || uuid == Notify && notify != 0) throw new IOException();
                if (uuid == WriteUuid) write = handle; else notify = handle;
            }
            return result;
        });
        if (write == 0 || notify == 0 || write == notify) throw new IOException();
        Enumerate(32, i =>
        {
            uint result = _api.Descriptor(_address, service, notify, i, out Guid uuid, out ushort handle);
            if (result == 0 && uuid == Configuration)
            {
                if (handle == 0 || config != 0) throw new IOException();
                config = handle;
            }
            return result;
        });
        if (config == 0) throw new IOException();
        EnsureConnected();
        return (service, write, notify, config);
    }

    private void Enumerate(int maximum, Func<uint, uint> item)
    {
        for (uint index = 0; index < maximum; index++)
        {
            EnsureConnected();
            uint result = item(index);
            if (result == 259) return;
            Check(result);
        }
        throw new IOException();
    }

    private void EnsureConnected()
    {
        _token.ThrowIfCancellationRequested();
        lock (_gate) if (_disposed || _failed || !_connected) throw new IOException();
    }
    private static void Start(uint status) { if (status != 997) Check(status); }
    private static void Check(uint status)
    {
        if (status == 5) throw new UnauthorizedAccessException();
        if (status != 0) throw new IOException();
    }

    private static void ConnectionChanged(IntPtr context, IntPtr peer, bool connected)
    {
        if (!Listeners.TryGetValue(context, out var listener)) return;
        lock (listener._gate)
        {
            if (listener._disposed) return;
            try
            {
                if (peer == IntPtr.Zero || unchecked((ulong)Marshal.ReadInt64(peer)) != listener._address) { listener.Fail(); return; }
                if (connected) { listener._connected = true; listener._connection.TrySetResult(true); }
                else if (listener._connecting || listener._connected) listener.Fail();
            }
            catch (Exception) { listener.Fail(); }
        }
    }

    private static uint ValueChanged(IntPtr context, IntPtr peer, IntPtr service, uint serviceInstance, IntPtr characteristic,
        uint characteristicInstance, IntPtr descriptor, uint security, int operation, IntPtr value)
    {
        if (!Listeners.TryGetValue(context, out var listener)) return 0;
        lock (listener._gate)
        {
            if (listener._disposed || listener._token.IsCancellationRequested || listener._failed) return 0;
            try
            {
                if (peer == IntPtr.Zero || unchecked((ulong)Marshal.ReadInt64(peer)) != listener._address) throw new IOException();
                if (service == IntPtr.Zero || characteristic == IntPtr.Zero) throw new IOException();
                var serviceUuid = Marshal.PtrToStructure<Guid>(service);
                var characteristicUuid = Marshal.PtrToStructure<Guid>(characteristic);
                if (serviceUuid == Gatt && characteristicUuid == Changed) throw new IOException();
                if (serviceUuid != Service || characteristicUuid != Notify) return 0;
                if (serviceInstance != 0 || characteristicInstance != 0 || operation is not (3 or 4)) throw new IOException();
                var data = BroadcomOperation.Copy(value, 512);
                if (data.Length == 0) throw new IOException();
                if (listener._enabled) listener._receive?.Invoke(data);
                return 0;
            }
            catch (Exception) { listener.Fail(); return 0; }
        }
    }

    private void Fail()
    {
        _failed = true;
        _connection.TrySetResult(false);
        try { _receive?.Invoke(Array.Empty<byte>()); } catch (Exception) { }
    }

    public void Dispose()
    {
        IntPtr registration;
        lock (_gate)
        {
            if (_disposed) return;
            _disposed = true;
            Listeners.TryRemove(_context, out _);
            _receive = null;
            registration = _registration;
            _registration = IntPtr.Zero;
        }
        if (registration == IntPtr.Zero) return;
        try
        {
            if (_enabled && !_failed)
            {
                using var off = new BroadcomOperation([0, 0]);
                uint status = _api.WriteConfiguration(registration, _address, Service, Notify, Configuration, off.Buffer, off.Context);
                if (status is 0 or 997) off.Wait(CancellationToken.None, 1000); else off.Rejected();
            }
        }
        catch (Exception) { /* Teardown never retries an application write. */ }
        finally { _api.Deregister(registration); }
        // BTW exposes no per-application physical-disconnect API. Deregistration
        // retires this channel; the installed stack owns its paired radio link.
    }
}

// Opaque, never reused completion IDs avoid late completions acknowledging a
// different write. Input buffers remain pinned in bounded process storage until
// the driver completes; cancellation/timeout cannot free a buffer still in use.
internal sealed class BroadcomOperation : IDisposable
{
    private static readonly object Gate = new();
    private static readonly Dictionary<IntPtr, BroadcomOperation> Pending = new();
    private static int _next;
    private readonly TaskCompletionSource<(uint Status, byte[] Data)> _result = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private IntPtr _buffer;
    internal IntPtr Buffer => _buffer;
    internal IntPtr Context { get; }
    internal BroadcomOperation(byte[]? value)
    {
        lock (Gate)
        {
            if (Pending.Count >= 16 || value?.Length > 600) throw new IOException();
            int next = Interlocked.Increment(ref _next);
            if (next <= 0) throw new IOException();
            Context = new IntPtr(next);
            if (value != null)
            {
                _buffer = Marshal.AllocHGlobal(602);
                Marshal.Copy(new byte[602], 0, _buffer, 602);
                Marshal.WriteInt16(_buffer, (short)value.Length);
                Marshal.Copy(value, 0, IntPtr.Add(_buffer, 2), value.Length);
            }
            Pending.Add(Context, this);
        }
    }

    internal byte[] Wait(CancellationToken token, int timeout = 10_000)
    {
        if (!_result.Task.Wait(timeout, token)) throw new IOException();
        var result = _result.Task.Result;
        if (result.Status == 5) throw new UnauthorizedAccessException();
        if (result.Status != 0) throw new IOException();
        token.ThrowIfCancellationRequested();
        return result.Data;
    }

    internal static byte[] Copy(IntPtr pointer, int maximum)
    {
        if (pointer == IntPtr.Zero) throw new IOException();
        int length = unchecked((ushort)Marshal.ReadInt16(pointer));
        if (length > maximum) throw new IOException();
        var bytes = new byte[length];
        if (length > 0) Marshal.Copy(IntPtr.Add(pointer, 2), bytes, 0, length);
        return bytes;
    }

    internal static void Completed(IntPtr context, uint status, IntPtr value)
    {
        lock (Gate)
        {
            if (!Pending.TryGetValue(context, out var item)) return;
            byte[] data = Array.Empty<byte>();
            try { if (status == 0 && value != IntPtr.Zero) data = Copy(value, 600); }
            catch (Exception) { status = 13; }
            item.Retire();
            item._result.TrySetResult((status, data));
        }
    }

    internal void Rejected()
    {
        _result.TrySetResult((1, Array.Empty<byte>()));
        Retire();
    }
    private void Retire()
    {
        lock (Gate)
        {
            if (!Pending.Remove(Context)) return;
            if (_buffer != IntPtr.Zero) { Marshal.FreeHGlobal(_buffer); _buffer = IntPtr.Zero; }
        }
    }
    public void Dispose() { /* An accepted operation retires only on its completion. */ }
}

[StructLayout(LayoutKind.Sequential, Pack = 2)]
internal struct BroadcomGattValue
{
    internal ushort Length;
    [MarshalAs(UnmanagedType.ByValArray, SizeConst = 600)] internal byte[] Data;
}
