namespace MoldSign.Core;

/// <summary>
/// App-facing facade (docs/09 §3.4). Synchronous like the Swift core: call it off the UI thread.
/// Owns the process-wide card lock: UI and bridge requests queue behind it, because two interleaved
/// secure-messaging sessions desync the SSC (6988).
/// </summary>
public sealed partial class SigningService : IDocumentSigner, IDocumentVerifier
{
    private static readonly object s_cardLock = new();

    private readonly Func<string?, ICardTransport> _connect;
    private readonly Action<string>? _trace;
    private readonly PadesSigner _pades;
    private readonly XadesSigner _xades;
    private ReaderState _readerState = new ReaderState.NoReader();
    private volatile bool _experimentalTokens;
    private volatile bool _nativeTokensEnabled = true;
    /// <summary>Stable native ePass2003 and IDPrime support. Applications supply the user's saved choice.</summary>
    public bool NativeTokensEnabled { get => _nativeTokensEnabled; set => _nativeTokensEnabled = value; }
    private volatile bool _safeNetClientEnabled;
    private volatile bool _cryptoMateClientEnabled;

    // Keys using the same PIN share its warning. IDPrime can have a separate signature PIN.
    // A delayed completion from an old insertion can only update its old object.
    private sealed class TokenInsertion(int? generation)
    {
        public int? Generation { get; } = generation;
        private readonly int[] _attempts = [-1, -1];
        public int? Remaining(bool signaturePin) =>
            Volatile.Read(ref _attempts[signaturePin ? 1 : 0]) is >= 0 and var count ? count : null;
        public void SetRemaining(bool signaturePin, int count) =>
            Volatile.Write(ref _attempts[signaturePin ? 1 : 0], count);
    }
    private readonly Dictionary<string, TokenInsertion> _insertions = new(StringComparer.Ordinal);

    /// <summary>Forget warnings on removal or swap. A wallet re-read keeps the same insertion.</summary>
    public void UpdateReaderSlots(IReadOnlyList<ReaderSlot> slots)
    {
        // The UI must never wait for s_cardLock, which may be waiting for the PIN dialog.
        lock (_insertions)
        {
            var present = slots.Where(slot => slot.State != SlotState.Empty).ToDictionary(slot => slot.Name);
            foreach (var reader in _insertions.Keys.Where(name => !present.ContainsKey(name)).ToArray())
                _insertions.Remove(reader);
            foreach (var slot in present.Values)
                if (!_insertions.TryGetValue(slot.Name, out var known) || known.Generation != slot.Generation)
                    _insertions[slot.Name] = new TokenInsertion(slot.Generation);
        }
    }

    public int? TokenRemainingAttempts(string reader, bool usesSignaturePin = false)
    {
        lock (_insertions) return _insertions.GetValueOrDefault(reader)?.Remaining(usesSignaturePin);
    }

    private TokenInsertion InsertionFor(string reader)
    {
        lock (_insertions)
        {
            if (!_insertions.TryGetValue(reader, out var insertion))
                _insertions[reader] = insertion = new TokenInsertion(null);
            return insertion;
        }
    }

    /// <summary>
    /// Opt in to optional installed-client token providers. Native support has a separate stable setting.
    /// </summary>
    public bool ExperimentalTokens
    {
        get => _experimentalTokens;
        set => _experimentalTokens = value;
    }

    /// <summary>Separately opt in to the installed provider for original SafeNet eToken devices.</summary>
    public bool SafeNetClientEnabled
    {
        get => _safeNetClientEnabled;
        set => _safeNetClientEnabled = value;
    }

    /// <summary>Separately opt in to the installed provider for ACS CryptoMate64 v2 devices.</summary>
    public bool CryptoMateClientEnabled
    {
        get => _cryptoMateClientEnabled;
        set => _cryptoMateClientEnabled = value;
    }

    private bool ClientEnabled(TokenFamily family) => family switch
    {
        TokenFamily.SafeNetJava => SafeNetClientEnabled,
        TokenFamily.CryptoMate64 => CryptoMateClientEnabled,
        _ => false,
    };

    // Synthetic-token tests supply a private test chain without changing the production trust anchors.
    internal Func<ICardTransport, bool, EPass2003Card>? OpenEPass2003 { get; init; }
    internal Func<ICardTransport, bool, IDPrimeCard>? OpenIDPrime { get; init; }
    internal (ISafeNetClientProvider Provider, UsbTokenTrust Trust)? SyntheticSafeNetClient { get; init; }
    internal (ISafeNetClientProvider Provider, UsbTokenTrust Trust)? SyntheticCryptoMateClient { get; init; }

    /// <summary>When explicitly selecting ePass2003, never fall back to an eID or a partial reader-name match.</summary>
    public string? RequiredEPass2003Reader { get; init; }
    /// <summary>Require the exact IDPrime reader and a supported signing profile.</summary>
    public string? RequiredIDPrimeReader { get; init; }
    /// <summary>Allow the optional client only for a matching original SafeNet eToken in this reader.</summary>
    public string? RequiredSafeNetClientReader { get; init; }
    /// <summary>Allow the ACS client only for a matching CryptoMate64 in this reader.</summary>
    public string? RequiredCryptoMateClientReader { get; init; }

    /// <param name="connect">Opens a fresh transport per operation (e.g. <c>() =&gt; WinSCardTransport.Connect()</c>).</param>
    /// <param name="trust">TSA/OCSP/CRL client; a default <see cref="TrustServices"/> when null.</param>
    /// <param name="trace">Step-level diagnostics; never receives PINs or key material.</param>
    public SigningService(Func<ICardTransport> connect, TrustServices? trust = null, Action<string>? trace = null)
        : this(AnyReader(connect), trust, trace)
    {
    }

