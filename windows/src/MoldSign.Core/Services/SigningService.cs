namespace MoldSign.Core;

/// <summary>
/// App-facing facade (docs/09 §3.4). Synchronous like the Swift core: call it off the UI thread.
/// Owns the process-wide card lock: UI and bridge requests queue behind it, because two interleaved
/// secure-messaging sessions desync the SSC (6988).
/// </summary>
public sealed class SigningService : IDocumentSigner, IDocumentVerifier
{
    private static readonly object s_cardLock = new();

    private readonly Func<string?, ICardTransport> _connect;
    private readonly Action<string>? _trace;
    private readonly PadesSigner _pades;
    private readonly XadesSigner _xades;
    private ReaderState _readerState = new ReaderState.NoReader();
    private volatile bool _experimentalTokens;

    /// <summary>
    /// Opt in to the exact supported USB token profile. Never try a second driver after a failed exchange.
    /// </summary>
    public bool ExperimentalTokens
    {
        get => _experimentalTokens;
        set => _experimentalTokens = value;
    }

    // Synthetic-token tests supply a private test chain without changing the production trust anchors.
    internal Func<ICardTransport, bool, EPass2003Card>? OpenEPass2003 { get; init; }

    /// <summary>When explicitly selecting ePass2003, never fall back to an eID or a partial reader-name match.</summary>
    public string? RequiredEPass2003Reader { get; init; }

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
    public CertificateSummary Certificate(string? reader = null) =>
        WithCard(reader, card => ReadCertificate(card, expectedCertificateSha1: null));

