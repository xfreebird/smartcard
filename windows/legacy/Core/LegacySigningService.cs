using System.Security.Cryptography;

namespace MoldSign.Core;

/// <summary>One snapshot and live certificate check per document. No retries or device fallback.</summary>
public sealed partial class LegacySigningService
{
    private static readonly SemaphoreSlim ReaderGate = new(1, 1);
    // All reader operations are synchronous. A callback on the owning thread must
    // reject a second card operation instead of waiting on its own semaphore.
    [ThreadStatic] private static bool _insideReader;
    private static readonly byte[] EidAtr = Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78");
    private readonly Func<string?, ICardTransport> _connect;
    private readonly Func<TokenFamily, ISafeNetClientProvider> _provider;
    private readonly PadesSigner _pades;
    private readonly XadesSigner _xades;
    private readonly byte[] _issuer;
    private readonly byte[] _root;
    private volatile bool _tokens, _safeNet, _acs;
    private volatile bool _nativeTokens = true;

#if NET10_0_OR_GREATER
    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
#endif
    public LegacySigningService() : this(
        reader => WinSCardTransport.Connect(new WinSCardOptions { ReaderName = reader }),
        new TrustServices(), ChainCertificates.MdqSign, ChainCertificates.MdTrustCa)
    {
        // Hold the selected reader for the complete PIN operation, including the public check.
        PinConnect = reader =>
        {
            reader ??= WinSCardTransport.GetReaderStates().FirstOrDefault(slot => slot.CardPresent)?.Name
                ?? throw new CardException(CardErrorKind.NoCard, "No local card.");
            return ConnectIdentity(reader);
        };
    }

    internal LegacySigningService(Func<string?, ICardTransport> connect, TrustServices trust,
        byte[] issuer, byte[] root, Func<TokenFamily, ISafeNetClientProvider>? provider = null)
    {
        _connect = connect;
        _provider = provider ?? (family => new SafeNetClientProvider(family));
        _pades = new PadesSigner(trust) { Progress = Report };
        _xades = new XadesSigner(trust) { Progress = Report };
        _issuer = (byte[])issuer.Clone();
        _root = (byte[])root.Clone();
    }

    public bool ExperimentalTokens { get => _tokens; set => _tokens = value; }
    public bool NativeTokensEnabled { get => _nativeTokens; set => _nativeTokens = value; }
    public bool SafeNetClientEnabled { get => _safeNet; set => _safeNet = value; }
    public bool CryptoMateClientEnabled { get => _acs; set => _acs = value; }
    public Action<SigningStep>? Progress { get; set; }

    private void Report(SigningStep step) => Progress?.Invoke(step);

#if NET10_0_OR_GREATER
    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
#endif
    public IReadOnlyList<SmartCardReaderInfo> Readers() =>
        _insideReader ? WinSCardTransport.ListReadersWithCardPresence() :
            WithReaderGate(CancellationToken.None, WinSCardTransport.ListReadersWithCardPresence);

    private static T WithReaderGate<T>(CancellationToken cancellation, Func<T> operation)
    {
        if (_insideReader) throw new ReaderBusyException();
        ReaderGate.Wait(cancellation);
        try
        {
            _insideReader = true;
            cancellation.ThrowIfCancellationRequested();
            return operation();
        }
        finally
        {
            _insideReader = false;
            ReaderGate.Release();
        }
    }

    private void RequireEnabled(TokenFamily? family)
    {
        if (family is null) return;
        if (family is TokenFamily.EPass2003 or TokenFamily.IdPrime)
        {
            if (!_nativeTokens) throw Unsupported();
        }
        else if (!_tokens || (family == TokenFamily.SafeNetJava && !_safeNet) ||
            (family == TokenFamily.CryptoMate64 && !_acs)) throw Unsupported();
    }

    public IReadOnlyList<LegacyCertificate> Certificates(string reader) =>
        WithReader(reader, null, (choices, _, _) => choices);