    /// <param name="connectReader">
    /// Opens a fresh transport per operation for the named reader; null = the caller's default choice
    /// (several eID cards can be connected at once, docs/09 §3.1b). Every card operation below takes the reader.
    /// </param>
    /// <param name="trust">TSA/OCSP/CRL client; a default <see cref="TrustServices"/> when null.</param>
    /// <param name="trace">Step-level diagnostics; never receives PINs or key material.</param>
    public SigningService(Func<string?, ICardTransport> connectReader, TrustServices? trust = null, Action<string>? trace = null)
    {
        _connect = connectReader ?? throw new ArgumentNullException(nameof(connectReader));
        _trace = trace;
        trust ??= new TrustServices();
        _pades = new PadesSigner(trust) { Progress = Report };
        _xades = new XadesSigner(trust) { Progress = Report };
    }

    /// <summary>
    /// Opens the reader for a portrait and details read. The app reserves the reader here
    /// (<see cref="WinSCardOptions.Exclusive"/>), independently of signing; null = the ordinary connect callback.
    /// A failed reservation is final for that request: no second connection is opened.
    /// </summary>
    public Func<string?, ICardTransport>? IdentityConnect { get; set; }

    /// <summary>"stream&lt;ReaderState&gt;": raised on the thread that published the change.</summary>
    public event EventHandler<ReaderState>? ReaderStateChanged;

    /// <summary>"progress: stream&lt;Step&gt;".</summary>
    public event EventHandler<SigningStep>? Progress;


    public IReadOnlyList<Protection.CardEncryptionIdentity> EncryptionIdentities(string? reader = null,
        Protection.CertificateRecipientPolicy policy = Protection.CertificateRecipientPolicy.EncryptionCertificate) =>
        WithCard(reader, card => Protection.CardFileProtection.Identities(card.Eid!, policy), eidOnly: true);
    public byte[] DecryptFile(byte[] envelope, Protection.CardEncryptionIdentity identity, string pin, string? reader = null) =>
        WithCard(reader, card => Protection.CardFileProtection.Decrypt(card.Eid!, envelope, identity, pin), eidOnly: true);

    public ReaderState ReaderState => Volatile.Read(ref _readerState);

    /// <summary>The platform ReaderMonitor (Windows: ReaderWatcher) publishes hot-plug changes here.</summary>
    public void PublishReaderState(ReaderState state)
    {
        ArgumentNullException.ThrowIfNull(state);
        Volatile.Write(ref _readerState, state);
        ReaderStateChanged?.Invoke(this, state);
    }

    /// <summary>PIN-less certificate read (full mutual auth, so it takes the card lock too).</summary>
    /// <param name="reader">Reader to read; null = the connect callback's default.</param>
    /// <param name="expectedCertificateSha256">Required if several eligible certificates are present.</param>
    public CertificateSummary Certificate(string? reader = null, string? expectedCertificateSha256 = null) =>
        WithCard(reader, card => ReadCertificate(card, null, expectedCertificateSha256));

    /// <summary>All eligible identities on one reader, discovered in a single PIN-free session.</summary>
    public IReadOnlyList<CertificateSummary> Certificates(string? reader = null) =>
        WithCard(reader, ReadCertificates);

    /// <summary>
    /// Tries left on the card's PIN and unblocking code. No PIN is sent and no try is spent.
    /// <paramref name="expectedCertificateSha1"/>: the card the question is about; another card fails with
    /// <see cref="CardErrorKind.CardChanged"/>.
    /// </summary>
    public CardPinStatus PinStatus(string? reader = null, string? expectedCertificateSha1 = null) =>
        WithCard(reader, card =>
        {
            if (!string.IsNullOrEmpty(expectedCertificateSha1)) ReadCertificate(card, expectedCertificateSha1, expectedCertificateSha256: null);
            return card.Eid!.ReadPinStatus();
        }, eidOnly: true, localReaderOnly: true);

    /// <summary>
    /// Changes the holder's PIN on the card (<see cref="CosmoXCardPinExtensions.ChangePin"/>): all three PIN
    /// objects, vendor order, nothing retried. Failures are <see cref="PinChangeException"/>s that say how far
    /// the change got. The two PINs are checked before a reader is opened: a PIN the card cannot take is never sent.
    /// </summary>
    public CardPinStatus? ChangePin(string current, string replacement, string? reader = null,
                                    string? expectedCertificateSha1 = null, Action<PinChangeStep>? progress = null,
                                    byte[]? expectedCertificateDer = null)
    {
        CardPinRules.ValidateChange(current, replacement);
        return WithCard(reader, card => card.Eid!.ChangePin(current, replacement, expectedCertificateSha1, progress, expectedCertificateDer),
            eidOnly: true, localReaderOnly: true);
    }

    /// <summary>
    /// <c>listCards()</c> (docs/09 §3.1b): every given reader that holds a readable card, with its PIN-less
    /// certificate. Unreadable cards are skipped. The bridge's <c>/certificates</c> lists all of them.
    /// </summary>
    public IReadOnlyList<CardEntry> ListCards(IEnumerable<string> readers)
    {
        ArgumentNullException.ThrowIfNull(readers);
        var entries = new List<CardEntry>();
        foreach (var reader in readers)
        {
            try
            {
                foreach (var certificate in Certificates(reader))
                    entries.Add(new CardEntry(reader, certificate));
            }
            catch (CardException e)
            {
                _trace?.Invoke($"listCards: {reader}: {e.Kind}");
            }
        }
        return entries;
    }

