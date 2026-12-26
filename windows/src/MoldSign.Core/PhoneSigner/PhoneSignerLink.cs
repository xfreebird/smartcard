using System.Threading.Channels;

namespace MoldSign.Core.PhoneSigner;

public enum PhoneSignerLinkFailure
{
    /// <summary>The other device went away or the link was closed locally.</summary>
    Closed,
}

public sealed class PhoneSignerLinkException(PhoneSignerLinkFailure failure = PhoneSignerLinkFailure.Closed)
    : Exception($"Phone signer link: {failure}")
{
    public PhoneSignerLinkFailure Failure { get; } = failure;
}

/// <summary>
/// An ordered, reliable pipe of whole records between one computer and one phone. Bluetooth today; the
/// protocol above it does not depend on the carrier.
/// </summary>
public interface IPhoneSignerLink
{
    bool IsOpen { get; }

    Task SendAsync(byte[] record);

    /// <summary>The next whole record. Throws <see cref="PhoneSignerLinkException"/> once the link has ended.</summary>
    Task<byte[]> ReceiveAsync();

    /// <summary>Ends the link; a waiting <see cref="ReceiveAsync"/> throws. Safe to call more than once.</summary>
    void Close();
}

/// <summary>
/// One conversation over a connection that carries bytes (a Bluetooth GATT connection). The carrier feeds
/// received bytes in and provides <c>write</c>, which delivers one framed record, in order.
/// </summary>
public sealed class PhoneSignerRecordLink : IPhoneSignerLink
{
#if LEGACY
    private readonly Channel<byte[]> _incoming = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(64)
        { SingleReader = true, FullMode = BoundedChannelFullMode.Wait });
#else
    private readonly Channel<byte[]> _incoming = Channel.CreateUnbounded<byte[]>(new UnboundedChannelOptions { SingleReader = true });
#endif
    private readonly Lock _lock = new();
    private readonly PhoneSignerRecordStream _stream = new();
    private readonly Func<byte[], Task> _write;
    private readonly Action _closing;
    private bool _closed;

    /// <param name="write">Sends one framed record; completes when the other device has all of it.</param>
    /// <param name="closing">Runs once, when either side ends the conversation.</param>
    public PhoneSignerRecordLink(Func<byte[], Task> write, Action closing)
    {
        _write = write;
        _closing = closing;
    }

    public bool IsOpen
    {
        get { lock (_lock) return !_closed; }
    }

    /// <summary>Bytes from the other device, in arrival order.</summary>
    public void Received(ReadOnlySpan<byte> bytes)
    {
        List<byte[]> records;
        lock (_lock)
        {
            if (_closed) return;
            try
            {
                records = _stream.Append(bytes);
            }
            catch (InvalidDataException)
            {
                records = [];
                _closed = true;
            }
            foreach (var record in records)
            {
                if (_incoming.Writer.TryWrite(record)) continue;
                _closed = true;
                break;
            }
            if (!_closed) return;
        }
        Finish();
    }

    public async Task SendAsync(byte[] record)
    {
        if (!IsOpen) throw new PhoneSignerLinkException();
        await _write(PhoneSignerRecordStream.Frame(record)).ConfigureAwait(false);
    }

    public async Task<byte[]> ReceiveAsync()
    {
        try
        {
            return await _incoming.Reader.ReadAsync().ConfigureAwait(false);
        }
        catch (ChannelClosedException)
        {
            throw new PhoneSignerLinkException();
        }
    }

    public void Close()
    {
        lock (_lock)
        {
            if (_closed) return;
            _closed = true;
        }
        Finish();
    }

    private void Finish()
    {
        // Records already received are still delivered; after them every read throws.
        if (_incoming.Writer.TryComplete()) _closing();
    }
}
