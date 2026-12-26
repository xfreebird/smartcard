using System.Security.Cryptography;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.Core;

/// <summary>One live, paired phone and its exact advertised certificate. A new session
/// needs a new selection. No method on this path opens a local reader or accepts a PIN.</summary>
public sealed class LegacyPhoneSigner
{
    private readonly byte[] _certificate;
    private readonly long _selection;
    private readonly object _gate = new();
    private LegacyBatchItem[]? _documents;
    private string? _batch;
    private int _next;
    private bool _signing, _finished;

    public static PhoneSignerComputer Create(Func<IPhoneSignerCentral> radio, SynchronizationContext? context = null) =>
        new(new LegacyPhoneStore(), radio, PhoneSignerContract.DeviceName(Environment.MachineName), context);

    /// <summary>Verify persistent removal independently of the controller's in-memory view.</summary>
    public static bool IsForgotten(PhoneSignerPeer peer)
    {
        var stored = new LegacyPhoneStore();
        return stored.Verified && !stored.Peers.Any(other => other.Is(peer.Key));
    }

    /// <summary>Capture on the controller's UI thread. The cached display certificate is not authorization.</summary>
    public static LegacyPhoneSigner? Capture(PhoneSignerComputer computer)
    {
        if (computer.Pairing != null || computer.LiveSession is not { } session ||
            computer.Phone?.Is(session.PhoneKey) != true || computer.Certificate is not { } shown) return null;
        var signer = Capture(session);
        return signer != null && signer._certificate.AsSpan().SequenceEqual(shown.Der) ? signer : null;
    }

    internal static LegacyPhoneSigner? Capture(PhoneSignerComputerSession session)
    {
        var generation = session.SelectionVersion;
        if (!session.IsOpen || session.Certificate is not { Length: > 0 } der) return null;
        try
        {
            var signer = new LegacyPhoneSigner(session, generation, der);
            return signer.IsCurrent ? signer : null;
        }
        catch (CryptographicException) { return null; }
    }

    private LegacyPhoneSigner(PhoneSignerComputerSession session, long generation, byte[] der)
    {
        Session = session;
        _selection = generation;
        Details = LegacyCardDetails.FromDer(der);
        _certificate = Details.ExportDer();
    }

    public PhoneSignerComputerSession Session { get; }
    public LegacyCardDetails Details { get; }
    public byte[] Certificate => (byte[])_certificate.Clone();

    public bool IsCurrent => !Details.IsExpired && !Details.IsNotYetValid && Session.IsOpen &&
        _certificate.AsSpan().SequenceEqual(Session.Certificate) && Session.SelectionVersion == _selection;

    public bool IsSameSession(LegacyPhoneSigner? other) => other != null && ReferenceEquals(Session, other.Session)
        && _selection == other._selection && _certificate.AsSpan().SequenceEqual(other._certificate) && IsCurrent;

