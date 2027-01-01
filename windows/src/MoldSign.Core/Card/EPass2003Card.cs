using System.Security.Cryptography;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

/// <summary>
/// One ePass2003 selection and at most one login. The caller owns the transport. Windows can reset a card
/// after five idle seconds, so discovery and signing use separate transactions with a fresh identity check.
/// </summary>
internal sealed partial class EPass2003Card : IUsbSigningToken
{
    private static readonly byte[] s_atr = Hex.Decode("3B9F958131FE9F006646530540081871DF000000000053");
    internal static readonly byte[] TdeaAtr = Hex.Decode("3B9F958131FE9F006646530540301871DF00000000006B");
    internal static bool IsAes(byte[]? atr) => atr.AsSpan().SequenceEqual(s_atr);
    private static readonly byte[] s_application = Hex.Decode("6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF");
    private readonly ICardTransport _transport;
    private readonly IReadOnlyList<EPass2003Objects> _identities;
    private readonly UsbTokenTrust _trust;
    private int _consumed;

    internal static bool Matches(byte[]? atr) => IsAes(atr) || atr.AsSpan().SequenceEqual(TdeaAtr);
    internal static bool IsValidPin(string pin) =>
        pin is { Length: >= 4 and <= 16 } && pin.All(c => c is >= ' ' and <= '~');

    public TokenFamily Family => TokenFamily.EPass2003;
    public IReadOnlyList<byte[]> Certificates => _identities.Select(identity => identity.Certificate).ToArray();

    internal byte[] Certificate => _identities.Count == 1 ? _identities[0].Certificate :
        throw new CardException(CardErrorKind.CardChanged, "Select an ePass2003 signing certificate.");

    internal EPass2003Card(ICardTransport transport, bool enabled)
        : this(transport, enabled, ChainCertificates.MdqSign, ChainCertificates.MdTrustCa) { }

    // The simulator supplies a complete synthetic chain. Every path checks the issuer and root.
    internal EPass2003Card(ICardTransport transport, bool enabled, byte[] issuer, byte[] root)
    {
        if (!enabled || !Matches(transport.Atr))
            throw new CardException(CardErrorKind.UnsupportedToken, "ePass2003 disabled or unsupported.");
        _transport = transport;
        _trust = new UsbTokenTrust(issuer, root);
        IReadOnlyList<EPass2003Objects> objects;
        transport.BeginExclusive(required: true);
        try
        {
            using var channel = new EPass2003Channel(transport);
            objects = ReadObjects(channel);
        }
        finally { transport.EndExclusive(); }
        _identities = objects.Where(identity => _trust.IsEligible(identity.Certificate)).ToArray();
        if (_identities.Count == 0) throw InvalidIdentity();
    }

    private static IReadOnlyList<EPass2003Objects> ReadObjects(EPass2003Channel channel)
    {
        var df = channel.Send(0xA4, 0, 0, [0x20, 3], le: 0);
        if (!df.AsSpan().SequenceEqual(s_application))
            throw new CardException(CardErrorKind.UnsupportedToken, "Unsupported ePass2003 application.");
        return LoadObjects(channel);
    }

    // The application stays selected for the whole transaction. A second look at it does not select it again.
    private static IReadOnlyList<EPass2003Objects> LoadObjects(EPass2003Channel channel)
    {
        return EPass2003Objects.LoadAll(ReadFile(channel, 0x6F01, 1500), (fid, size) => ReadFile(channel, fid, size));
    }

    private static byte[] ReadFile(EPass2003Channel channel, ushort fid, int size)
    {
        if (size is < 1 or > 4096) throw Invalid();
        byte[] file = [(byte)(fid >> 8), (byte)fid];
        var fci = channel.Send(0xA4, 0, 0, file, le: 0);
        byte[] expected = [0x6F, 0x16, 0x80, 2, (byte)(size >> 8), (byte)size, 0x82, 2, 1, 0,
            0x83, 2, .. file, 0x86, 8, 0x90, 0x96, 0xFF, 0x96, 0xFF, 0xFF, 0xFF, 0xFF];
        if (!fci.AsSpan().SequenceEqual(expected)) throw Invalid();
        var result = new byte[size];
        for (var offset = 0; offset < size;)
        {
            var count = Math.Min(0x738, size - offset);
            var chunk = channel.Send(0xB0, (byte)(offset >> 8), (byte)offset, le: (ushort)count);
            if (chunk.Length != count) throw Invalid();
            chunk.CopyTo(result, offset);
            offset += count;
        }
        return result;
    }

