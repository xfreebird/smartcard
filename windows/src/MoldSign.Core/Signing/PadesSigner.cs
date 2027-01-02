using System.Globalization;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace MoldSign.Core;

/// <summary>
/// PAdES-B-T signer: detached CMS (signingCertificateV2!) + iText-style incremental update, RFC 3161
/// token from MDQTSA (docs/02-pades-signing.md). The file is read through <see cref="PdfStructure"/> and the
/// update written by <see cref="PdfIncrement"/>, as in Swift <c>Formats/Signing.swift</c>.
/// </summary>
public sealed class PadesSigner
{
    public PadesSigner(TrustServices trust) => Trust = trust ?? throw new ArgumentNullException(nameof(trust));

    /// <summary>TSA client for the signature timestamp (PAdES-T is what the portal requires).</summary>
    public TrustServices Trust { get; }
    internal Action<SigningStep>? Progress { get; init; }

    private const int Reserve = 37960;   // same reserve as the MoldSign Java app
    private const string RangePlaceholder = "/ByteRange [0 0000000000 0000000000 0000000000 ]";
    private const string ContentsMarker = "/Contents<";

    /// <summary>
    /// Signs <paramref name="pdf"/> (or counter-signs it when it already carries signatures). The original
    /// bytes are never changed: one incremental update is appended.
    /// <paramref name="signDigestInfo"/> receives the DigestInfo(SHA-256) of the signed attributes and
    /// returns the card's RSA signature; it is where consent + VERIFY happen. A stamp that names its
    /// own reason overrides the document reason. Mirrors Swift <c>PAdESSigner.signPDF</c>.
    /// </summary>
    public byte[] Sign(byte[] pdf, byte[] certificateDer, Func<byte[], byte[]> signDigestInfo,
                       PdfStampPlacement? placement = null, PdfSignatureReason? reason = null)
        => SignPdf(pdf, certificateDer, signDigestInfo, placement, reason, false);

#if !LEGACY
    /// <summary>
    /// The same document signature for a Romanian identity card (spec/country-profiles.md): ECDSA P-384 over
    /// SHA-384 and no timestamp, so no service is asked anything. <paramref name="signDigest"/> receives the 48
    /// bytes of the digest and returns the card's signature in DER. The stamp has no Moldovan place, motto or coat
    /// of arms. <paramref name="timestamp"/> returns a token for the signature it is given: this app passes none,
    /// and a test does, for a document as another program makes it.
    /// </summary>
    internal byte[] SignRomanian(byte[] pdf, byte[] certificateDer, Func<byte[], byte[]> signDigest,
                                 PdfSignatureReason? reason = null, PdfStampPlacement? placement = null,
                                 Func<byte[], byte[]>? timestamp = null)
        => SignPdf(pdf, certificateDer, signDigest, placement, reason, true, timestamp);
#endif