    /// <summary>
    /// Tries left on the card's PIN and unblocking code. No PIN is sent and no try is spent.
    /// <paramref name="expectedCertificateSha1"/>: the card the question is about; another card fails with
    /// <see cref="CardErrorKind.CardChanged"/>.
    /// </summary>
    public CardPinStatus PinStatus(string? reader = null, string? expectedCertificateSha1 = null) =>
        WithCard(reader, card =>
        {
            if (!string.IsNullOrEmpty(expectedCertificateSha1)) ReadCertificate(card, expectedCertificateSha1);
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
                entries.Add(new CardEntry(reader, Certificate(reader)));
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
    /// <param name="expectedCertificateSha1">
    /// SHA-1 of the card the user chose (wallet selection, bridge <c>certificateId</c>). A different card in the
    /// reader fails with <see cref="CardErrorKind.CardChanged"/> before consent and before VERIFY.
    /// </param>
    public (byte[] Signature, CertificateSummary Certificate) SignDigestInfo(byte[] digestInfo, ConsentProvider consent,
                                                                            string requester = "Tu", string format = "RAW",
                                                                            string? reader = null,
                                                                            string? expectedCertificateSha1 = null)
    {
        ArgumentNullException.ThrowIfNull(digestInfo);
        ArgumentNullException.ThrowIfNull(consent);
        return WithCard(reader, card =>
        {
            var summary = ReadCertificate(card, expectedCertificateSha1);
            var signature = SignWithConsent(card, summary, digestInfo, consent, requester, [], format);
            return (signature, summary);
        });
    }

    /// <summary>Builds a detached, timestamped CMS for a SHA-256 content digest in one reader session.</summary>
    public byte[] SignCmsForHash(byte[] digest, ConsentProvider consent, string requester = "CLI", string? reader = null)
    {
        ArgumentNullException.ThrowIfNull(digest);
        ArgumentNullException.ThrowIfNull(consent);
        if (digest.Length != 32) throw new ArgumentException("Expected a SHA-256 digest", nameof(digest));
        var snapshot = (byte[])digest.Clone();
        return WithCard(reader, card =>
        {
            var summary = ReadCertificate(card, expectedCertificateSha1: null);
            var der = summary.Der;
            return _pades.BuildCms(snapshot, der, digestInfo =>
                SignWithConsent(card, summary, digestInfo, consent, requester, [], "CMS"));
        });
    }

    /// <summary>PAdES-T signature of <paramref name="input"/> into <paramref name="output"/>.</summary>
    /// <param name="reader">Reader holding the card to sign with; null = the connect callback's default.</param>
    /// <param name="expectedCertificateSha1">Identity guard, see <see cref="SignDigestInfo"/>.</param>
    /// <param name="reason">Written to the signature (/Reason); null = the standard one. A stamp that names its own reason overrides it.</param>
    public SignResult SignPdf(string input, string output, ConsentProvider consent, string requester = "Tu",
                              string? reader = null, string? expectedCertificateSha1 = null, PdfStampPlacement? placement = null,
                              PdfSignatureReason? reason = null)
    {
        ArgumentNullException.ThrowIfNull(consent);
        var pdf = ReadBoundedDocument(input);
        return WithCard(reader, card =>
        {
            var summary = ReadCertificate(card, expectedCertificateSha1);
            var der = summary.Der;
            var signed = _pades.Sign(pdf, der, digestInfo =>
                SignWithConsent(card, summary, digestInfo, consent, requester, [Path.GetFileName(input)], "PAdES-T"), placement, reason);
            Report(SigningStep.Writing);
            WriteNew(output, signed);
            Report(SigningStep.Done);
            return new SignResult([output], summary, "PAdES-T");
        });
    }

    /// <summary>Signs an immutable in-memory PDF while retaining the shared card-operation lock.
    /// The consent callback sees the exact certificate before PIN verification and may reject it.</summary>
    public byte[] SignPdfBytes(byte[] pdf, ConsentProvider consent, string requester = "Local automation",
                               string? reader = null, PdfSignatureReason? reason = null, PdfStampPlacement? placement = null)
    {
        ArgumentNullException.ThrowIfNull(pdf);
        DocumentRegex.CheckLength(pdf.Length);
        ArgumentNullException.ThrowIfNull(consent);
        var snapshot = (byte[])pdf.Clone();
        return WithCard(reader, card =>
        {
            var summary = ReadCertificate(card, expectedCertificateSha1: null);
            var der = summary.Der;
            return _pades.Sign(snapshot, der, digestInfo =>
                SignWithConsent(card, summary, digestInfo, consent, requester, ["PDF document"], "PAdES-T"), placement, reason);
        });
    }

    /// <summary>XAdES signature over <paramref name="files"/> written to <paramref name="output"/>.</summary>
    /// <param name="reader">Reader holding the card to sign with; null = the connect callback's default.</param>
    /// <param name="expectedCertificateSha1">Identity guard, see <see cref="SignDigestInfo"/>.</param>
    public SignResult SignXades(IReadOnlyList<string> files, XadesFormat format, XadesPackaging packaging,
                                string output, ConsentProvider consent, string requester = "Tu",
                                string? reader = null, string? expectedCertificateSha1 = null, string? digestAlgorithm = null)
    {
        ArgumentNullException.ThrowIfNull(files);
        ArgumentNullException.ThrowIfNull(consent);
        var label = format switch { XadesFormat.Bes => "XAdES-BES", XadesFormat.T => "XAdES-T", _ => "XAdES-C" };
        return WithCard(reader, card =>
        {
            var summary = ReadCertificate(card, expectedCertificateSha1);
            var der = summary.Der;
            var xml = _xades.Sign(files, format, packaging, der, ChainCertificates.All, digestInfo =>
                SignWithConsent(card, summary, digestInfo, consent, requester,
                                files.Select(Path.GetFileName).OfType<string>().ToArray(), label), digestAlgorithm);
            Report(SigningStep.Writing);
            WriteNew(output, xml);
            Report(SigningStep.Done);
            return new SignResult([output], summary, label);
        });
    }

    /// <summary>
    /// Signs one document in the chosen <paramref name="format"/> (the Sign page's per-document picker): PAdES-T for a
    /// PDF, or XAdES-BES/T/C over any file, PDFs included (detached over the bytes → <c>&lt;name&gt;-semnat.xml</c>).
    /// Output next to the input, never overwriting (<see cref="SignatureFormats.OutputPath"/>).
    /// </summary>
    public SignResult Sign(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
                           string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null,
                           PdfSignatureReason? reason = null)
    {
        ArgumentNullException.ThrowIfNull(input);
        if (!SignatureFormats.Allowed(input).Contains(format))
            throw new ArgumentException($"{SignatureFormats.Label(format)} cannot sign {Path.GetFileName(input)}", nameof(format));
        var output = SignatureFormats.OutputPath(input, format);
        return SignatureFormats.ToXades(format) is { } xades
            ? SignXades([input], xades, packaging, output, consent, requester, reader, expectedCertificateSha1)
            : SignPdf(input, output, consent, requester, reader, expectedCertificateSha1, reason: reason);
    }

    public SignResult SignVisible(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
        PdfStampPlacement placement, string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null)
    {
        if (format != SignatureFormat.PadesT) throw new ArgumentException("A visible stamp requires a PDF signature", nameof(format));
        return SignPdf(input, SignatureFormats.OutputPath(input, format), consent, requester, reader, expectedCertificateSha1, placement);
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
        var output = SignatureFormats.OutputPath(input, format);
        byte[] Remote(byte[] digestInfo)
        {
            Report(SigningStep.Signing);
            return remoteSignature(digestInfo);
        }
        byte[] signed;
        if (SignatureFormats.ToXades(format) is { } xades)
        {
            signed = _xades.Sign([input], xades, packaging, certificateDer, ChainCertificates.All, Remote);
        }
        else
        {
            signed = _pades.Sign(ReadBoundedDocument(input), certificateDer, Remote, placement, reason);
        }
        Report(SigningStep.Writing);
        WriteNew(output, signed);
        Report(SigningStep.Done);
        return new SignResult([output], summary, SignatureFormats.Label(format));
    }

    /// <summary>
    /// Browser bridge through the phone (PS-08): the PDF a page sent, built here around a card signature from
    /// another device. No card of this computer is opened, no PIN is asked and nothing is written.
    /// </summary>
    public byte[] SignPdfRemote(byte[] pdf, byte[] certificateDer, Func<byte[], byte[]> remoteSignature,
                                PdfStampPlacement? placement = null, PdfSignatureReason? reason = null)
    {
        ArgumentNullException.ThrowIfNull(pdf);
        ArgumentNullException.ThrowIfNull(certificateDer);
        ArgumentNullException.ThrowIfNull(remoteSignature);
        DocumentRegex.CheckLength(pdf.Length);
        return _pades.Sign((byte[])pdf.Clone(), certificateDer, Checked(certificateDer, remoteSignature), placement, reason);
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
            return IdentityDocumentConnection.Read(IdentityConnect ?? _connect, ExperimentalTokens, reader,
                expectedCertificateDer, documentNumber, birthDate, expiryDate, cancellation);
        }
    }

    // MARK: - Internals

    private sealed record LocalCard(CosmoXCard? Eid, EPass2003Card? Token);

    private LocalCard OpenCard(ICardTransport transport, byte[]? atr, bool eidOnly,
                               bool localReaderOnly = false, string? selectedReader = null)
    {
        var supported = EPass2003Card.Matches(atr);
        if (RequiredEPass2003Reader is { } required &&
            (!supported || !string.Equals(required, transport.ReaderName, StringComparison.Ordinal)))
            throw new CardException(CardErrorKind.CardChanged, "Expected ePass2003 in the selected reader.");

        var enabled = ExperimentalTokens;
        if (supported && !eidOnly && enabled)
            return new LocalCard(null, OpenEPass2003?.Invoke(transport, enabled) ?? new EPass2003Card(transport, enabled));

        if ((supported || ExperimentalTokens || eidOnly) && TokenRecognizer.Family(atr) is { } family)
            throw new CardException(CardErrorKind.UnsupportedToken, $"{family.DisplayName()} is unavailable for this operation.");

        var eid = new CosmoXCard(transport, _trace);
        if (localReaderOnly) eid.RequireLocalReader(selectedReader);
        eid.Authenticate();
        return new LocalCard(eid, null);
    }

    private T WithCard<T>(string? reader, Func<LocalCard, T> operation, bool eidOnly = false,
                           bool localReaderOnly = false)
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

            using (transport)
            {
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
                    var result = operation(OpenCard(transport, atr, eidOnly || localReaderOnly, localReaderOnly, reader));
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
        }
    }