    /// <summary>
    /// Raw card signature over a DigestInfo (CLI <c>sign-hex</c>, bridge hash signing, and the callback
    /// the PAdES/XAdES builders use). Runs: auth → certificate → identity guard → consent → ADF → VERIFY → sign.
    /// </summary>
    /// <param name="reader">Reader holding the card to sign with; null = the connect callback's default.</param>
    /// <param name="expectedCertificateSha256">Full SHA-256 of the selected certificate, required for a multi-identity token.</param>
    /// <param name="expectedCertificateSha1">
    /// SHA-1 of the card the user chose (wallet selection, bridge <c>certificateId</c>). A different card in the
    /// reader fails with <see cref="CardErrorKind.CardChanged"/> before consent and before VERIFY.
    /// </param>
    public (byte[] Signature, CertificateSummary Certificate) SignDigestInfo(byte[] digestInfo, ConsentProvider consent,
                                                                            string requester = "Tu", string format = "RAW",
                                                                            string? reader = null,
                                                                            string? expectedCertificateSha1 = null,
                                                                            string? expectedCertificateSha256 = null)
    {
        ArgumentNullException.ThrowIfNull(digestInfo);
        ArgumentNullException.ThrowIfNull(consent);
        return WithCard(reader, card =>
        {
            RequireRsaCard(card);
            var summary = ReadCertificate(card, expectedCertificateSha1, expectedCertificateSha256);
            var signature = SignWithConsent(card, summary, digestInfo, consent, requester, [], format);
            return (signature, summary);
        });
    }

    /// <summary>Builds a detached, timestamped CMS for a SHA-256 content digest in one reader session.</summary>
    public byte[] SignCmsForHash(byte[] digest, ConsentProvider consent, string requester = "CLI", string? reader = null,
                                 string? expectedCertificateSha256 = null)
    {
        ArgumentNullException.ThrowIfNull(digest);
        ArgumentNullException.ThrowIfNull(consent);
        if (digest.Length != 32) throw new ArgumentException("Expected a SHA-256 digest", nameof(digest));
        var snapshot = (byte[])digest.Clone();
        return WithCard(reader, card =>
        {
            RequireRsaCard(card);
            var summary = ReadCertificate(card, null, expectedCertificateSha256);
            var der = summary.Der;
            return _pades.BuildCms(snapshot, der, digestInfo =>
                SignWithConsent(card, summary, digestInfo, consent, requester, [], "CMS"));
        });
    }

    /// <summary>PAdES-T signature of <paramref name="input"/> into <paramref name="output"/>.</summary>
    /// <param name="reader">Reader holding the card to sign with; null = the connect callback's default.</param>
    /// <param name="expectedCertificateSha256">Full SHA-256 of the selected certificate, required for a multi-identity token.</param>
    /// <param name="expectedCertificateSha1">Identity guard, see <see cref="SignDigestInfo"/>.</param>
    /// <param name="reason">Written to the signature (/Reason); null = the standard one. A stamp that names its own reason overrides it.</param>
    public SignResult SignPdf(string input, string output, ConsentProvider consent, string requester = "Tu",
                              string? reader = null, string? expectedCertificateSha1 = null, PdfStampPlacement? placement = null,
                              PdfSignatureReason? reason = null, string? expectedCertificateSha256 = null)
    {
        ArgumentNullException.ThrowIfNull(consent);
        var pdf = ReadBoundedDocument(input);
        return WithCard(reader, card =>
        {
            var summary = ReadCertificate(card, expectedCertificateSha1, expectedCertificateSha256);
            var signed = SignPdfWith(card, summary, pdf, placement, reason, consent, requester, [Path.GetFileName(input)]);
            Report(SigningStep.Writing);
            WriteNew(output, signed);
            Report(SigningStep.Done);
            return new SignResult([output], summary, SignatureFormats.Label(SignatureFormat.PadesT, card.Romanian is not null));
        });
    }

    /// <summary>Signs an immutable in-memory PDF while retaining the shared card-operation lock.
    /// The consent callback sees the exact certificate before PIN verification and may reject it.</summary>
    public byte[] SignPdfBytes(byte[] pdf, ConsentProvider consent, string requester = "Local automation",
                               string? reader = null, PdfSignatureReason? reason = null, PdfStampPlacement? placement = null,
                               string? expectedCertificateSha256 = null)
    {
        ArgumentNullException.ThrowIfNull(pdf);
        DocumentRegex.CheckLength(pdf.Length);
        ArgumentNullException.ThrowIfNull(consent);
        var snapshot = (byte[])pdf.Clone();
        return WithCard(reader, card =>
        {
            var summary = ReadCertificate(card, null, expectedCertificateSha256);
            return SignPdfWith(card, summary, snapshot, placement, reason, consent, requester, ["PDF document"]);
        });
    }

    /// <summary>
    /// The one PDF path for every card. The card in the reader decides what is written: RSA with SHA-256 for a
    /// Moldovan card or a token, with a timestamp; ECDSA P-384 with SHA-384 for a Romanian identity card, without
    /// one: nothing about that signature is sent to a timestamp service, and the person is told which it is.
    /// </summary>
    private byte[] SignPdfWith(LocalCard card, CertificateSummary summary, byte[] pdf, PdfStampPlacement? placement,
                               PdfSignatureReason? reason, ConsentProvider consent, string requester,
                               IReadOnlyList<string> documents)
    {
        var format = SignatureFormats.Label(SignatureFormat.PadesT, card.Romanian is not null);
        byte[] Card(byte[] digest) => SignWithConsent(card, summary, digest, consent, requester, documents, format);
        return card.Romanian is null
            ? _pades.Sign(pdf, summary.Der, Card, placement, reason)
            : _pades.SignRomanian(pdf, summary.Der, Card, reason, placement);
    }

    /// <summary>
    /// A digest from elsewhere is signed with RSA, as a page or another program expects it. A Romanian identity card
    /// signs documents this app builds and nothing else: the request ends here, before consent and before a PIN.
    /// </summary>
    private static void RequireRsaCard(LocalCard card)
    {
        if (card.Romanian is not null)
            throw new CardException(CardErrorKind.CardChanged, "A Romanian identity card does not sign a digest from elsewhere.");
    }