    private byte[] SignPdf(byte[] pdf, byte[] certificateDer, Func<byte[], byte[]> signDigestInfo,
                           PdfStampPlacement? placement, PdfSignatureReason? reason, bool romanian,
                           Func<byte[], byte[]>? timestamp = null)
    {
        ArgumentNullException.ThrowIfNull(pdf);
        DocumentRegex.CheckLength(pdf.Length);
        ArgumentNullException.ThrowIfNull(signDigestInfo);
        // The handwritten signature read from a card is drawn only for that card's own certificate.
        if (placement is { IsHandwritten: true } && (!romanian ||
            !SHA256.HashData(certificateDer).AsSpan().SequenceEqual(placement.HandwritingCertificate)))
            throw new CardException(CardErrorKind.Format, "The signature image belongs to another card.");
        // The card that signs decides how the stamp is drawn, whatever the editor showed.
        if (placement is not null && placement.IsRomanian != romanian) placement = placement with { IsRomanian = romanian };
        placement?.Validate(pdf);
        using var processing = DocumentRegex.BeginProcessing();
        var signingDate = DateTimeOffset.Now;
#if LEGACY
        using var stampCertificate = placement is null ? null : SigningAsn.Certificate(certificateDer);
        var holder = stampCertificate?.GetNameInfo(X509NameType.SimpleName, false) ?? "";
#else
        var holder = placement is null ? "" : CertificateSummary.FromDer(certificateDer).CommonName;
#endif
        byte[] result;
        int hexStart;
        try
        {
            (result, hexStart) = Prepare(pdf, placement, reason ?? PdfSignatureReason.Standard, holder, signingDate, romanian);
        }
        // The readers check what they index; a file that still gets past a check is refused, never half-signed.
        catch (Exception error) when (error is IndexOutOfRangeException or ArgumentOutOfRangeException or OverflowException)
        {
            throw PdfStructure.Damaged();
        }
        var hexEnd = hexStart + Reserve;
#if LEGACY
        // Framework lacks IncrementalHash. TransformFinalBlock copies its input, so give it an empty final block.
        using var hash = SHA256.Create();
        hash.TransformBlock(result, 0, hexStart - 1, null, 0);
        hash.TransformBlock(result, hexEnd + 1, result.Length - hexEnd - 1, null, 0);
        hash.TransformFinalBlock([], 0, 0);
        var cms = BuildCms(hash.Hash!, certificateDer, signDigestInfo, signingDate);
#else
        using var hash = IncrementalHash.CreateHash(romanian ? HashAlgorithmName.SHA384 : HashAlgorithmName.SHA256);
        hash.AppendData(result.AsSpan(0, hexStart - 1));
        hash.AppendData(result.AsSpan(hexEnd + 1));
        var digest = hash.GetHashAndReset();
        var cms = romanian ? BuildRomanianCms(digest, certificateDer, signDigestInfo, signingDate, timestamp)
                           : BuildCms(digest, certificateDer, signDigestInfo, signingDate);
#endif
        var hex = Convert.ToHexString(cms).ToLowerInvariant();
        if (hex.Length > Reserve) throw Format("CMS too large for placeholder");
        Encoding.ASCII.GetBytes(hex).CopyTo(result, hexStart);
        return result;
    }

