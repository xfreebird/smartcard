namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// What the computer shows as a QR code and the phone opens as a link (spec/phone-signer.md §2).
/// It carries the computer's public key and a one-time secret; nothing in it is useful after pairing.
/// </summary>
public sealed class PhoneSignerPairingOffer
{
    public const int SecretBytes = 16;
    /// <summary>A shown code stops working after this long.</summary>
    public static readonly TimeSpan Lifetime = TimeSpan.FromSeconds(300);

    /// <summary>Compressed P-256 point, 33 bytes.</summary>
    public byte[] ComputerKey { get; }
    public byte[] Secret { get; }
    public string ComputerName { get; }

    public PhoneSignerPairingOffer(byte[] computerKey, byte[] secret, string computerName)
    {
        ComputerKey = computerKey;
        Secret = secret;
        ComputerName = PhoneSignerContract.DeviceName(computerName);
    }

    /// <summary><c>esemnbun://pair?v=1&amp;k=…&amp;s=…&amp;n=…</c></summary>
    public string Url =>
        $"esemnbun://pair?v={PhoneSignerContract.ProtocolVersion}&k={Base64Url(ComputerKey)}&s={Base64Url(Secret)}"
        + $"&n={Uri.EscapeDataString(ComputerName)}";

    internal static string Base64Url(byte[] bytes) =>
        Convert.ToBase64String(bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=');
}

/// <summary>A phone this computer is paired with. Only public material.</summary>
/// <param name="Key">Compressed P-256 public key, 33 bytes.</param>
/// <param name="Certificate">The last certificate this phone announced, so its card can be shown while away.</param>
public sealed record PhoneSignerPeer(byte[] Key, string Name, DateTimeOffset PairedAt, byte[]? Certificate = null, TokenFamily? Token = null)
{
    public string Id => Convert.ToBase64String(Key);

    public bool Is(ReadOnlySpan<byte> key) => key.SequenceEqual(Key);
}

/// <summary>
/// Length-prefixed records over a byte pipe that delivers arbitrary chunks in order (Bluetooth GATT writes
/// and notifications). Two-byte big-endian length, then the record.
/// </summary>
public sealed class PhoneSignerRecordStream
{
    public const int MaxRecordBytes = 16 * 1024;

    private byte[] _buffer = [];

    public static byte[] Frame(ReadOnlySpan<byte> record)
    {
        if (record.Length is 0 or > MaxRecordBytes) throw new ArgumentException("Record size outside the contract", nameof(record));
        var framed = new byte[2 + record.Length];
        framed[0] = (byte)(record.Length >> 8);
        framed[1] = (byte)record.Length;
        record.CopyTo(framed.AsSpan(2));
        return framed;
    }

    /// <summary>
    /// The longest attribute value: no write or notification carries more, whatever packet size was negotiated
    /// (a 517-byte packet has room for 514 bytes, and the other side refuses them).
    /// </summary>
    public const int MaxPieceBytes = 512;

    /// <summary><paramref name="data"/> cut to what one write or notification carries.</summary>
    public static List<byte[]> Pieces(ReadOnlySpan<byte> data, int size)
    {
        var step = Math.Max(1, Math.Min(size, MaxPieceBytes));
        var pieces = new List<byte[]>((data.Length + step - 1) / step);
        for (var start = 0; start < data.Length; start += step) pieces.Add(data.Slice(start, Math.Min(step, data.Length - start)).ToArray());
        return pieces;
    }

    /// <summary>
    /// Adds received bytes and returns every record they complete. Throws on a length the contract forbids;
    /// the link is then closed, because nothing after it can be trusted to line up.
    /// </summary>
    public List<byte[]> Append(ReadOnlySpan<byte> chunk)
    {
        var buffer = new byte[_buffer.Length + chunk.Length];
        _buffer.CopyTo(buffer, 0);
        chunk.CopyTo(buffer.AsSpan(_buffer.Length));
        var records = new List<byte[]>();
        var offset = 0;
        while (buffer.Length - offset >= 2)
        {
            var length = buffer[offset] << 8 | buffer[offset + 1];
            if (length is 0 or > MaxRecordBytes)
            {
                _buffer = [];
                throw new InvalidDataException("Record length outside the contract");
            }
            if (buffer.Length - offset < 2 + length) break;
            records.Add(buffer.AsSpan(offset + 2, length).ToArray());
            offset += 2 + length;
        }
        _buffer = buffer.AsSpan(offset).ToArray();
        return records;
    }
}