    public static bool IsCurrentlyValid(LegacyCertificate certificate)
    {
        ArgumentNullException.ThrowIfNull(certificate);
        var now = DateTime.UtcNow;
        return certificate.NotBefore.ToUniversalTime() <= now && now <= certificate.NotAfter.ToUniversalTime();
    }

    private T WithReader<T>(string reader, LegacyCertificate? selected,
        Func<IReadOnlyList<LegacyCertificate>, CosmoXCard?, IUsbSigningToken?, T> operation,
        CancellationToken cancellation = default)
    {
        if (string.IsNullOrWhiteSpace(reader) || reader.IndexOf('\0') >= 0) throw Changed();
        return WithReaderGate(cancellation, () =>
        {
            if (selected != null) Report(SigningStep.Connecting);
            cancellation.ThrowIfCancellationRequested();
            RequireEnabled(selected?.Family);
            ICardTransport? transport = _connect(reader);
            try
            {
                var atr = transport.Atr;
                if (!string.Equals(reader, transport.ReaderName, StringComparison.Ordinal) ||
                    (selected != null && !selected.MatchesAtr(atr))) throw Changed();
                if (atr is not { Length: > 0 }) throw Unsupported();

                // An unknown card must never receive an IAS or token command.
                if (EidAtr.AsSpan().SequenceEqual(atr))
                {
                    var eid = new CosmoXCard(transport);
                    if (selected != null) Report(SigningStep.Authenticating);
                    cancellation.ThrowIfCancellationRequested();
                    eid.Authenticate();
                    if (selected != null) Report(SigningStep.ReadingCertificate);
                    var identity = new LegacyCertificate(reader, atr, eid.ReadCertificate(), null);
                    return operation([identity], eid, null);
                }

                var family = TokenRecognizer.Family(atr) ?? throw Unsupported();
                if (selected != null) Report(SigningStep.ReadingCertificate);
                cancellation.ThrowIfCancellationRequested();
                RequireEnabled(family);
                IUsbSigningToken token;
                switch (family)
                {
                    case TokenFamily.EPass2003 when EPass2003Card.Matches(atr):
                        token = new EPass2003Card(transport, _nativeTokens, _issuer, _root);
                        break;
                    case TokenFamily.IdPrime when IDPrimeCard.Matches(atr):
                        token = new IDPrimeCard(transport, _nativeTokens, _issuer, _root);
                        break;
                    case TokenFamily.SafeNetJava:
                    case TokenFamily.CryptoMate64:
                        // The client owns its connection. Release PC/SC even during PIN-free enumeration.
                        transport.Dispose();
                        transport = null;
                        RequireEnabled(family);
                        token = new InstalledClientToken(family, reader, atr, _connect,
                            _provider(family), new UsbTokenTrust(_issuer, _root));
                        break;
                    default:
                        throw Unsupported();
                }
                using var client = token as IDisposable;
                var choices = token.Certificates.Select(der => new LegacyCertificate(reader, atr, der, token)).ToArray();
                return operation(choices, null, token);
            }
            finally { transport?.Dispose(); }
        });
    }

    internal byte[] SignPdf(byte[] pdf, LegacyCertificate selected, Func<LegacyCertificate, string?> consent) =>
        SignSnapshot("", pdf, selected, consent, new LegacySigningOptions());

    internal byte[] SignSnapshot(string path, byte[] bytes, LegacyCertificate selected,
        Func<LegacyCertificate, string?> consent, LegacySigningOptions options, string xadesAlgorithm = "SHA-256",
        CancellationToken cancellation = default) =>
        SignSnapshot(path, bytes, selected, consent, options, null, xadesAlgorithm, cancellation);

    // Only the bridge calls this, after it has matched the exact MPass login request.
    internal byte[] SignNativeMpass(byte[] bytes, LegacyCertificate selected, Func<LegacyCertificate, string?> consent,
        CancellationToken cancellation) =>
        SignSnapshot("authentication.txt", bytes, selected, consent,
            new LegacySigningOptions(LegacySignatureFormat.XadesT, XadesPackaging.Enveloping), null, "SHA-1", cancellation, nativeMpass: true);