    /// <summary>The file with its update appended and /ByteRange filled in; <c>HexStart</c> is the first hex digit of /Contents.</summary>
    private static (byte[] Signed, int HexStart) Prepare(byte[] pdf, PdfStampPlacement? placement, PdfSignatureReason reason,
                                                        string holder, DateTimeOffset signingDate, bool romanian)
    {
        var invariant = CultureInfo.InvariantCulture;
        var document = new PdfStructure(pdf);
        if (document.IsEncrypted) throw Format(PdfSigningFailure.Encrypted);
        var root = document.Root();
        var catalog = document.Catalog();
#if !LEGACY
        // For a report about a file that would not sign or open: how it is built, never what it holds.
        DiagnosticLog.Shared.Record("pdf.sign",
            ("bytes", DiagnosticValue.Int(pdf.Length)), ("xref", DiagnosticValue.Code(document.UsesXRefStream ? "stream" : "table")),
            ("rebuilt", DiagnosticValue.Bool(document.Rebuilt)), ("before-header", DiagnosticValue.Int(document.Origin)),
            ("stamp", DiagnosticValue.Bool(placement is not null)));
#endif

        var update = new PdfIncrement(document);
        long sigNum = update.Allocate(), acroNum = update.Allocate(), fieldNum = update.Allocate();
        var language = placement?.Language ?? PdfStampText.CurrentLanguage;
        var reasonText = (placement?.Reason ?? reason).ForCard(romanian).Text(language);

        // --- signature dictionary (ByteRange + Contents use fixed-width placeholders) ---
        // The text the portal accepted, byte for byte; only /Reason can differ, and the standard one does not.
        var date = signingDate.UtcDateTime.ToString("'D:'yyyyMMddHHmmss'Z'", invariant);
        var sigDict = $"<< /Type/Sig /Filter/Adobe.PPKLite /SubFilter/ETSI.CAdES.detached {RangePlaceholder} " +
            $"{ContentsMarker}{new string('0', Reserve)}> /M({date}) /Reason{PdfValue.TextString(reasonText).Serialized} " +
            (romanian ? "" : "/Location(Moldova) ") +
            "/ContactInfo() /Prop_Build<</App<</Name/>>>> >>";

        // --- form: a new one, or the existing one with our field appended (counter-signature) ---
        var fieldRef = PdfValue.Ref(fieldNum, 0);
        IReadOnlyList<PdfValue> existingFields = [];
        PdfDict Extended(PdfDict form)
        {
            existingFields = document.Resolve(form["/Fields"]) switch
            {
                { ArrayValue: { } items } => items,
                null or { IsNull: true } => [],
                _ => throw Format("Cannot resolve AcroForm /Fields safely"),
            };
            form = form.With("/Fields", PdfValue.Array([.. existingFields, fieldRef]));
            var flags = document.Resolve(form["/SigFlags"])?.IntValue ?? 0;
            return form.With("/SigFlags", PdfValue.Number(flags | 3));
        }
        // (object number, body) written after the signature dictionary and the field
        (long Number, string Body) formObject;
        string? newForm = null;
        switch (catalog["/AcroForm"])
        {
            case { RefValue: { } reference }:
                // counter-sign: the catalog keeps pointing at the form, which gets a new version
                if (document.Object(reference.Number).DictValue is not { } stored) throw Format("AcroForm object not found");
                formObject = (reference.Number, Extended(stored).Serialized);
                break;
            case { DictValue: { } inline }:
                catalog = catalog.With("/AcroForm", PdfValue.Dict(Extended(inline)));
                formObject = (root.Number, AddingEsic(catalog).Serialized);
                break;
            case null or { IsNull: true }:
                newForm = string.Create(invariant, $"<</Fields[{fieldNum} 0 R]/SigFlags 3>>");
                catalog = catalog.With("/AcroForm", PdfValue.Ref(acroNum, 0));
                formObject = (root.Number, AddingEsic(catalog).Serialized);
                break;
            default:
                throw PdfStructure.Damaged();
        }
        var name = string.Create(invariant, $"Signature{HighestSignatureIndex(document, existingFields) + 1}");

        string field;
        List<(long Number, string Body)> extra = [];
        if (placement is not null)
            (field, extra) = StampPdf.Appearance(document, catalog, update, fieldNum, sigNum, name, placement, reasonText, holder, signingDate);
        else
        {
            // first page for the widget's /P (optional)
            var page = FirstPage(document, catalog) is { } first ? string.Create(invariant, $"/P {first.Number} {first.Generation} R") : "";
            field = string.Create(invariant, $"<</FT/Sig /T({name}) /Type/Annot /Subtype/Widget /Rect[0 0 0 0] /F 0 {page} /V {sigNum} 0 R>>");
        }
        update.Put(sigNum, sigDict);
        if (newForm is not null) update.Put(acroNum, newForm);
        update.Put(fieldNum, field);
        update.Put(formObject.Number, formObject.Body);
        foreach (var (number, body) in extra) update.Put(number, body);

        // --- cross-reference section in the form the file already uses ---
        var appendOffset = pdf.Length;
        if (update.Position(ContentsMarker, sigNum) is not { } contentsAt || update.Position(RangePlaceholder, sigNum) is not { } rangeAt)
            throw Format("Contents marker not found");
        // Offsets count from the %PDF- header; /ByteRange below counts from the first byte of the file.
        var appended = update.Finish(appendOffset - document.Origin);
        DocumentRegex.CheckLength(appended.Length);
        var signed = new byte[appendOffset + appended.Length];
        pdf.CopyTo(signed, 0);
        appended.CopyTo(signed, appendOffset);

        // --- ByteRange around the /Contents hex ---
        var hexStart = appendOffset + contentsAt + ContentsMarker.Length;   // first hex char
        var hexEnd = hexStart + Reserve;                                     // byte after last hex char
        var range = string.Create(invariant, $"/ByteRange [0 {hexStart - 1:D10} {hexEnd + 1:D10} {signed.Length - hexEnd - 1:D10} ]");
        if (range.Length != RangePlaceholder.Length) throw Format("PDF is too large");
        var rangeStart = appendOffset + rangeAt;
        if (!signed.AsSpan(rangeStart, RangePlaceholder.Length).SequenceEqual(Encoding.ASCII.GetBytes(RangePlaceholder)) ||
            signed[hexStart - 1] != (byte)'<' || signed[hexEnd] != (byte)'>')
            throw Format("ByteRange placeholder not found");
        Encoding.ASCII.GetBytes(range).CopyTo(signed, rangeStart);
        return (signed, hexStart);
    }

