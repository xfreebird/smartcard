using System.Diagnostics;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.Core;

/// <summary>The user selects one installed Bluetooth stack. A failed selection never falls back.</summary>
public enum LegacyPhoneAdapter { None, WindowsGatt, Broadcom, Bled112 }

/// <summary>Explicit transport choice. Creating a central never opens an adapter.</summary>
public static class LegacyPhoneRadio
{
    public static IPhoneSignerCentral Create(LegacyPhoneAdapter adapter, string? port = null) => adapter switch
    {
        LegacyPhoneAdapter.WindowsGatt => WindowsGatt(),
        LegacyPhoneAdapter.Broadcom => Broadcom(),
        LegacyPhoneAdapter.Bled112 when port != null => Bled112(port),
        _ => throw new ArgumentException("Select a compatible Bluetooth adapter.", nameof(adapter))
    };

    /// <summary>Windows 8+ only. The OS must expose a paired LE service interface.</summary>
    public static IPhoneSignerCentral WindowsGatt() => new RadioCentral(new WindowsGattRadio());

    /// <summary>Installed Broadcom Windows 7 BLE profile pack, with a compatible associated device.</summary>
    public static IPhoneSignerCentral Broadcom() => new RadioCentral(new WindowsGattRadio(new BroadcomGattSource()));

    /// <summary>A BLED112 running BGAPI firmware at the selected virtual COM port.</summary>
    public static IPhoneSignerCentral Bled112(string port) => new RadioCentral(new Bled112Radio(port));
}

internal static class PhoneGatt
{
    internal static readonly Guid Service = new("C19EFC63-1BA4-46FF-BB2F-55999BBA8864");
    internal static readonly Guid ToPhone = new("1CD9562E-5253-4A96-9CE7-3913EEC4552F");
    internal static readonly Guid ToComputer = new("008CA4F3-59A5-403D-9C3F-425C69157B08");
}

internal interface ILegacyRadio
{
    // Exactly one worker per central, including rapid Stop / Start during QR renewal.
    void Run(RadioSession session);
}

internal sealed class RadioCentral(ILegacyRadio radio) : IPhoneSignerCentral
{
    private readonly object _gate = new();
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private readonly Dictionary<string, (long Until, int Misses)> _backoff = new(StringComparer.Ordinal);
    private RadioSession? _current;
    private Task _tail = Task.CompletedTask;
    public event Action<PhoneSignerAvailability>? AvailabilityChanged;
    public event Action<IPhoneSignerLink, string>? Connected;

    public void Start()
    {
        lock (_gate)
        {
            if (_current != null) return;
            var session = _current = new RadioSession(this);
            _tail = _tail.ContinueWith(_ => Run(session), CancellationToken.None,
                TaskContinuationOptions.LongRunning, TaskScheduler.Default);
        }
    }

    private void Run(RadioSession session)
    {
        try
        {
            session.Token.ThrowIfCancellationRequested();
            radio.Run(session);
        }
        catch (UnauthorizedAccessException) { Report(session, PhoneSignerAvailability.Unauthorized); }
        catch (Exception) { Report(session, PhoneSignerAvailability.Unsupported); }
        finally
        {
            lock (_gate)
                if (_current == session) _current = null;
            // Only the worker knows when the adapter has stopped waiting on the token's handle.
            session.Dispose();
        }
    }

    public void Stop()
    {
        RadioSession? session;
        lock (_gate) { session = _current; _current = null; }
        session?.Stop();
    }

    internal void Report(RadioSession session, PhoneSignerAvailability value)
    {
        lock (_gate)
            if (_current == session) AvailabilityChanged?.Invoke(value);
    }

    internal bool Eligible(RadioSession session, string id)
    {
        lock (_gate)
        {
            if (_current != session) return false;
            long now = _clock.ElapsedMilliseconds;
            if (_backoff.TryGetValue(id, out var state)) return now >= state.Until;
            return _backoff.Count < 256 || _backoff.Values.Any(item => item.Until <= now);
        }
    }

    private void Store(string id, long until, int misses)
    {
        if (_backoff.Count >= 256 && !_backoff.ContainsKey(id))
        {
            // Never evict an active exclusion to make room for a new advertisement.
            var oldest = _backoff.OrderBy(p => p.Value.Until).First();
            if (oldest.Value.Until > _clock.ElapsedMilliseconds) return;
            _backoff.Remove(oldest.Key);
        }
        _backoff[id] = (until, misses);
    }

    public void Ignore(string phone, TimeSpan duration)
    {
        lock (_gate)
        {
            // Handshake outcomes and their delays belong to PhoneSignerComputer.
            long delay = (long)Math.Ceiling(Math.Max(0, duration.TotalMilliseconds));
            Store(phone, _clock.ElapsedMilliseconds + delay, 0);
        }
    }

