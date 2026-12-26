using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.Core;

// Before unpaired GATT discovery (Windows 10 Creators Update), Windows exposes
// only previously associated LE service interfaces. No device pairing is done
// here. The owner's app pairing is still verified by PhoneSignerComputer.
internal interface IWindowsGattSource
{
    bool HasRadio();
    IEnumerable<string> Services(CancellationToken token);
    IWindowsGattService Open(string path, CancellationToken token);
}

internal interface IWindowsGattService : IDisposable
{
    void Subscribe(Action<byte[]> receive);
    void Write(byte[] value);
    void CheckSubscription();
}

internal sealed class WindowsGattRadio : ILegacyRadio
{
    private readonly IWindowsGattSource _source;
    internal WindowsGattRadio(IWindowsGattSource? source = null) => _source = source ?? new WindowsGattSource();

    public void Run(RadioSession session)
    {
        var token = session.Token;
        do
        {
            token.ThrowIfCancellationRequested();
            if (!_source.HasRadio())
            {
                session.Report(PhoneSignerAvailability.PoweredOff);
                continue;
            }
            session.Ready();
            foreach (var path in _source.Services(token))
            {
                token.ThrowIfCancellationRequested();
                // This is an opaque in-memory backoff key, never a phone identity.
                using var sha = SHA256.Create();
                var peer = BitConverter.ToString(sha.ComputeHash(Encoding.Unicode.GetBytes(path)));
                if (!session.Eligible(peer)) continue;
                try { Connect(session, path, peer); }
                catch (IOException) { /* Device removed, out of range, or stale service. */ }
                session.Failed(peer);
            }
        } while (!token.WaitHandle.WaitOne(1000));
    }

    private void Connect(RadioSession session, string path, string peer)
    {
        var token = session.Token;
        using var service = _source.Open(path, token);
        RadioConnection? connection = null;
        service.Subscribe(bytes => Volatile.Read(ref connection)?.Received(bytes));
        service.CheckSubscription();
        token.ThrowIfCancellationRequested();
        var active = session.Attach(peer);
        Volatile.Write(ref connection, active);
        try
        {
            var sinceCheck = Stopwatch.StartNew();
            while (!token.IsCancellationRequested && active.IsOpen)
            {
                if (active.TryWrite(out var request, 100))
                {
                    token.ThrowIfCancellationRequested();
                    if (!active.IsOpen) break;
                    service.Write(request!.Data);
                    request.Complete();
                }
                if (sinceCheck.ElapsedMilliseconds >= 5000 && !token.IsCancellationRequested && active.IsOpen)
                {
                    // Win32 exposes value changes but has no link-disconnected
                    // callback. Check the subscription without sending app data.
                    service.CheckSubscription();
                    sinceCheck.Restart();
                }
            }
        }
        finally
        {
            Volatile.Write(ref connection, null);
            active.Close();
        }
    }
}