    /// <summary>PAdES needs the ESIC extension level in the catalog. An /Extensions entry kept in another object is left alone.</summary>
    internal static PdfDict AddingEsic(PdfDict catalog)
    {
        var esic = PdfValue.Dict(new PdfDict([("/BaseVersion", PdfValue.Name("/1.7")), ("/ExtensionLevel", PdfValue.Number("2"))]));
        return catalog["/Extensions"] switch
        {
            null or { IsNull: true } => catalog.With("/Extensions", PdfValue.Dict(new PdfDict([("/ESIC", esic)]))),
            { DictValue: { } extensions } when extensions["/ESIC"] is null =>
                catalog.With("/Extensions", PdfValue.Dict(extensions.With("/ESIC", esic))),
            _ => catalog,
        };
    }

    // A part of the file that cannot be read counts as absent here; the time budget still ends the work.
    private static PdfValue? TryResolve(PdfStructure document, PdfValue? value)
    {
        try { return document.Resolve(value); }
        catch (CardException error) when (error.Message == PdfSigningFailure.Damaged) { return null; }
    }

    /// <summary>The highest N among fields named "SignatureN", whatever object or object stream holds them.</summary>
    internal static long HighestSignatureIndex(PdfStructure document, IReadOnlyList<PdfValue> fields)
    {
        long highest = 0;
        var visited = new HashSet<long>();
        var pending = new List<PdfValue>(fields);
        for (var steps = 0; pending.Count > 0 && steps < 50_000; steps++)
        {
            var item = pending[^1];
            pending.RemoveAt(pending.Count - 1);
            if (item.RefValue is { } reference && !visited.Add(reference.Number)) continue;
            if (TryResolve(document, item)?.DictValue is not { } field) continue;
            if (TryResolve(document, field["/T"])?.TextValue is { } title)
            {
                var trimmed = title.AsSpan().TrimStart(' ');
                if (trimmed.StartsWith("Signature", StringComparison.Ordinal))
                {
                    var digits = trimmed[9..];
                    var count = 0;
                    while (count < digits.Length && digits[count] is >= '0' and <= '9') count++;
                    if (long.TryParse(digits[..count], NumberStyles.None, CultureInfo.InvariantCulture, out var index)) highest = Math.Max(highest, index);
                }
            }
            if (TryResolve(document, field["/Kids"])?.ArrayValue is { } kids) pending.AddRange(kids);
        }
        // No number is left after the largest one.
        if (highest == long.MaxValue) throw PdfStructure.Damaged();
        return highest;
    }

    /// <summary>The first leaf of the page tree.</summary>
    internal static (long Number, long Generation)? FirstPage(PdfStructure document, PdfDict catalog)
    {
        var node = catalog["/Pages"];
        for (var level = 0; level < 64; level++)
        {
            if (node?.RefValue is not { } reference || TryResolve(document, node)?.DictValue is not { } dict) return null;
            if (TryResolve(document, dict["/Kids"])?.ArrayValue is not { } kids) return reference;
            node = kids.Count > 0 ? kids[0] : null;
        }
        return null;
    }

    internal byte[] BuildCms(byte[] contentDigest, byte[] certificateDer, Func<byte[], byte[]> signer, DateTimeOffset? signingDate = null)
    {
        var (issuer, serial) = SigningAsn.IssuerSerial(certificateDer);
        var attrs = SignedAttributes(contentDigest, certificateDer, signingDate);
        var signature = signer(DigestInfo.Sha256(attrs));
        using var certificate = SigningAsn.Certificate(certificateDer);
        using var rsa = certificate.GetRSAPublicKey();
        if (rsa is null || !rsa.VerifyData(attrs, signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))
            throw Format("The card signature does not match the signing certificate");
        Progress?.Invoke(SigningStep.Timestamping);
        var token = Trust.GetTimestampToken(SHA256.HashData(signature));
        var info = SigningAsn.Sequence(SigningAsn.Integer(1), SigningAsn.Sequence(issuer, serial),
            SigningAsn.Algorithm(SigningAsn.Sha256Oid), SigningAsn.Retag(attrs, 0xa0),
            SigningAsn.Algorithm("1.2.840.113549.1.1.1"), SigningAsn.Octet(signature),
            SigningAsn.Retag(SigningAsn.Set(SigningAsn.Attribute(SigningAsn.TimestampOid, token)), 0xa1));
        var certificates = SigningAsn.Retag(SigningAsn.Set(
            [certificateDer, .. ChainCertificates.All]), 0xa0);
        return SigningAsn.Sequence(SigningAsn.Oid(SigningAsn.SignedDataOid),
            SigningAsn.Context(0, SigningAsn.Sequence(SigningAsn.Integer(1),
                SigningAsn.Set(SigningAsn.Algorithm(SigningAsn.Sha256Oid)), SigningAsn.Sequence(SigningAsn.Oid(SigningAsn.DataOid)),
                certificates, SigningAsn.Set(info))));
    }