    /// <summary>XAdES signature over <paramref name="files"/> written to <paramref name="output"/>.</summary>
    /// <param name="reader">Reader holding the card to sign with; null = the connect callback's default.</param>
    /// <param name="expectedCertificateSha256">Full SHA-256 of the selected certificate, required for a multi-identity token.</param>
    /// <param name="expectedCertificateSha1">Identity guard, see <see cref="SignDigestInfo"/>.</param>
    public SignResult SignXades(IReadOnlyList<string> files, XadesFormat format, XadesPackaging packaging,
                                string output, ConsentProvider consent, string requester = "Tu",
                                string? reader = null, string? expectedCertificateSha1 = null, string? digestAlgorithm = null,
                                string? expectedCertificateSha256 = null, bool idPrimeMPassSHA1 = false)
    {
        ArgumentNullException.ThrowIfNull(files);
        ArgumentNullException.ThrowIfNull(consent);
        var label = format switch { XadesFormat.Bes => "XAdES-BES", XadesFormat.T => "XAdES-T", _ => "XAdES-C" };
        return WithCard(reader, card =>
        {
            // The timestamp service and the revocation lists are the Moldovan authorities': a Romanian identity
            // card signs the plain form only. Refused here, before its certificate is compared, consent or a PIN.
            if (card.Romanian is not null && format != XadesFormat.Bes) throw XadesSigner.RomanianUnavailable(format);
            var summary = ReadCertificate(card, expectedCertificateSha1, expectedCertificateSha256);
            var der = summary.Der;
            if (card.Romanian is not null)
            {
                // The card's key decides the algorithm, never a request: ECDSA over SHA-384, r and s side by side.
                var romanian = _xades.SignRomanian(files, format, packaging, der, digest => RomanianCEICard.RawSignature(
                    SignWithConsent(card, summary, digest, consent, requester,
                                    files.Select(Path.GetFileName).OfType<string>().ToArray(), label)));
                Report(SigningStep.Writing);
                WriteNew(output, romanian);
                Report(SigningStep.Done);
                return new SignResult([output], summary, label);
            }
            if ((summary.UsesSignaturePin || summary.UsesInstalledClient) && files.Count != 1)
                throw new CardException(CardErrorKind.Format, "This token requires separate approval for each document.");
            var mpassExempt = idPrimeMPassSHA1 && summary.IsIDPrime && !summary.UsesSignaturePin;
            if ((summary.IsIDPrime || summary.UsesInstalledClient) && !mpassExempt && digestAlgorithm is not null &&
                !digestAlgorithm.Equals("SHA-256", StringComparison.OrdinalIgnoreCase) &&
                !digestAlgorithm.Equals("SHA256", StringComparison.OrdinalIgnoreCase))
                throw new CardException(CardErrorKind.Format, "This token requires SHA-256.");
            var xml = _xades.Sign(files, format, packaging, der, ChainCertificates.All, digestInfo =>
                SignWithConsent(card, summary, digestInfo, consent, requester,
                                files.Select(Path.GetFileName).OfType<string>().ToArray(), label, idPrimeMPassSHA1), digestAlgorithm);
            Report(SigningStep.Writing);
            WriteNew(output, xml);
            Report(SigningStep.Done);
            return new SignResult([output], summary, label);
        });
    }

    /// <summary>
    /// Signs one document in the chosen <paramref name="format"/> (the Sign page's per-document picker): PAdES-T for a
    /// PDF, or XAdES-BES/T/C over any file, PDFs included (detached over the bytes → <c>&lt;name&gt;-semnat.xml</c>).
    /// A Romanian identity card makes the PDF signature without a timestamp and plain XAdES only.
    /// Output next to the input, never overwriting (<see cref="SignatureFormats.OutputPath"/>).
    /// </summary>
    public SignResult Sign(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
                           string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null,
                           PdfSignatureReason? reason = null) =>
        SignDocument(new(input, format), packaging, consent, requester, reader, expectedCertificateSha1, null, reason);

    public SignResult SignVisible(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
        PdfStampPlacement placement, string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null)
    {
        if (format != SignatureFormat.PadesT) throw new ArgumentException("A visible stamp requires a PDF signature", nameof(format));
        return SignDocument(new(input, format, placement), packaging, consent, requester, reader, expectedCertificateSha1, null, null);
    }

    public SignResult SignDocument(SigningDocumentJob job, XadesPackaging packaging, ConsentProvider consent,
        string reader, string certificateSha1, string? certificateSha256, PdfSignatureReason? reason) =>
        SignDocument(job, packaging, consent, "Tu", reader, certificateSha1, certificateSha256, reason);

    private SignResult SignDocument(SigningDocumentJob job, XadesPackaging packaging, ConsentProvider consent,
        string requester, string? reader, string? expectedCertificateSha1, string? expectedCertificateSha256,
        PdfSignatureReason? reason)
    {
        var (input, format, stamp) = job;
        ArgumentNullException.ThrowIfNull(input);
        if (!SignatureFormats.Allowed(input).Contains(format))
            throw new ArgumentException($"{SignatureFormats.Label(format)} cannot sign {Path.GetFileName(input)}", nameof(format));
        var output = SignatureFormats.OutputPath(input, format);
        return SignatureFormats.ToXades(format) is { } xades
            ? SignXades([input], xades, packaging, output, consent, requester, reader, expectedCertificateSha1,
                expectedCertificateSha256: expectedCertificateSha256)
            : SignPdf(input, output, consent, requester, reader, expectedCertificateSha1, stamp, reason, expectedCertificateSha256);
    }

