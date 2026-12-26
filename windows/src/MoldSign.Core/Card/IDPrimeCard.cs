using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Text;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

internal enum IDPrimeProfile { Md930, Md930Plus, Md940 }

/// <summary>
/// The SafeNet IDPrime RSA signing profiles. Discovery and signing are separate short transactions.
/// Only the public files are read before consent. No PIN probe, login fallback or signing retry.
/// </summary>
internal sealed partial class IDPrimeCard : IUsbSigningToken
{
    private readonly ICardTransport _transport;
    private readonly byte[] _atr;
    private readonly IDPrimeProfile _profile;
    private readonly UsbTokenTrust _trust;
    private readonly IReadOnlyList<IDPrimeIdentity> _choices;
    private int _consumed;

    internal static bool Matches(byte[]? atr) => TokenRecognizer.IDPrimeProfileFor(atr) is not null;
    internal static byte[] SelectApplication => [0, 0xA4, 4, 0x0C, 11, 0xA0, 0, 0, 0, 0x18, 0x80, 0, 0, 0, 6, 0x62];
    internal static byte[] SetSigningKey(byte key) => [0, 0x22, 0x41, 0xB6, 6, 0x80, 1, 0x42, 0x84, 1, key];
    internal static byte[] SetDigest(ReadOnlySpan<byte> digest) =>
        digest.Length == 32 ? [0, 0x2A, 0x90, 0xA0, 34, 0x90, 32, .. digest, 32] : throw Invalid();
    internal static byte[] ComputeSignature => [0, 0x2A, 0x9E, 0x9A, 0];
    public TokenFamily Family => TokenFamily.IdPrime;
    public IReadOnlyList<byte[]> Certificates => _choices.Select(c => (byte[])c.Der.Clone()).ToArray();
    public bool UsesSignaturePin(byte[] der) => Selected(der).PinReference == 0x83;

    internal IDPrimeCard(ICardTransport transport, bool enabled)
        : this(transport, enabled, ChainCertificates.MdqSign, ChainCertificates.MdTrustCa) { }

    internal IDPrimeCard(ICardTransport transport, bool enabled, byte[] issuer, byte[] root)
    {
        var atr = transport.Atr;
        if (!enabled || TokenRecognizer.IDPrimeProfileFor(atr) is not { } profile)
            throw new CardException(CardErrorKind.UnsupportedToken, "SafeNet IDPrime disabled or unsupported.");
        _atr = (byte[])atr!.Clone();
        _profile = profile;
        _transport = transport;
        _trust = new UsbTokenTrust(issuer, root);
        transport.BeginExclusive(required: true);
        try { _choices = Discover().Where(c => _trust.IsEligible(c.Der)).ToArray(); }
        finally { transport.EndExclusive(); }
        if (_choices.Count == 0)
            throw new CardException(CardErrorKind.UnexpectedResponse, "No eligible MDQSign IDPrime certificate.");
    }

    private IDPrimeIdentity Selected(byte[] der) =>
        _choices.SingleOrDefault(c => c.Der.AsSpan().SequenceEqual(der)) ?? throw Changed();

    public byte[] Sign(byte[] digestInfo, string pin, byte[] expectedCertificate, Action? ensureEnabled = null)
    {
        if (Interlocked.Exchange(ref _consumed, 1) != 0) throw Changed();
        var selected = Selected(expectedCertificate);
        if (!TokenRecognizer.IsValidIDPrimePin(pin))
            throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid SafeNet IDPrime PIN format.");
        var info = (byte[])digestInfo.Clone();
        UsbTokenTrust.ValidateDigestInfo(info, sha256Only: true);
        var digest = info.AsSpan(^32);
        _transport.BeginExclusive(required: true);
        try
        {
            // The selected certificate alone cannot detect a changed key or PIN role.
            var live = Discover().SingleOrDefault(selected.SameBinding) ?? throw Changed();
            if (!_trust.IsEligible(live.Der) || !_atr.AsSpan().SequenceEqual(_transport.Atr)) throw Changed();
            ensureEnabled?.Invoke();
            Verify(live.PinReference, pin);
            ensureEnabled?.Invoke();
            Exchange(SetSigningKey(live.KeyReference), 0);
            var echo = Case4(SetDigest(digest), 32);
            if (!CryptographicOperations.FixedTimeEquals(digest, echo)) throw Invalid();
            var signature = Exchange(ComputeSignature, live.SignatureBytes);
            if (signature.Length != live.SignatureBytes || !PhoneSignerDigestPolicy.Verify(signature, info, live.Der))
                throw new CardException(CardErrorKind.UnexpectedResponse, "SafeNet IDPrime signature did not verify.");
            return signature;
        }
        finally { _transport.EndExclusive(unpower: true); }
    }