    public void ResetBackoff() { lock (_gate) _backoff.Clear(); }

    internal void Failed(RadioSession session, string id)
    {
        lock (_gate)
        {
            if (_current != session) return;
            _backoff.TryGetValue(id, out var last);
            if (last.Until > _clock.ElapsedMilliseconds) return;
            Store(id, _clock.ElapsedMilliseconds + Math.Min(120_000, 1500 << last.Misses),
                Math.Min(7, last.Misses + 1));
        }
    }

    internal RadioConnection Attach(RadioSession session, string peer)
    {
        lock (_gate)
        {
            if (!Eligible(session, peer) || session.Connection?.IsOpen == true)
                throw new OperationCanceledException();
            _backoff.Remove(peer);
            var connection = session.Connection = new RadioConnection();
            if (Connected is { } notify) notify(connection.Link, peer);
            else connection.Close();
            return connection;
        }
    }
}

internal sealed class RadioSession : IDisposable
{
    private readonly RadioCentral _owner;
    private readonly object _lifetime = new();
    private readonly CancellationTokenSource _stop = new();
    private PhoneSignerAvailability _last;
    internal RadioConnection? Connection;
    internal CancellationToken Token { get; }

    internal RadioSession(RadioCentral owner)
    {
        _owner = owner;
        Token = _stop.Token;
    }

    internal void Ready() => Report(PhoneSignerAvailability.Ready);
    internal void Report(PhoneSignerAvailability availability)
    {
        if (_last == availability) return;
        _last = availability;
        _owner.Report(this, availability);
    }
    internal bool Eligible(string peer) => _owner.Eligible(this, peer);
    internal RadioConnection Attach(string peer) => _owner.Attach(this, peer);
    internal void Failed(string peer) => _owner.Failed(this, peer);

    internal void Stop()
    {
        // Central.Stop may have captured this session just before the worker exited.
        // The cached token can still report cancellation after its source was disposed.
        lock (_lifetime)
            if (!Token.IsCancellationRequested) _stop.Cancel();
        Connection?.Close();
    }

    public void Dispose()
    {
        try { Stop(); }
        finally { lock (_lifetime) _stop.Dispose(); }
    }
}

internal sealed class RadioWrite(byte[] data)
{
    private readonly TaskCompletionSource<bool> _ack = new(TaskCreationOptions.RunContinuationsAsynchronously);
    internal byte[] Data { get; } = data;
    internal Task<bool> Result => _ack.Task;
    internal void Complete() => _ack.TrySetResult(true);
    internal void Fail() => _ack.TrySetResult(false);
}

// Only one ATT write may be outstanding. Completing a write means the phone
// acknowledged it. Closing fails both queued and in-flight data without replay.
internal sealed class RadioConnection
{
    internal PhoneSignerRecordLink Link { get; }
    internal bool IsOpen => Link.IsOpen;
    private readonly SemaphoreSlim _serial = new(1, 1);
    private readonly object _gate = new();
    private RadioWrite? _pending;
    private bool _sent, _closed;

    internal RadioConnection() => Link = new PhoneSignerRecordLink(WriteAsync, End);

    internal void Received(byte[] data)
    {
        if (data.Length is 0 or > 512) Close();
        else Link.Received(data);
    }

    private async Task WriteAsync(byte[] framed)
    {
        await _serial.WaitAsync().ConfigureAwait(false);
        try
        {
            // ATT MTU 23 is guaranteed on both legacy paths. Avoid long writes.
            foreach (var piece in PhoneSignerRecordStream.Pieces(framed, 20))
            {
                var write = new RadioWrite(piece);
                lock (_gate)
                {
                    if (_closed) throw new PhoneSignerLinkException();
                    _pending = write;
                    _sent = false;
                    Monitor.PulseAll(_gate);
                }
                if (!await write.Result.ConfigureAwait(false)) throw new PhoneSignerLinkException();
            }
        }
        finally { _serial.Release(); }
    }

    internal bool TryWrite(out RadioWrite? write, int waitMilliseconds = 0)
    {
        lock (_gate)
        {
            if (waitMilliseconds > 0 && !_closed && (_pending == null || _sent))
                Monitor.Wait(_gate, waitMilliseconds);
            write = _closed || _sent ? null : _pending;
            if (write == null) return false;
            _sent = true;
            return true;
        }
    }

    internal void Close() => Link.Close();
    private void End()
    {
        lock (_gate)
        {
            _closed = true;
            _pending?.Fail();
            _pending = null;
            Monitor.PulseAll(_gate);
        }
    }
}