    /// <summary>
    /// Phone signer, computer side (spec/phone-signer.md): builds the document here for <paramref name="certificateDer"/>
    /// and asks <paramref name="remoteSignature"/> for the card signature over each DigestInfo. No card of this computer
    /// is opened and no PIN is asked here; timestamps, validation data and the output file stay on the computer.
    /// </summary>
    public SignResult SignRemote(string input, SignatureFormat format, XadesPackaging packaging, byte[] certificateDer,
                                 Func<byte[], byte[]> remoteSignature, PdfStampPlacement? placement = null,
                                 PdfSignatureReason? reason = null)
    {
        ArgumentNullException.ThrowIfNull(input);
        ArgumentNullException.ThrowIfNull(certificateDer);
        ArgumentNullException.ThrowIfNull(remoteSignature);
        if (!SignatureFormats.Allowed(input).Contains(format))
            throw new ArgumentException($"{SignatureFormats.Label(format)} cannot sign {Path.GetFileName(input)}", nameof(format));
        if (placement is not null && format != SignatureFormat.PadesT)
            throw new ArgumentException("A visible stamp requires a PDF signature", nameof(format));
        var summary = CertificateSummary.FromDer(certificateDer);
        if (SignatureFormats.ForCard(format, summary.IsRomanianCEI) != format)
            throw new ArgumentException("A Romanian card requires plain XAdES", nameof(format));
        var output = SignatureFormats.OutputPath(input, format);
        var verify = Checked(certificateDer, remoteSignature);
        byte[] Remote(byte[] digestInfo)
        {
            Report(SigningStep.Signing);
            return verify(digestInfo);
        }
        byte[] signed;
        if (SignatureFormats.ToXades(format) is { } xades)
        {
            signed = summary.IsRomanianCEI
                ? _xades.SignRomanian([input], xades, packaging, certificateDer, digest =>
                    RomanianCEICard.RawSignature(Remote(PhoneSigner.PhoneSignerDigestPolicy.CeiRequest(digest))))
                : _xades.Sign([input], xades, packaging, certificateDer, ChainCertificates.All, Remote);
        }
        else
        {
            signed = summary.IsRomanianCEI
                ? _pades.SignRomanian(ReadBoundedDocument(input), certificateDer,
                    digest => Remote(PhoneSigner.PhoneSignerDigestPolicy.CeiRequest(digest)), reason, placement)
                : _pades.Sign(ReadBoundedDocument(input), certificateDer, Remote, placement, reason);
        }
        Report(SigningStep.Writing);
        WriteNew(output, signed);
        Report(SigningStep.Done);
        return new SignResult([output], summary, SignatureFormats.Label(format, summary.IsRomanianCEI));
    }

    /// <summary>
    /// A PDF from MCP or the browser bridge, built here around a card signature from
    /// another device. No card of this computer is opened, no PIN is asked and nothing is written.
    /// </summary>
    public byte[] SignPdfRemote(byte[] pdf, byte[] certificateDer, Func<byte[], byte[]> remoteSignature,
                                PdfStampPlacement? placement = null, PdfSignatureReason? reason = null)
    {
        ArgumentNullException.ThrowIfNull(pdf);
        ArgumentNullException.ThrowIfNull(certificateDer);
        ArgumentNullException.ThrowIfNull(remoteSignature);
        DocumentRegex.CheckLength(pdf.Length);
        var verify = Checked(certificateDer, remoteSignature);
        return RomanianCEIProfile.Issued(certificateDer)
            ? _pades.SignRomanian((byte[])pdf.Clone(), certificateDer,
                digest => verify(PhoneSigner.PhoneSignerDigestPolicy.CeiRequest(digest)), reason, placement)
            : _pades.Sign((byte[])pdf.Clone(), certificateDer, verify, placement, reason);
    }

    /// <summary>
    /// XAdES for a page around a card signature from another device, with the digest the page asked for
    /// (the portal asks for SHA-1).
    /// </summary>
    public byte[] SignXadesRemote(IReadOnlyList<string> files, XadesFormat format, XadesPackaging packaging,
                                  byte[] certificateDer, Func<byte[], byte[]> remoteSignature, string? digestAlgorithm = null)
    {
        ArgumentNullException.ThrowIfNull(files);
        ArgumentNullException.ThrowIfNull(certificateDer);
        ArgumentNullException.ThrowIfNull(remoteSignature);
        if (RomanianCEIProfile.Issued(certificateDer))
            throw new CardException(CardErrorKind.CardChanged, "Romanian cards are unavailable to the browser bridge.");
        return _xades.Sign(files, format, packaging, certificateDer, ChainCertificates.All,
                           Checked(certificateDer, remoteSignature), digestAlgorithm);
    }

    /// <summary>A signature from another device enters a document only if it is that card's signature of this digest.</summary>
    private static Func<byte[], byte[]> Checked(byte[] certificateDer, Func<byte[], byte[]> remoteSignature) => digestInfo =>
    {
        var signature = remoteSignature(digestInfo);
        if (!PhoneSigner.PhoneSignerDigestPolicy.Verify(signature, digestInfo, certificateDer))
            throw new CardException(CardErrorKind.UnexpectedResponse, "The signature does not belong to the chosen card");
        return signature;
    };

    private static byte[] ReadBoundedDocument(string path)
    {
        using var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (input.Length > DocumentRegex.MaximumDocumentBytes)
            throw new CardException(CardErrorKind.Format, "Document exceeds safe processing limits");
        var bytes = new byte[checked((int)input.Length)];
        input.ReadExactly(bytes);
        if (input.ReadByte() != -1) throw new CardException(CardErrorKind.Format, "Document changed while reading");
        return bytes;
    }

    /// <summary>Offline verification of a signed PDF, or of an XAdES file plus its detached documents.</summary>
    public IReadOnlyList<VerificationReport> Verify(string file, IReadOnlyList<string>? detachedDocs = null)
    {
        var bytes = ReadBoundedDocument(file);
        if (string.Equals(Path.GetExtension(file), ".pdf", StringComparison.OrdinalIgnoreCase))
            return Validator.ValidatePdf(bytes);
        var referenced = (detachedDocs ?? [])
            .ToDictionary(p => Path.GetFileName(p), File.ReadAllBytes, StringComparer.Ordinal);
        return Validator.ValidateXades(bytes, referenced);
    }