    private static byte[] SignedAttributes(byte[] contentDigest, byte[] certificateDer, DateTimeOffset? signingDate) =>
        SigningAsn.Set(
            SigningAsn.Attribute("1.2.840.113549.1.9.3", SigningAsn.Oid(SigningAsn.DataOid)),
            SigningAsn.Attribute("1.2.840.113549.1.9.5", SigningAsn.Encode(w => w.WriteUtcTime(signingDate ?? DateTimeOffset.UtcNow))),
            SigningAsn.Attribute("1.2.840.113549.1.9.4", SigningAsn.Octet(contentDigest)),
            SigningAsn.Attribute("1.2.840.113549.1.9.16.2.47",
                SigningAsn.Sequence(SigningAsn.Sequence(SigningAsn.Sequence(SigningAsn.Octet(SHA256.HashData(certificateDer)))))));
#if !LEGACY
    /// <summary>
    /// The CMS of a Romanian identity card: the same signed attributes (the certificate's hash in them stays
    /// SHA-256, as ESSCertIDv2 has it by default), SHA-384 and ecdsa-with-SHA384. No timestamp: the service this
    /// app knows is the Moldovan authority's, which validators of a Romanian signature do not trust, so nothing
    /// about the signature is sent anywhere and its time is this computer's. It carries the two CEI authorities
    /// when they issued the signer, and never the Moldovan chain.
    /// </summary>
    /// <param name="timestamp">A token for the signature value, as another program may add one; null = none.</param>
    internal byte[] BuildRomanianCms(byte[] contentDigest, byte[] certificateDer,
                                     Func<byte[], byte[]> signer, DateTimeOffset? signingDate = null,
                                     Func<byte[], byte[]>? timestamp = null)
    {
        if (contentDigest.Length != 48 || !RomanianCEIProfile.Issued(certificateDer))
            throw Format("A Romanian identity card signs a SHA-384 digest with a P-384 key");
        var (issuer, serial) = SigningAsn.IssuerSerial(certificateDer);
        var attrs = SignedAttributes(contentDigest, certificateDer, signingDate);
        var digest = SHA384.HashData(attrs);
        var signature = signer(digest);
        using var certificate = SigningAsn.Certificate(certificateDer);
        using var key = certificate.GetECDsaPublicKey();
        if (key is null || !key.VerifyHash(digest, signature, DSASignatureFormat.Rfc3279DerSequence))
            throw Format("The card signature does not match the signing certificate");
        var algorithm = SigningAsn.Sequence(SigningAsn.Oid("2.16.840.1.101.3.4.2.2"));
        byte[][] signed =
        [
            SigningAsn.Integer(1), SigningAsn.Sequence(issuer, serial), algorithm, SigningAsn.Retag(attrs, 0xa0),
            SigningAsn.Sequence(SigningAsn.Oid(RomanianTrust.EcdsaSha384Oid)), SigningAsn.Octet(signature),
        ];
        // Without a token there are no unsigned attributes at all, and the progress has no timestamp step.
        var info = SigningAsn.Sequence(timestamp is null ? signed :
            [.. signed, SigningAsn.Retag(SigningAsn.Set(SigningAsn.Attribute(SigningAsn.TimestampOid, timestamp(signature))), 0xa1)]);
        var certificates = SigningAsn.Retag(SigningAsn.Set([certificateDer, .. RomanianTrust.IssuersOf(certificateDer)]), 0xa0);
        return SigningAsn.Sequence(SigningAsn.Oid(SigningAsn.SignedDataOid),
            SigningAsn.Context(0, SigningAsn.Sequence(SigningAsn.Integer(1),
                SigningAsn.Set(algorithm), SigningAsn.Sequence(SigningAsn.Oid(SigningAsn.DataOid)),
                certificates, SigningAsn.Set(info))));
    }
#endif

    private static CardException Format(string message) => new(CardErrorKind.Format, message);
}