    /// <summary>
    /// Read the configured user-PIN ceiling from DF2003/EF9F00 on the two exact local profiles.
    /// Neither byte establishes remaining attempts. This consumes the selection without a PIN operation.
    /// </summary>
    internal TokenPinRetries ReadUserPinLimit(string reader, byte[] expectedCertificate, Action? ensureEnabled = null)
    {
        if (Interlocked.Exchange(ref _consumed, 1) != 0 || expectedCertificate is not { Length: > 0 and <= 4096 })
            throw Changed();
        var expected = (byte[])expectedCertificate.Clone();
        var selected = _identities.Where(identity => identity.Matches(expected)).ToArray();
        if (selected.Length != 1) throw Changed();

        void CheckTarget()
        {
            ensureEnabled?.Invoke();
            if (!_transport.IsLocalReader || string.IsNullOrEmpty(reader) ||
                !string.Equals(reader, _transport.ReaderName, StringComparison.Ordinal) || !Matches(_transport.Atr) ||
                !_trust.IsEligible(expected)) throw Changed();
        }

        CheckTarget();
        _transport.BeginExclusive(required: true);
        try
        {
            using var channel = new EPass2003Channel(_transport);
            // Discovery and this read have separate transactions. Rebind before the metadata read.
            if (ReadObjects(channel).Count(selected[0].SameBinding) != 1) throw Changed();
            CheckTarget();
            var file = ReadFile(channel, 0x9F00, 2);
            CheckTarget();
            var maximum = file[0];
            if (maximum is < 1 or > 15) throw Invalid();
            return new TokenPinRetries(Maximum: maximum);
        }
        finally { _transport.EndExclusive(unpower: true); }
    }

    // MARK: - Holder PIN change (COS 40 08 18 and 40 30 18 user role, TOK-18, TOK-23)