    private void Verify(byte reference, string pin)
    {
        var length = _profile == IDPrimeProfile.Md940 ? 16 : pin.Length;
        var command = new byte[5 + length];
        command[1] = 0x20;
        command[3] = reference;
        command[4] = (byte)length;
        Encoding.ASCII.GetBytes(pin, 0, pin.Length, command, 5);
        byte[] response;
        try { response = _transport.Transmit(command); }
        catch (Exception) { throw PinOutcomeUnknown(); }
        finally { CryptographicOperations.ZeroMemory(command); }
        if (response is [0x90, 0]) return;
        if (response is [0x63, >= 0xC0 and <= 0xCF] or [0x69, 0x83])
            throw CardException.FromStatusWord((ushort)(response[0] << 8 | response[1]), "SafeNet IDPrime");
        throw PinOutcomeUnknown();
    }

    private IReadOnlyList<IDPrimeIdentity> Discover()
    {
        if (!_atr.AsSpan().SequenceEqual(_transport.Atr)) throw Changed();
        byte[] Metadata(ushort fid, int limit)
        {
            Exchange(SelectApplication, 0);
            return ReadFile(fid, byPath: true, limit);
        }
        var containers = Metadata(0x0204, 100 * 86);
        var references = _profile == IDPrimeProfile.Md940 ? Metadata(0x0005, 256 * 8) : null;
        var index = Metadata(0x0101, 8192);
        return IDPrimeIdentity.Read(_profile, containers, references, index,
            fid => ReadFile(fid, byPath: false, IDPrimeIdentity.CertificateLimit));
    }

    private byte[] ReadFile(ushort fid, bool byPath, int limit)
    {
        var fci = Case4([0, 0xA4, byPath ? (byte)8 : (byte)0, 0, 2, (byte)(fid >> 8), (byte)fid, 0], 512);
        var length = FileLength(fci, fid);
        if (length < 1 || length > limit) throw Invalid();
        var data = new byte[length];
        for (var offset = 0; offset < length;)
        {
            var count = Math.Min(0xE0, length - offset);
            var bytes = Exchange([0, 0xB0, (byte)(offset >> 8), (byte)offset, (byte)count], count);
            if (bytes.Length != count) throw Invalid();
            bytes.CopyTo(data, offset);
            offset += count;
        }
        return data;
    }

    // Parse only the EF size and optional identifier from the FCI/FCP. Skip opaque proprietary fields.
    internal static int FileLength(ReadOnlySpan<byte> fci, ushort fid)
    {
        int? size = null;
        var hasIdentifier = false;
        void ReadFields(ReadOnlySpan<byte> fields, bool allowFcp)
        {
            while (!fields.IsEmpty)
            {
                var tag = fields[0];
                AsnDecoder.ReadEncodedValue(fields, AsnEncodingRules.DER, out var start, out var length, out var used);
                var value = fields.Slice(start, length);
                if (tag == 0x62 && allowFcp) ReadFields(value, false);
                if (tag == 0x83)
                {
                    if (hasIdentifier || length != 2 || (value[0] << 8 | value[1]) != fid) throw Invalid();
                    hasIdentifier = true;
                }
                if (tag is 0x80 or 0x81)
                {
                    if (size is not null || length is < 1 or > 2) throw Invalid();
                    size = length == 1 ? value[0] : value[0] << 8 | value[1];
                }
                fields = fields[used..];
            }
        }
        try
        {
            if (fci.IsEmpty || fci[0] is not (0x6F or 0x62)) throw Invalid();
            AsnDecoder.ReadEncodedValue(fci, AsnEncodingRules.DER, out var start, out var length, out var used);
            if (used != fci.Length) throw Invalid();
            ReadFields(fci.Slice(start, length), fci[0] == 0x6F);
            return size ?? throw Invalid();
        }
        catch (AsnContentException) { throw Invalid(); }
    }

    // T=0 sends the data first and collects its reply via 61xx. Case 2 and 3 stay intact.
    private byte[] Case4(byte[] command, int limit) =>
        Exchange(_transport.UsesT0 ? command.AsSpan(..^1).ToArray() : command, limit);

    // 61xx fetches the continuation of the same response. Never repeat the original command.
    private byte[] Exchange(byte[] command, int limit)
    {
        byte[] result = [];
        for (var part = 0; part < 16; part++)
        {
            var response = _transport.Transmit(command);
            if (response.Length < 2 || response.Length - 2 > limit - result.Length) throw Invalid();
            if (response.Length > 2) result = [.. result, .. response.AsSpan(..^2)];
            if (response is [.., 0x90, 0]) return result;
            if (response[^2] != 0x61 || result.Length >= limit) throw Invalid();
            command = [0, 0xC0, 0, 0, response[^1]];
        }
        throw Invalid();
    }

    private static CardException Changed() => new(CardErrorKind.CardChanged,
        "The selected SafeNet IDPrime identity changed or this signing session has ended.");
    private static CardException PinOutcomeUnknown() => new(CardErrorKind.CardNotResponding,
        "SafeNet PIN outcome unknown. Stop and check the token before another attempt.");
    private static CardException Invalid() => new(CardErrorKind.UnexpectedResponse, "Unexpected SafeNet IDPrime response.");
}