    // A job's final authorization belongs at the PIN boundary, after the live identity recheck.
    internal byte[] SignSnapshot(string path, byte[] bytes, LegacyCertificate selected,
        Func<LegacyCertificate, string?> consent, LegacySigningOptions options, Action? beforePin,
        string xadesAlgorithm = "SHA-256", CancellationToken cancellation = default, bool nativeMpass = false)
    {
        ArgumentNullException.ThrowIfNull(selected);
        ArgumentNullException.ThrowIfNull(consent);
        cancellation.ThrowIfCancellationRequested();
        if (nativeMpass && (selected.Family != TokenFamily.IdPrime || selected.UsesSignaturePin || !SafeNetMpassEnabled))
            throw Unsupported();
        // The portal's legacy XML algorithm is supported by eID and native ePass2003, and by a SafeNet user key
        // for the exact MPass login only.
        var legacyXml = xadesAlgorithm == "SHA-1" && (nativeMpass || selected.Family is (null or TokenFamily.EPass2003)) &&
            options.Format is LegacySignatureFormat.XadesBes or LegacySignatureFormat.XadesT or LegacySignatureFormat.XadesC;
        if (!legacyXml && xadesAlgorithm != "SHA-256")
            throw new CardException(CardErrorKind.Format, "Unsupported signing algorithm.");
        DocumentRegex.CheckLength(bytes.Length);
        return WithReader(selected.Reader, selected, (choices, eid, token) =>
        {
            var der = selected.CopyDer();
            var current = choices.SingleOrDefault(c => c.MatchesDer(der)) ?? throw Changed();
            if (current.Family != selected.Family || current.UsesSignaturePin != selected.UsesSignaturePin ||
                !selected.SameDevice(token))
                throw Changed();
            byte[] SignDigest(byte[] info)
            {
                UsbTokenTrust.ValidateDigestInfo(info, sha256Only: !legacyXml);
                if (legacyXml && (!(eid != null && token == null || token?.Family == TokenFamily.EPass2003 ||
                    nativeMpass && token?.Family == TokenFamily.IdPrime) ||
                    PhoneSigner.PhoneSignerDigestPolicy.Algorithm(info) != HashAlgorithmName.SHA1))
                    throw new CardException(CardErrorKind.Format, "Unexpected signing algorithm.");
                var approvalVault = PinVault is { } availableVault && LegacyPinVault.IsEligible(current) ? availableVault : null;
                var approvalEpoch = approvalVault?.BatchEpoch(current, create: true);
                void RequireCurrent()
                {
                    cancellation.ThrowIfCancellationRequested();
                    RequireEnabled(current.Family);
                    if (nativeMpass && !SafeNetMpassEnabled) throw Unsupported();
                    if (!IsCurrentlyValid(current)) throw Changed();
                    if (approvalVault != null && (approvalEpoch == null || approvalVault.BatchEpoch(current, create: false) != approvalEpoch))
                        throw new CardException(CardErrorKind.Cancelled, "The PIN approval was revoked.");
                }
                RequireCurrent();
                string? pin;
                try { pin = consent(current); }
                catch
                {
                    PinVault?.ClearPending(current);
                    throw;
                }
                if (pin == null)
                {
                    PinVault?.ClearPending(current);
                    throw new CardException(CardErrorKind.Cancelled, "Signing cancelled.");
                }
                var pinMayHaveBeenSent = false;
                void CheckBeforeLogin()
                {
                    RequireCurrent();
                    // IDPrime also invokes its guard after VERIFY. Only authorize once.
                    if (pinMayHaveBeenSent) return;
                    if (beforePin != null)
                    {
                        beforePin();
                        RequireCurrent();
                    }
                    pinMayHaveBeenSent = true;
                }
                try
                {
                    RequireCurrent();
                    if (!current.IsValidPin(pin))
                        throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid PIN format for this device.");

                    Report(SigningStep.VerifyingPin);
                    byte[] signature;
                    if (token != null)
                    {
                        // Each USB driver rechecks its live binding under a fresh transaction before login.
                        Report(SigningStep.Signing);
                        RequireCurrent();
                        signature = token.Sign(info, pin, der, CheckBeforeLogin);
                    }
                    else
                    {
                        // A reset or replaced eID must fail before receiving the PIN from this approval.
                        if (eid is null || !current.MatchesDer(eid.ReadCertificate())) throw Changed();
                        eid.SelectGenericAdf();
                        CheckBeforeLogin();
                        eid.VerifyPin(pin);
                        Report(SigningStep.Signing);
                        signature = eid.Sign(info);
                    }
                    return ConfirmPinSignature(current, pin, info, signature);
                }
                catch
                {
                    PinVault?.Failed(current, pinMayHaveBeenSent);
                    throw;
                }
                finally { pin = null; }
            }

            if (options.Format == LegacySignatureFormat.PadesT)
                return _pades.Sign(bytes, der, SignDigest, options.Stamp, options.Reason);
            var format = options.Format switch
            {
                LegacySignatureFormat.XadesBes => XadesFormat.Bes,
                LegacySignatureFormat.XadesT => XadesFormat.T,
                LegacySignatureFormat.XadesC => XadesFormat.C,
                _ => throw new ArgumentOutOfRangeException(nameof(options))
            };
            return _xades.Sign([path], format, options.Packaging, der, [_issuer, _root], SignDigest,
                digestAlgorithm: xadesAlgorithm, capturedFiles: [bytes]);
        }, cancellation);
    }