    /// <summary>D-06: <c>&lt;name&gt;-semnat.&lt;ext&gt;</c> next to the original, never overwriting (adds " (2)", " (3)"…).</summary>
    public static string DefaultOutputPath(string input, string? extension = null)
    {
        var dir = Path.GetDirectoryName(Path.GetFullPath(input)) ?? ".";
        var stem = Path.GetFileNameWithoutExtension(input);
        var ext = extension ?? Path.GetExtension(input);
        var candidate = Path.Combine(dir, $"{stem}-semnat{ext}");
        for (var n = 2; File.Exists(candidate); n++)
            candidate = Path.Combine(dir, $"{stem}-semnat ({n}){ext}");
        return candidate;
    }

    /// <summary>
    /// The read-only report about the device in <paramref name="reader"/> (spec/diagnostics.md §2), serialized with
    /// every other card call. No authentication and no PIN: only what <see cref="DeviceProbe.Allows"/> knows is sent.
    /// </summary>
    public string ProbeDevice(string? reader = null)
    {
        lock (s_cardLock)
        {
            using var transport = _connect(reader);
            return "reader " + DiagnosticLog.ReaderCode(transport.ReaderName) + "\n" + DeviceProbe.Run(transport);
        }
    }

    /// <summary>
    /// Reads the portrait and details for the selected certificate, separately from signing and serialized with every
    /// other card call. One connection, one access attempt, no signing-channel authentication and no PIN; nothing is
    /// retried. Blocks: call it off the UI thread. The document is personal data and is never logged.
    /// </summary>
    /// <param name="reader">Exact name of the reader holding the selected card.</param>
    /// <param name="expectedCertificateDer">That card's certificate; another card ends the read before any access attempt.</param>
    /// <param name="documentNumber">Up to nine characters, as printed.</param>
    /// <param name="birthDate">YYMMDD.</param>
    /// <param name="expiryDate">YYMMDD.</param>
    /// <exception cref="TravelDocumentException"/>
    /// <exception cref="OperationCanceledException"/>
    public IdentityDocument ReadIdentityDocument(string reader, byte[] expectedCertificateDer, string documentNumber,
                                                 string birthDate, string expiryDate, CancellationToken cancellation = default)
    {
        cancellation.ThrowIfCancellationRequested();
        if (string.IsNullOrEmpty(reader) || expectedCertificateDer is not { Length: > 0 }
            || !TravelDocumentReader.ValidInput(documentNumber, birthDate, expiryDate))
            throw new TravelDocumentException(TravelDocumentFailure.InvalidInput);
        lock (s_cardLock)
        {
            return IdentityDocumentConnection.Read(IdentityConnect ?? _connect, reader,
                expectedCertificateDer, documentNumber, birthDate, expiryDate, cancellation);
        }
    }

    // MARK: - Internals

    private sealed record LocalCard(CosmoXCard? Eid, IUsbSigningToken? Token, TokenInsertion? Insertion = null,
                                    RomanianCEICard? Romanian = null);

    private LocalCard OpenCard(ICardTransport transport, byte[]? atr, bool eidOnly, Action releaseReader,
                               bool localReaderOnly = false, string? selectedReader = null, bool moldovanOnly = false)
    {
        var epass = EPass2003Card.Matches(atr);
        var idPrime = IDPrimeCard.Matches(atr);
        var family = TokenRecognizer.Family(atr);
        if (RequiredEPass2003Reader is { } required &&
            (!epass || !string.Equals(required, transport.ReaderName, StringComparison.Ordinal)))
            throw new CardException(CardErrorKind.CardChanged, "Expected ePass2003 in the selected reader.");
        if (RequiredIDPrimeReader is { } expected &&
            (!idPrime || !string.Equals(expected, transport.ReaderName, StringComparison.Ordinal)))
            throw new CardException(CardErrorKind.CardChanged, "Expected SafeNet IDPrime in the selected reader.");
        if (RequiredSafeNetClientReader is { } clientReader &&
            (family != TokenFamily.SafeNetJava || !string.Equals(clientReader, transport.ReaderName, StringComparison.Ordinal)))
            throw new CardException(CardErrorKind.CardChanged, "Expected SafeNet eToken in the selected reader.");
        if (RequiredCryptoMateClientReader is { } acsReader &&
            (family != TokenFamily.CryptoMate64 || !string.Equals(acsReader, transport.ReaderName, StringComparison.Ordinal)))
            throw new CardException(CardErrorKind.CardChanged, "Expected ACS CryptoMate64 in the selected reader.");

        var enabled = ExperimentalTokens;
        if (family is { } clientFamily && enabled && !eidOnly && ClientEnabled(clientFamily))
        {
            var reader = transport.ReaderName;
            var original = (byte[])atr!.Clone();
            var insertion = InsertionFor(reader);
            // The installed client owns its own connection. Never hold PC/SC across a provider call.
            releaseReader();
            var synthetic = clientFamily == TokenFamily.CryptoMate64 ? SyntheticCryptoMateClient : SyntheticSafeNetClient;
            var (provider, trust) = synthetic ??
                (new SafeNetClientProvider(clientFamily), new UsbTokenTrust(ChainCertificates.MdqSign, ChainCertificates.MdTrustCa));
            return new LocalCard(null, new InstalledClientToken(clientFamily, reader, original, _connect, provider, trust), insertion);
        }
        var nativeEnabled = NativeTokensEnabled;
        if ((epass || idPrime) && !eidOnly && nativeEnabled)
        {
            var insertion = InsertionFor(transport.ReaderName);
            IUsbSigningToken token = idPrime
                ? OpenIDPrime?.Invoke(transport, nativeEnabled) ?? new IDPrimeCard(transport, nativeEnabled)
                : OpenEPass2003?.Invoke(transport, nativeEnabled) ?? new EPass2003Card(transport, nativeEnabled);
            return new LocalCard(null, token, insertion);
        }

        if (family is { } known)
            throw new CardException(CardErrorKind.UnsupportedToken, $"{known.DisplayName()} is unavailable for this operation.");

        // The card says which identity card it is; no setting does (spec/country-profiles.md). A Moldovan card
        // that names itself is asked nothing else. Any other card answers one read-only question, and a Romanian
        // CEI never reaches the Moldovan mutual authentication. A transport that cannot say what the card answered
        // to its reset (none of a reader's: test doubles) gives nothing to decide by and is served as it always was.
        if (atr is { Length: > 0 } && !RomanianCEIProfile.IsMoldovan(atr))
        {
            if (RomanianCEICard.Probe(transport) is { } cei)
            {
                // PC/SC also accepts substrings of a reader's name: the card of another reader is another card.
                if (selectedReader is not null && !string.Equals(selectedReader, transport.ReaderName, StringComparison.Ordinal))
                    throw new CardException(CardErrorKind.CardChanged, "The selected card reader changed.");
                DiagnosticLog.Shared.Record("card.profile", ("profile", DiagnosticValue.Code("ro-cei")));
                // PIN counters, PIN change and file decryption belong to the Moldovan card.
                if (moldovanOnly)
                    throw new CardException(CardErrorKind.CardChanged, "This operation is for a Moldovan identity card.");
                return new LocalCard(null, null, Romanian: cei);
            }
            // It says it is a CEI and its signing certificate cannot be read. Not a Moldovan card either.
            if (RomanianCEIProfile.IsRomanian(atr))
                throw new CardException(CardErrorKind.UnexpectedResponse, "The signing certificate of this Romanian identity card cannot be read.");
        }

        var eid = new CosmoXCard(transport, _trace);
        if (localReaderOnly) eid.RequireLocalReader(selectedReader);
        eid.Authenticate();
        return new LocalCard(eid, null);
    }