    /// <summary>
    /// Reads the certificate and applies the identity guard (docs/09 §3.1b) before anything else happens: the
    /// consent UI, the stored-PIN lookup and VERIFY all run only for the expected card.
    /// </summary>
    private CertificateSummary ReadCertificate(LocalCard card, string? expectedCertificateSha1)
    {
        Report(SigningStep.ReadingCertificate);
        var der = card.Token?.Certificate ?? card.Eid!.ReadCertificate();
        CosmoXCard.EnsureExpectedCard(der, expectedCertificateSha1);
        return CertificateSummary.FromDer(der) with { IsEPass2003 = card.Token is not null };
    }

    private static Func<string?, ICardTransport> AnyReader(Func<ICardTransport> connect)
    {
        ArgumentNullException.ThrowIfNull(connect);
        return _ => connect();
    }

    private byte[] SignWithConsent(LocalCard card, CertificateSummary summary, byte[] digestInfo,
                                   ConsentProvider consent, string requester, IReadOnlyList<string> documents,
                                   string format)
    {
        if (card.Token is not null)
        {
            digestInfo = (byte[])digestInfo.Clone();
            EPass2003Card.ValidateDigestInfo(digestInfo);
        }
        var answer = consent(new ConsentRequest
        {
            Requester = requester,
            Documents = documents,
            Format = format,
            Certificate = summary,
        });
        if (answer.IsCancelled)
            throw new CardException(CardErrorKind.Cancelled, "Signing cancelled by the user");

        // Never auto-retry a PIN (protects the retry counter): a WrongPin bubbles up to the caller,
        // which deletes the stored PIN and shows the remaining attempts.
        Report(SigningStep.VerifyingPin);
        if (card.Token is { } token)
        {
            if (!ExperimentalTokens)
                throw new CardException(CardErrorKind.UnsupportedToken, "Experimental USB tokens disabled.");
            Report(SigningStep.Signing);
            return token.Sign(digestInfo, answer.Pin!, summary.Der);
        }
        var eid = card.Eid!;
        eid.SelectGenericAdf();
        eid.VerifyPin(answer.Pin!);
        Report(SigningStep.Signing);
        return eid.Sign(digestInfo);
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