    private void Check()
    {
        if (!Session.IsOpen) throw new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost);
        if (!IsCurrent) throw new PhoneSignerException(PhoneSignerFailureCode.CardChanged);
    }

    /// <summary>Invoke on a worker. Only digest, names, origin and the certificate hash reach the phone.</summary>
    public byte[] SignDigest(string batch, int index, IReadOnlyList<string> names, byte[] digestInfo,
        string? origin = null, Action<PhoneSignerStage?>? stage = null, CancellationToken cancellation = default)
    {
        cancellation.ThrowIfCancellationRequested();
        Check();
        if (names.Count is 0 or > PhoneSignerContract.MaxDocuments ||
            (origin != null && (string.IsNullOrWhiteSpace(origin) || origin != PhoneSignerContract.DisplayName(origin)
             || names.Count != 1 || index != 0)) ||
            (origin == null && PhoneSignerDigestPolicy.Algorithm(digestInfo) != HashAlgorithmName.SHA256))
            throw new PhoneSignerException(PhoneSignerFailureCode.InvalidRequest);
        var request = new PhoneSignerSignRequest(batch, index, names, Details.Sha256,
            (byte[])digestInfo.Clone(), origin: origin);
        try
        {
            var result = Session.SignAndWait(request, _certificate, value => stage?.Invoke(value), cancellation);
            Check();
            return result;
        }
        finally { stage?.Invoke(null); }
    }

    /// <summary>One portal document with its authenticated requesting origin.</summary>
    public byte[] SignSnapshot(LegacySigningService service, string path, byte[] bytes, LegacySigningOptions options,
        string origin, string batch, Action<PhoneSignerStage?>? stage = null, CancellationToken cancellation = default,
        string xadesAlgorithm = "SHA-256")
    {
        Check();
        if (string.IsNullOrWhiteSpace(origin)) throw new PhoneSignerException(PhoneSignerFailureCode.InvalidRequest);
        DocumentRegex.CheckLength(bytes.Length);
        var name = Path.GetFileName(path);
        return service.SignPhoneSnapshot(path, (byte[])bytes.Clone(), _certificate, options.Freeze(),
            info => SignDigest(batch, 0, [name], info, origin, stage, cancellation), xadesAlgorithm);
    }

    /// <summary>One capture is used for exactly one ordered local batch. Freeze every
    /// input hash and option before the first phone approval. No error can be retried.</summary>
    public void SignFile(LegacySigningService service, IReadOnlyList<LegacyBatchItem> items, int index,
        string output, string batch, Action<PhoneSignerStage?>? stage = null, CancellationToken cancellation = default)
    {
        LegacyBatchItem[] frozen;
        lock (_gate)
        {
            if (_signing || _finished || index != _next || index < 0 || index >= items.Count ||
                string.IsNullOrWhiteSpace(batch) || (_batch != null && _batch != batch)) throw InvalidBatch();
            _batch = batch;
            _documents ??= items.Select(item => item with
            {
                Path = Path.GetFullPath(item.Path), Options = item.Options.Freeze()
            }).ToArray();
            frozen = _documents;
            if (items.Count != frozen.Length || frozen.Any(item =>
                item.InputSha256 is not { Length: 64 } hash || !hash.All(Uri.IsHexDigit)) ||
                !string.Equals(frozen[index].Path, Path.GetFullPath(items[index].Path), StringComparison.OrdinalIgnoreCase)
                || frozen[index].InputSha256 != items[index].InputSha256) throw InvalidBatch();
            _signing = true;
        }
        var success = false;
        try
        {
            cancellation.ThrowIfCancellationRequested();
            Check();
            var target = Path.GetFullPath(output);
            if (File.Exists(target) || Directory.Exists(target) ||
                frozen.Any(entry => string.Equals(entry.Path, target, StringComparison.OrdinalIgnoreCase)))
                throw new IOException("Choose a new output file.");
            var item = frozen[index];
            var bytes = LegacyVerification.ReadFile(item.Path);
            using var sha = SHA256.Create();
            if (!string.Equals(Hex.Encode(sha.ComputeHash(bytes)), item.InputSha256, StringComparison.OrdinalIgnoreCase))
                throw new CardException(CardErrorKind.Format, "The input changed after selection.");
            const int size = PhoneSignerContract.MaxDocuments;
            var part = index / size;
            var names = frozen.Skip(part * size).Take(size).Select(entry => Path.GetFileName(entry.Path)).ToArray();
            var signed = service.SignPhoneSnapshot(item.Path, bytes, _certificate, item.Options,
                info => SignDigest($"{batch}-{part}", index % size, names, info, null, stage, cancellation), "SHA-256");
            service.WriteSignedOutput(target, signed);
            success = true;
        }
        finally
        {
            lock (_gate)
            {
                _signing = false;
                _finished = !success || ++_next == frozen.Length;
                if (_finished) _documents = null;
            }
        }
    }

    private static PhoneSignerException InvalidBatch() => new(PhoneSignerFailureCode.InvalidRequest);
}

public sealed partial class LegacySigningService
{
    internal byte[] SignPdfRemote(byte[] pdf, byte[] certificate, Func<byte[], byte[]> sign,
        PdfStampPlacement? placement, PdfSignatureReason? reason)
    {
        DocumentRegex.CheckLength(pdf.Length);
        return SignPhoneSnapshot("", (byte[])pdf.Clone(), (byte[])certificate.Clone(),
            new LegacySigningOptions(Stamp: placement, Reason: reason).Freeze(), sign, "SHA-256");
    }

    internal byte[] SignPhoneSnapshot(string path, byte[] bytes, byte[] certificate, LegacySigningOptions options,
        Func<byte[], byte[]> sign, string algorithm)
    {
        DocumentRegex.CheckLength(bytes.Length);
        var requested = algorithm switch
        {
            "SHA-256" => HashAlgorithmName.SHA256,
            "SHA-1" when options.Format != LegacySignatureFormat.PadesT => HashAlgorithmName.SHA1,
            _ => throw new PhoneSignerException(PhoneSignerFailureCode.InvalidRequest)
        };
        var details = LegacyCardDetails.FromDer(certificate);
        byte[] Sign(byte[] digest)
        {
            if (details.IsExpired || details.IsNotYetValid) throw new PhoneSignerException(PhoneSignerFailureCode.CardChanged);
            if (PhoneSignerDigestPolicy.Algorithm(digest) != requested) throw new PhoneSignerException(PhoneSignerFailureCode.InvalidRequest);
            var signature = sign((byte[])digest.Clone());
            if (!PhoneSignerDigestPolicy.Verify(signature, digest, certificate)) throw new PhoneSignerException(PhoneSignerFailureCode.CardError);
            return signature;
        }
        if (options.Format == LegacySignatureFormat.PadesT)
            return _pades.Sign(bytes, certificate, Sign, options.Stamp, options.Reason);
        var format = options.Format switch
        {
            LegacySignatureFormat.XadesBes => XadesFormat.Bes,
            LegacySignatureFormat.XadesT => XadesFormat.T,
            LegacySignatureFormat.XadesC => XadesFormat.C,
            _ => throw new ArgumentOutOfRangeException(nameof(options))
        };
        return _xades.Sign([path], format, options.Packaging, certificate, [_issuer, _root], Sign,
            digestAlgorithm: algorithm, capturedFiles: [bytes]);
    }
}