    private T WithCard<T>(string? reader, Func<LocalCard, T> operation, bool eidOnly = false,
                           bool localReaderOnly = false, bool nativeTokenLocalOnly = false)
    {
        lock (s_cardLock)
        {
            var previous = ReaderState;
            Report(SigningStep.Connecting);
            ICardTransport transport;
            try
            {
                transport = _connect(reader);
            }
            catch (CardException e)
            {
                PublishReaderState(new ReaderState.Error(e.Kind, e.Message));
                throw;
            }

            var held = true;
            void ReleaseReader()
            {
                if (!held) return;
                held = false;
                transport.Dispose();
            }
            try
            {
                if (nativeTokenLocalOnly && !transport.IsLocalReader)
                    throw new CardException(CardErrorKind.NoReader, "MPass SAC compatibility requires the selected local USB token.");
                var connected = transport.ReaderName;
                var idle = previous as ReaderState.CardPresent ?? new ReaderState.CardPresent(connected, null);
                var log = DiagnosticLog.Shared;
                var started = System.Diagnostics.Stopwatch.GetTimestamp();
                DiagnosticValue Elapsed() => DiagnosticValue.Int((long)System.Diagnostics.Stopwatch.GetElapsedTime(started).TotalMilliseconds);
                try
                {
                    var atr = transport.Atr;
                    if (log.IsEnabled)
                        log.Record("card.session", ("reader", DiagnosticValue.Code(DiagnosticLog.ReaderCode(connected))),
                            ("atr", DiagnosticValue.Hex(TokenRecognizer.DiagnosticAtr(atr ?? []))));
                    PublishReaderState(new ReaderState.Busy(connected, SigningStep.Authenticating));
                    Report(SigningStep.Authenticating);
                    // PC/SC also accepts substrings. A wallet selection must never drift to a similar reader name.
                    if (reader is not null && TokenRecognizer.Family(atr) is not null && !string.Equals(reader, connected, StringComparison.Ordinal))
                        throw new CardException(CardErrorKind.CardChanged, "The selected token reader changed.");
                    var card = OpenCard(transport, atr, eidOnly || localReaderOnly, ReleaseReader, localReaderOnly, reader,
                        moldovanOnly: eidOnly);
                    using var credential = card.Token as IDisposable;
                    var result = operation(card);
                    PublishReaderState(idle);
                    log.Record("card.session.done", ("ms", Elapsed()));
                    return result;
                }
                catch (CardException e) when (e.Kind is not CardErrorKind.Cancelled and not CardErrorKind.Format and not CardErrorKind.Network)
                {
                    log.Record("card.session.failed", ("error", DiagnosticValue.Code(DiagnosticLog.CodeFor(e))), ("ms", Elapsed()));
                    PublishReaderState(new ReaderState.Error(e.Kind, e.Message, connected));
                    throw;
                }
                catch (Exception e)
                {
                    // Consent, document and network failures do not mean the card itself failed.
                    log.Record("card.session.failed", ("error", DiagnosticValue.Code(DiagnosticLog.CodeFor(e))), ("ms", Elapsed()));
                    PublishReaderState(idle);
                    throw;
                }
            }
            finally { ReleaseReader(); }
        }
    }

    /// <summary>
    /// Reads the certificate and applies the identity guard (docs/09 §3.1b) before anything else happens: the
    /// consent UI, the stored-PIN lookup and VERIFY all run only for the expected card.
    /// </summary>
    private CertificateSummary ReadCertificate(LocalCard card, string? expectedCertificateSha1,
                                               string? expectedCertificateSha256)
    {
        var candidates = ReadCertificates(card);
        // The legacy SHA-1 guard cannot select a container. Never choose by enumeration order.
        var matches = expectedCertificateSha256 is null ? candidates :
            candidates.Where(c => c.Sha256.Equals(expectedCertificateSha256, StringComparison.OrdinalIgnoreCase)).ToArray();
        if (matches.Count != 1)
            throw new CardException(CardErrorKind.CardChanged, "Select one available signing certificate by SHA-256.");
        var summary = matches[0];
        CosmoXCard.EnsureExpectedCard(summary.Der, expectedCertificateSha1);
        return summary;
    }