    /// <summary>
    /// One authenticated holder change, exactly as the Windows vendor capture and OpenSC 0.27.1
    /// send it: challenge–response EXTERNAL AUTHENTICATE of the current PIN at reference 0x81,
    /// then the proprietary 80 E5 04 01 write of [(max&lt;&lt;4)|max] || SHA1(new)||uint32be(len) with the
    /// maximum read from EF 9F00. A wrong current PIN refuses at authentication, before any change
    /// dispatch. There is no second attempt, no fallback and no probing with candidate values.
    /// Input validation, freshness and the retry-budget guard always apply; the evidence gate is
    /// bypassed only under the owner override. COS 40 30 18 gets the same commands inside its TDEA
    /// channel. That follows OpenSC, which has one path for both ciphers; no vendor change was
    /// captured on that model.
    /// </summary>
    internal TokenPinChangeOutcome ChangeUserPIN(string current, string replacement, string confirmation,
        string reader, string insertion, byte[] expectedCertificate, bool holderConsent,
        TokenPinChangeEvidence? evidence = null, Action<TokenPinChangeStep>? progress = null, Action? ensureEnabled = null)
    {
        if (Interlocked.Exchange(ref _consumed, 1) != 0) throw Changed();
        ensureEnabled?.Invoke();
        var atr = (byte[])(_transport.Atr ?? []).Clone();
        if (!Matches(atr)) throw new TokenPinChangeStop(TokenPinChangeStopKind.UnsupportedProfile);
        if (!_transport.IsLocalReader) throw new TokenPinChangeStop(TokenPinChangeStopKind.NotLocalReader);
        if (string.IsNullOrEmpty(reader) || !string.Equals(reader, _transport.ReaderName, StringComparison.Ordinal))
            throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
        if (!holderConsent) throw new TokenPinChangeStop(TokenPinChangeStopKind.ConsentRequired);
        var selected = _identities.FirstOrDefault(i => i.Matches(expectedCertificate))
            ?? throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
        var policy = TokenPinChangeEvidenceRegistry.EPass2003UserPolicy;
        if (TokenPinChangeContract.Validate(current, replacement, confirmation, policy) is { } issue)
            throw TokenPinChangeStop.Input(issue);
        var aes = IsAes(atr);
        evidence ??= aes ? TokenPinChangeEvidenceRegistry.EPass2003User : TokenPinChangeEvidenceRegistry.EPass2003TdeaUser;

        _transport.BeginExclusive(required: true);
        try
        {
            using var channel = new EPass2003Channel(_transport);
            progress?.Invoke(TokenPinChangeStep.CheckingCard);
            // A new channel starts outside the application: select it and bind the identity before EF 9F00.
            if (ReadObjects(channel).Count(selected.SameBinding) != 1)
                throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
            // Authoritative maximum from the card; byte 1 stays uninterpreted.
            var limitFile = ReadFile(channel, 0x9F00, 2);
            if (limitFile[0] is < 1 or > 15) throw new TokenPinChangeStop(TokenPinChangeStopKind.StatusUnknown);
            int maximum = limitFile[0];
            progress?.Invoke(TokenPinChangeStep.ReadingStatus);
            var retries = new TokenPinRetries(Maximum: maximum);
            if ((evidence.NonConsumingStatus || TokenPinChangeAcceptance.OwnerValidating) &&
                !string.IsNullOrWhiteSpace(evidence.StatusId))
                retries = UserPINRetries(channel, maximum);
            if (retries.HasExactRemaining && ((retries.Value ?? 0) < 2 || retries.Low))
                throw TokenPinChangeStop.RetryBudgetUnsafe(retries.Value);

            var accounts = _identities.Select(i => "token-v1:epass2003:user:" + Sha256Hex(i.Certificate))
                .Distinct(StringComparer.Ordinal).OrderBy(a => a, StringComparer.Ordinal).ToArray();
            var deviceBinding = "atr:" + Hex.Encode(atr).ToLowerInvariant();
            var target = new TokenPinChangeTarget(
                aes ? TokenPinChangeProfile.EPass400818 : TokenPinChangeProfile.EPass403018, TokenPinChangeRole.User,
                TokenPinChangeTransport.LocalReader, _transport.ReaderName, insertion, Sha256Hex(expectedCertificate),
                $"epass2003-key-{selected.PrivateHandle}-user", deviceBinding);
            var scope = new TokenPinAffectedScope(TokenPinScopeKind.ExactDeviceRole, deviceBinding, accounts,
                aes ? TokenPinChangeEvidenceRegistry.EPassCaptureReport : TokenPinChangeEvidenceRegistry.EPassTdeaReview);
            var issues = TokenPinChangeContract.Assess(target, policy, retries, evidence, TokenPinLinkMode.NotApplicable, scope);
            if (issues.Count > 0 && !TokenPinChangeAcceptance.OwnerValidating) throw TokenPinChangeStop.Preparation(issues);

            // Consent may outlive the card: re-read identity before sending any secret.
            if (!_transport.Atr.AsSpan().SequenceEqual(atr) || LoadObjects(channel).Count(selected.SameBinding) != 1)
                throw new TokenPinChangeStop(TokenPinChangeStopKind.CardChanged);
            ensureEnabled?.Invoke();
            progress?.Invoke(TokenPinChangeStep.Changing);
            TokenPinChangeReply authReply;
            var authTrusted = false;
            int? authRemaining = null;
            try
            {
                var challenge = channel.Send(0x84, 0, 0, le: 8);
                var answer = EPass2003Crypto.Answer(challenge, current);
                try { channel.Send(0x82, 1, 0x81, answer); authReply = TokenPinChangeReply.Success; authTrusted = true; }
                finally { CryptographicOperations.ZeroMemory(answer); }
            }
            catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus && e.StatusWord is >= 0x63C0 and <= 0x63CF)
            { authReply = TokenPinChangeReply.WrongCurrent; authTrusted = true; authRemaining = e.StatusWord & 15; }
            // A real token refuses a wrong PIN with 6300, which names no count.
            catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus && e.StatusWord == 0x6300)
            { authReply = TokenPinChangeReply.WrongCurrent; authTrusted = true; }
            catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus && e.StatusWord == 0x6983)
            { authReply = TokenPinChangeReply.Blocked; authTrusted = true; authRemaining = 0; }
            catch { authReply = TokenPinChangeReply.TransportFailure; }

            if (authReply != TokenPinChangeReply.Success)
            {
                var authResult = TokenPinChangeContract.Classify(TokenPinChangeStage.AuthenticationDispatched, authReply,
                    authTrusted, remaining: authRemaining);
                progress?.Invoke(TokenPinChangeStep.Done);
                return new TokenPinChangeOutcome(authResult,
                    authResult.VaultImpact == TokenPinVaultImpact.InvalidateAffected ? accounts : Array.Empty<string>());
            }

            var payload = new byte[25];
            payload[0] = (byte)((maximum << 4) | maximum);
            var hash = EPass2003Crypto.PinHash(replacement);
            hash.CopyTo(payload, 1);
            CryptographicOperations.ZeroMemory(hash);
            TokenPinChangeReply changeReply;
            try { channel.Send(0xE5, 0x04, 0x01, payload, cla: 0x8C); changeReply = TokenPinChangeReply.Success; }
            catch { changeReply = TokenPinChangeReply.TransportFailure; }
            finally { CryptographicOperations.ZeroMemory(payload); }

            var result = TokenPinChangeContract.Classify(TokenPinChangeStage.ChangeDispatched, changeReply,
                trusted: changeReply == TokenPinChangeReply.Success);
            if (result.Kind == TokenPinChangeResultKind.Changed)
            {
                // A failed public postcheck qualifies the confirmation; it never reopens the change.
                bool postcheck;
                try { ReadFile(channel, 0x9F00, 2); postcheck = true; }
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

    /// <summary>
    /// OpenSC's remaining probe: a no-data EXTERNAL AUTHENTICATE after a fresh challenge. Run only
    /// when reviewed evidence marks it non-consuming for this issuance, or under the owner override.
    /// </summary>
    private TokenPinRetries UserPINRetries(EPass2003Channel channel, int maximum)
    {
        channel.Send(0x84, 0, 0, le: 8);
        try
        {
            channel.Send(0x82, 1, 0x81);
            return new TokenPinRetries(TokenPinCounterMeaning.Unknown, null, maximum);
        }
        catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus && e.StatusWord is >= 0x63C0 and <= 0x63CF)
        { return new TokenPinRetries(TokenPinCounterMeaning.Remaining, e.StatusWord & 15, maximum); }
        catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus && e.StatusWord == 0x6983)
        { return new TokenPinRetries(TokenPinCounterMeaning.Remaining, 0, maximum); }
        catch { throw new TokenPinChangeStop(TokenPinChangeStopKind.StatusUnknown); }
    }

    private static string Sha256Hex(byte[] der) => Convert.ToHexString(SHA256.HashData(der)).ToLowerInvariant();

    /// <summary>Keep raw RSA private to this driver. Assemble only EMSA-PKCS1-v1_5 signature blocks.</summary>
    internal static byte[] SignatureBlock(byte[] digestInfo)
    {
        UsbTokenTrust.ValidateDigestInfo(digestInfo);
        var block = new byte[256];
        block[1] = 1;
        block.AsSpan(2, 253 - digestInfo.Length).Fill(0xFF);
        digestInfo.CopyTo(block, block.Length - digestInfo.Length);
        return block;
    }

    public byte[] Sign(byte[] digestInfo, string pin, byte[] expectedCertificate, Action? ensureEnabled = null)
    {
        if (Interlocked.Exchange(ref _consumed, 1) != 0 || expectedCertificate is not { Length: > 0 and <= 4096 })
            throw Changed();
        var expected = (byte[])expectedCertificate.Clone();
        var selected = _identities.SingleOrDefault(identity => identity.Matches(expected)) ?? throw Changed();
        if (!IsValidPin(pin)) throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid ePass2003 PIN format.");
        var info = (byte[])digestInfo.Clone();
        var block = SignatureBlock(info);
        _transport.BeginExclusive(required: true);
        try
        {
            using var channel = new EPass2003Channel(_transport);
            // Re-read during this transaction. A matching leaf moved to a different key is a card change.
            var live = ReadObjects(channel).SingleOrDefault(selected.SameBinding) ?? throw Changed();
            if (!_trust.IsEligible(expected)) throw Changed();
            ensureEnabled?.Invoke();
            Authenticate(channel, pin);
            byte[] mse = [0x80, 1, 0x84, 0x81, 2, (byte)(live.PrivateHandle >> 8), (byte)live.PrivateHandle];
            if (channel.Send(0x22, 0x41, 0xB8, mse).Length != 0) throw Invalid();
            var signature = channel.Send(0x2A, 0x80, 0x86, block, le: 0);
            if (signature.Length != 256 || !PhoneSignerDigestPolicy.Verify(signature, info, expected))
                throw new CardException(CardErrorKind.UnexpectedResponse, "ePass2003 signature did not verify.");
            return signature;
        }
        finally { _transport.EndExclusive(unpower: true); }
    }

    private static void Authenticate(EPass2003Channel channel, string pin)
    {
        var challenge = channel.Send(0x84, 0, 0, le: 8);
        var answer = EPass2003Crypto.Answer(challenge, pin);
        try
        {
            if (channel.Send(0x82, 1, 0x81, answer).Length != 0) throw Invalid();
        }
        catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus &&
                                      e.StatusWord is 0x6983 or 0x6300 or >= 0x63C0 and <= 0x63CF)
        {
            throw CardException.FromStatusWord(e.StatusWord.Value, "ePass2003");
        }
        catch (Exception)
        {
            throw new CardException(CardErrorKind.CardNotResponding,
                "ePass2003 PIN outcome unknown. Stop and check the token before another attempt.");
        }
        finally { CryptographicOperations.ZeroMemory(answer); }
    }

    private static CardException InvalidIdentity() =>
        new(CardErrorKind.UnexpectedResponse, "Expected a valid MDQSign ePass2003 certificate.");

    private static CardException Changed() =>
        new(CardErrorKind.CardChanged, "The selected ePass2003 changed or this signing session has ended.");

    private static CardException Invalid() =>
        new(CardErrorKind.UnexpectedResponse, "Unexpected ePass2003 response.");
}