    public void SignFile(string input, string output, LegacyCertificate selected, Func<LegacyCertificate, string?> consent) =>
        SignFile(input, output, selected, consent, new LegacySigningOptions());

    /// <summary>Freeze the contents of one queued file for a later batch approval.</summary>
    public static string InputSha256(string path)
    {
        var bytes = LegacyVerification.ReadFile(path);
        try { return InputSha256(bytes); }
        finally { Array.Clear(bytes, 0, bytes.Length); }
    }

    private static string InputSha256(byte[] bytes)
    {
        using var sha = SHA256.Create();
        return Hex.Encode(sha.ComputeHash(bytes));
    }

    public void SignFile(string input, string output, LegacyCertificate selected,
        Func<LegacyCertificate, string?> consent, LegacySigningOptions options, string? expectedInputSha256 = null,
        CancellationToken cancellation = default)
    {
        ArgumentNullException.ThrowIfNull(options);
        cancellation.ThrowIfCancellationRequested();
        var frozen = options.Freeze();
        var path = Path.GetFullPath(input);
        var target = Path.GetFullPath(output);
        if (File.Exists(target) || Directory.Exists(target)) throw new IOException("Choose a new output file.");
        var bytes = LegacyVerification.ReadFile(path);
        // Check the same snapshot both signers receive, before even connecting to a reader.
        if (expectedInputSha256 != null && !string.Equals(expectedInputSha256, InputSha256(bytes), StringComparison.OrdinalIgnoreCase))
            throw new CardException(CardErrorKind.Format, "The document changed after selection. Review it again.");
        var signed = SignSnapshot(path, bytes, selected, consent, frozen, cancellation: cancellation);
        WriteSignedOutput(target, signed);
    }

    internal void WriteSignedOutput(string target, byte[] signed)
    {
        // A new file appearing during consent is still protected. Never expose a partial result.
        Report(SigningStep.Writing);
        var temp = Path.Combine(Path.GetDirectoryName(target)!, Path.GetRandomFileName());
        var created = false;
        try
        {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                created = true;
                file.Write(signed, 0, signed.Length);
                file.Flush(flushToDisk: true);
            }
            File.Move(temp, target);
            created = false;
        }
        finally { if (created) File.Delete(temp); }
        Report(SigningStep.Done);
    }

    private static CardException Changed() => new(CardErrorKind.CardChanged, "Reader or signing certificate changed.");
    private static CardException Unsupported() => new(CardErrorKind.UnsupportedToken, "Unsupported or disabled signing device.");
}