    private IReadOnlyList<CertificateSummary> ReadCertificates(LocalCard card)
    {
        Report(SigningStep.ReadingCertificate);
        if (card.Romanian is { } cei) return [cei.Certificate];
        // The card said which card it is. A key alone decides only for a certificate restored from storage.
        if (card.Token is not { } token) return [CertificateSummary.FromDer(card.Eid!.ReadCertificate()) with { IsRomanianCEI = false }];
        return token.Certificates.Select(der => CertificateSummary.FromDer(der) with
        {
            IsRomanianCEI = false,
            IsEPass2003 = token.Family == TokenFamily.EPass2003,
            IsIDPrime = token.Family == TokenFamily.IdPrime,
            IsSafeNetClient = token.Family == TokenFamily.SafeNetJava,
            IsCryptoMateClient = token.Family == TokenFamily.CryptoMate64,
            UsesSignaturePin = token.UsesSignaturePin(der),
        }).ToArray();
    }

    private static Func<string?, ICardTransport> AnyReader(Func<ICardTransport> connect)
    {
        ArgumentNullException.ThrowIfNull(connect);
        return _ => connect();
    }

    private byte[] SignWithConsent(LocalCard card, CertificateSummary summary, byte[] digestInfo,
                                   ConsentProvider consent, string requester, IReadOnlyList<string> documents,
                                   string format, bool idPrimeMPassSHA1 = false)
    {
        // The scoped exemption for the exact gated MPass login on a native md940 user-role identity;
        // general SHA-1 and the signature-PIN role stay refused.
        var mpassExempt = idPrimeMPassSHA1 && summary.IsIDPrime && !summary.UsesSignaturePin;
        void EnsureMpassEnabled()
        {
            if (mpassExempt && !SafeNetMpassEnabled)
                throw new CardException(CardErrorKind.UnsupportedToken, "The SafeNet MPass option is disabled. No PIN attempt was made.");
        }
        EnsureMpassEnabled();
        if (card.Token is not null)
        {
            digestInfo = (byte[])digestInfo.Clone();
            UsbTokenTrust.ValidateDigestInfo(digestInfo, sha256Only: (summary.IsIDPrime || summary.UsesInstalledClient) && !mpassExempt);
        }
        // Keep the DER used for signing separate from the copy given to the consent code.
        var presented = card.Token is null && card.Romanian is null ? summary : summary with { Der = (byte[])summary.Der.Clone() };
        var answer = consent(new ConsentRequest
        {
            Requester = requester,
            Documents = documents,
            Format = format,
            Certificate = presented,
            RemainingAttempts = card.Insertion?.Remaining(summary.UsesSignaturePin),
            UsesNativeMpass = mpassExempt,
        });
        if (answer.IsCancelled)
            throw new CardException(CardErrorKind.Cancelled, "Signing cancelled by the user");

        if (card.Token is not null || card.Romanian is not null) summary.EnsureSameCard(presented);

        // Never auto-retry a PIN (protects the retry counter): a WrongPin bubbles up to the caller,
        // which deletes the stored PIN and shows the remaining attempts.
        Report(SigningStep.VerifyingPin);
        if (card.Romanian is { } cei)
        {
            if (!answer.MayUsePin) throw new CardException(CardErrorKind.Cancelled, "Approval ended.");
            Report(SigningStep.Signing);
            return cei.Sign(digestInfo, summary, answer.Pin!);
        }
        if (card.Token is { } token)
        {
            var pinMayHaveBeenSent = false;
            void EnsureEnabled()
            {
                if (!answer.MayUsePin) throw new CardException(CardErrorKind.Cancelled, "The PIN approval was revoked.");
                if (summary.UsesInstalledClient ? !ExperimentalTokens || !ClientEnabled(token.Family) : !NativeTokensEnabled)
                    throw new CardException(CardErrorKind.UnsupportedToken, "USB token support is disabled.");
                // IDPrime also runs this guard after VERIFY. The option gates the PIN, not a login already under way.
                if (!pinMayHaveBeenSent) EnsureMpassEnabled();
            }
            try
            {
                EnsureEnabled();
                Report(SigningStep.Signing);
                var signature = token.Sign(digestInfo, answer.Pin!, summary.Der, () =>
                {
                    EnsureEnabled();
                    pinMayHaveBeenSent = true;
                });
                if (!PhoneSigner.PhoneSignerDigestPolicy.Verify(signature, digestInfo, summary.Der))
                    throw new CardException(CardErrorKind.UnexpectedResponse, "The signature does not belong to the chosen token");
                card.Insertion!.SetRemaining(summary.UsesSignaturePin, -1);
                NotifyTokenPin(answer, new(summary, Succeeded: true, pinMayHaveBeenSent));
                return signature;
            }
            catch (Exception error)
            {
                if (error is CardException { Kind: CardErrorKind.WrongPin or CardErrorKind.PinBlocked, RemainingAttempts: { } attempts })
                    card.Insertion!.SetRemaining(summary.UsesSignaturePin, attempts);
                NotifyTokenPin(answer, new(summary, Succeeded: false, pinMayHaveBeenSent));
                throw;
            }
        }
        var eid = card.Eid!;
        eid.SelectGenericAdf();
        eid.VerifyPin(answer.Pin!);
        Report(SigningStep.Signing);
        return eid.Sign(digestInfo);
    }

    private static void NotifyTokenPin(ConsentResult consent, TokenPinOutcome outcome)
    {
        // A credential-storage failure must not turn a completed card signature into a failed one.
        try { consent.TokenPinCompleted?.Invoke(outcome); } catch (Exception) { }
    }

    private void Report(SigningStep step)
    {
        _trace?.Invoke($"step: {step}");
        Progress?.Invoke(this, step);
    }

    private static void WriteNew(string path, byte[] bytes)
    {
        using var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        stream.Write(bytes);
    }
}
