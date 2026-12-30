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
    internal static byte[] SetSigningKeySha1(byte key) => [0, 0x22, 0x41, 0xB6, 6, 0x80, 1, 0x02, 0x84, 1, key];
    internal static byte[] SetDigest(ReadOnlySpan<byte> digest) =>
        digest.Length == 32 ? [0, 0x2A, 0x90, 0xA0, 34, 0x90, 32, .. digest, 32] : throw Invalid();
    internal static byte[] SetSha1DigestInfo(byte[] info) =>
        info.Length == 35 ? [0, 0x2A, 0x90, 0xA0, 0x25, 0x90, 0x23, .. info, 0x23] : throw Invalid();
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
        UsbTokenTrust.ValidateDigestInfo(info);
        var sha1 = PhoneSignerDigestPolicy.Algorithm(info) == HashAlgorithmName.SHA1;
        // SHA-1 is the captured md940 MPass contract (2026-12-30): algorithm reference 0x02 with
        // the full DigestInfo as the hash input. Other profiles stay SHA-256-only, refused before PIN.
        if (sha1 && _profile != IDPrimeProfile.Md940)
            throw new CardException(CardErrorKind.Format, "SafeNet IDPrime SHA-1 requires the md940 profile.");
        _transport.BeginExclusive(required: true);
        try
        {
            // The selected certificate alone cannot detect a changed key or PIN role.
            var live = Discover().SingleOrDefault(selected.SameBinding) ?? throw Changed();
            if (!_trust.IsEligible(live.Der) || !_atr.AsSpan().SequenceEqual(_transport.Atr)) throw Changed();
            ensureEnabled?.Invoke();
            Verify(live.PinReference, pin);
            ensureEnabled?.Invoke();
            byte[] expectedEcho;
            byte[] hashCommand;
            if (sha1)
            {
                Exchange(SetSigningKeySha1(live.KeyReference), 0);
                hashCommand = SetSha1DigestInfo(info);
                expectedEcho = info;
            }
            else
            {
                Exchange(SetSigningKey(live.KeyReference), 0);
                hashCommand = SetDigest(info.AsSpan(^32));
                expectedEcho = info.AsSpan(^32).ToArray();
            }
            var echo = Case4(hashCommand, expectedEcho.Length);
            if (!CryptographicOperations.FixedTimeEquals(expectedEcho, echo)) throw Invalid();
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

    // MARK: - Holder PIN change (md940 physical user role, TOK-18)

    /// <summary>
    /// Non-consuming public user-PIN status: the vendor's GET DATA PIN-info query (capture
    /// 2026-12-30). DF21[0] is the remaining count in any authentication state; no PIN is sent
    /// and no attempt is spent.
    /// </summary>
    internal TokenPinRetries UserPinStatus()
    {
        _transport.BeginExclusive(required: true);
        try { return ReadUserPinStatus(); }
        finally { _transport.EndExclusive(unpower: true); }
    }

    private TokenPinRetries ReadUserPinStatus()
    {
        Exchange(SelectApplication, 0);
        byte[] command = [0x00, 0xCB, 0x00, 0xFF, 0x05, 0xA0, 0x03, 0x83, 0x01, 0x11, 0x00];
        var data = Case4(command, 256);
        var obj = FindTlv(data, 0xA0) ?? throw Invalid();
        if (FindTlv(obj, 0x83) is not [0x11]) throw Invalid();
        var counters = FindTlv(obj, 0xDF21);
        if (counters is not { Length: >= 1 }) throw Invalid();
        if (FindTlv(obj, 0xDF28) is not [0x10]) throw Invalid();
        return new TokenPinRetries(TokenPinCounterMeaning.Remaining, counters[0]);
    }

    /// <summary>
    /// One authenticated holder change of the md940 physical user PIN, exactly as the vendor and
    /// OpenSC send it: 00 24 00 11 20 + current(16)‖new(16), zero-padded. The current value
    /// authenticates inside the change; there is no prior VERIFY, no retry-maximum parameter, no
    /// second attempt and no role/driver fallback. Input validation, freshness and the retry-budget
    /// guard always apply; the evidence gate is bypassed only under the owner override.
    /// </summary>
    internal TokenPinChangeOutcome ChangeUserPIN(string current, string replacement, string confirmation,
        string reader, string insertion, byte[] expectedCertificate, bool holderConsent,
        TokenPinChangeEvidence? evidence = null, TokenPinLinkMode? mode = null,
        Action<TokenPinChangeStep>? progress = null, Action? ensureEnabled = null)
    {
        if (Interlocked.Exchange(ref _consumed, 1) != 0) throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
        if (_profile != IDPrimeProfile.Md940) throw new TokenPinChangeStop(TokenPinChangeStopKind.UnsupportedProfile);
        if (!_transport.IsLocalReader) throw new TokenPinChangeStop(TokenPinChangeStopKind.NotLocalReader);
        if (string.IsNullOrEmpty(reader) || !string.Equals(reader, _transport.ReaderName, StringComparison.Ordinal))
            throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
        if (!holderConsent) throw new TokenPinChangeStop(TokenPinChangeStopKind.ConsentRequired);
        var selected = _choices.FirstOrDefault(c => c.Der.AsSpan().SequenceEqual(expectedCertificate));
        if (selected is null || selected.PinReference == 0x83) throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
        var policy = TokenPinChangeEvidenceRegistry.Md940UserPolicy;
        if (TokenPinChangeContract.Validate(current, replacement, confirmation, policy) is { } issue)
            throw TokenPinChangeStop.Input(issue);
        evidence ??= TokenPinChangeEvidenceRegistry.Md940User;
        var linkMode = mode ?? TokenPinChangeEvidenceRegistry.Md940UserMode;

        void CheckEnabled()
        {
            ensureEnabled?.Invoke();
            if (!_atr.AsSpan().SequenceEqual(_transport.Atr)) throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
        }

        CheckEnabled();
        _transport.BeginExclusive(required: true);
        try
        {
            progress?.Invoke(TokenPinChangeStep.CheckingCard);
            CheckEnabled();
            if (Discover().SingleOrDefault(selected.SameBinding) is null) throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
            progress?.Invoke(TokenPinChangeStep.ReadingStatus);
            TokenPinRetries retries;
            try { retries = ReadUserPinStatus(); }
            catch { throw new TokenPinChangeStop(TokenPinChangeStopKind.StatusUnknown); }
            if (!retries.HasExactRemaining || (retries.Value ?? 0) < 2 || retries.Low)
                throw TokenPinChangeStop.RetryBudgetUnsafe(retries.Value);

            var accounts = _choices.Where(c => c.PinReference != 0x83)
                .Select(c => "token-v1:idprime:user:" + Sha256Hex(c.Der)).Distinct(StringComparer.Ordinal).OrderBy(a => a, StringComparer.Ordinal).ToArray();
            var deviceBinding = "atr:" + Hex.Encode(_atr).ToLowerInvariant();
            var target = new TokenPinChangeTarget(TokenPinChangeProfile.Md940, TokenPinChangeRole.User,
                TokenPinChangeTransport.LocalReader, _transport.ReaderName, insertion, Sha256Hex(expectedCertificate),
                $"md940-key-{selected.KeyReference}-user", deviceBinding);
            var scope = new TokenPinAffectedScope(TokenPinScopeKind.ExactDeviceRole, deviceBinding, accounts,
                TokenPinChangeEvidenceRegistry.CaptureReport);
            var issues = TokenPinChangeContract.Assess(target, policy, retries, evidence, linkMode, scope);
            if (issues.Count > 0 && !TokenPinChangeAcceptance.OwnerValidating) throw TokenPinChangeStop.Preparation(issues);

            // Consent may outlive the card: re-read identity and role before sending any secret.
            CheckEnabled();
            if (Discover().SingleOrDefault(selected.SameBinding) is null) throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
            progress?.Invoke(TokenPinChangeStep.Changing);
            var command = new byte[37];
            command[1] = 0x24;
            command[3] = 0x11;
            command[4] = 0x20;
            Encoding.ASCII.GetBytes(current, 0, current.Length, command, 5);
            Encoding.ASCII.GetBytes(replacement, 0, replacement.Length, command, 21);
            TokenPinChangeReply reply;
            var trusted = false;
            var refusalProvesNoMutation = false;
            int? remainingAfter = null;
            try
            {
                var response = _transport.Transmit(command);
                if (response.Length != 2)
                {
                    reply = TokenPinChangeReply.Malformed;
                }
                else
                {
                    var status = (ushort)(response[0] << 8 | response[1]);
                    switch (status)
                    {
                        case 0x9000:
                            reply = TokenPinChangeReply.Success; trusted = true; break;
                        case >= 0x63C0 and <= 0x63CF:
                            // ISO semantics: a wrong current value refuses before writing the new one.
                            reply = TokenPinChangeReply.WrongCurrent; trusted = true; refusalProvesNoMutation = true;
                            remainingAfter = status & 15; break;
                        case 0x6983:
                            reply = TokenPinChangeReply.Blocked; trusted = true; refusalProvesNoMutation = true;
                            remainingAfter = 0; break;
                        default:
                            reply = TokenPinChangeReply.OtherRefusal; break;
                    }
                }
            }
            catch { reply = TokenPinChangeReply.TransportFailure; }
            finally { CryptographicOperations.ZeroMemory(command); }

            var result = TokenPinChangeContract.Classify(TokenPinChangeStage.ChangeDispatched, reply, trusted,
                refusalProvesNoMutation, remainingAfter);
            if (result.Kind == TokenPinChangeResultKind.Changed)
            {
                // A failed public postcheck qualifies the confirmation; it never reopens the change.
                bool postcheck;
                try { ReadUserPinStatus(); postcheck = true; }
                catch { postcheck = false; }
                result = TokenPinChangeContract.Classify(TokenPinChangeStage.ChangeConfirmed, TokenPinChangeReply.Success,
                    trusted: true, postcheckUnavailable: !postcheck);
            }
            progress?.Invoke(TokenPinChangeStep.Done);
            return new TokenPinChangeOutcome(result,
                result.VaultImpact == TokenPinVaultImpact.InvalidateAffected ? accounts : Array.Empty<string>());
        }
        finally { _transport.EndExclusive(unpower: true); }
    }

    /// <summary>Find the first BER-TLV value for a tag (single- or two-byte) in a constructed blob.</summary>
    private static byte[]? FindTlv(byte[] data, int tag)
    {
        var offset = 0;
        while (offset < data.Length)
        {
            int t = data[offset++];
            if ((t & 0x1F) == 0x1F)
            {
                if (offset >= data.Length) return null;
                t = (t << 8) | data[offset++];
            }
            if (offset >= data.Length) return null;
            int length = data[offset++];
            if (length > 0x80)
            {
                var count = length & 0x7F;
                if (count is 0 or > 2 || offset + count > data.Length) return null;
                length = 0;
                for (var i = 0; i < count; i++) length = (length << 8) | data[offset++];
            }
            if (length < 0 || offset + length > data.Length) return null;
            if (t == tag) return data.AsSpan(offset, length).ToArray();
            offset += length;
        }
        return null;
    }

    private static string Sha256Hex(byte[] der) => Convert.ToHexString(SHA256.HashData(der)).ToLowerInvariant();

    private static CardException Changed() => new(CardErrorKind.CardChanged,
        "The selected SafeNet IDPrime identity changed or this signing session has ended.");
    private static CardException PinOutcomeUnknown() => new(CardErrorKind.CardNotResponding,
        "SafeNet PIN outcome unknown. Stop and check the token before another attempt.");
    private static CardException Invalid() => new(CardErrorKind.UnexpectedResponse, "Unexpected SafeNet IDPrime response.");
}
