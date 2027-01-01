using System.Formats.Asn1;
using System.Globalization;
using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;

namespace MoldSign.Core;

/// <summary>Overall verdict shown by the VerdictBadge (docs/10 §3).</summary>
public enum Verdict
{
    Valid,
    Invalid,
    /// <summary>"Nu poate fi confirmată": integrity OK but chain/time could not be established.</summary>
    Indeterminate,
}

/// <summary>One signature's report; mirrors Swift <c>Validator.Report</c>.</summary>
public sealed record VerificationReport
{
    /// <summary>"PAdES" or "XAdES".</summary>
    public required string Kind { get; init; }
    /// <summary>Signature field name or Signature Id.</summary>
    public required string Name { get; init; }
    public required string Signer { get; init; }
    public bool ContentIntact { get; init; }
    /// <summary>Unresolved detached XAdES file names. The caller decides which local files to supply.</summary>
    public IReadOnlyList<string> MissingDetachedReferences { get; init; } = [];
    public bool SignatureValid { get; init; }
#if LEGACY
    /// <summary>A resource limit stopped verification. The missing checks do not prove tampering.</summary>
    public bool VerificationIncomplete { get; init; }
#endif
    public bool ChainTrusted { get; init; }
    public string SigningTime { get; init; } = "";
    public string? TimestampTime { get; init; }
    /// <summary>"PAdES-B-T", "XAdES-C"…</summary>
    public string Level { get; init; } = "";
    /// <summary>Null when absent; only the RFC3161 message imprint is checked offline.</summary>
    public bool? TimestampImprintValid { get; init; }
    /// <summary>False: TSA signature/path validation is not implemented by this offline validator.</summary>
    public bool TimestampSignatureValidated { get; init; }
    /// <summary>False: embedded/referenced CRL and OCSP evidence is not authenticated offline.</summary>
    public bool RevocationValidated { get; init; }
    public string? SignerIDNP => CertificateDetails.TryGetValue("Subject · Personal identifier", out var value) &&
        value.Length == 13 && value.All(c => c >= '0' && c <= '9') ? value : null;
    internal string? CertificateSha256 => CertificateDetails.TryGetValue("SHA-256 fingerprint", out var value) ? value : null;
    public string Notes { get; init; } = "";
    public IReadOnlyDictionary<string, string> CertificateDetails { get; init; } = new Dictionary<string, string>();
    // Machine-readable validity for PDF reports. The display dictionary uses local time and omits seconds.
    public DateTimeOffset? CertificateNotBefore { get; init; }
    public DateTimeOffset? CertificateNotAfter { get; init; }

    public Verdict Verdict => !(ContentIntact && SignatureValid) || TimestampImprintValid == false
        ? Verdict.Invalid
        : ChainTrusted ? Verdict.Valid : Verdict.Indeterminate;
}

/// <summary>Offline validator (docs/05-offline-validation.md). Port target: <c>Validation.swift</c>.</summary>
public static class Validator
{
    public static Verdict? OverallVerdict(IReadOnlyList<VerificationReport> reports)
    {
        if (reports.Count == 0) return null;
        if (reports.Any(report => report.Verdict == Verdict.Invalid)) return Verdict.Invalid;
        return reports.All(report => report.Verdict == Verdict.Valid) ? Verdict.Valid : Verdict.Indeterminate;
    }

    /// <summary>Every signature in a PDF (ByteRange, CMS, RSA, manual chain to mdtrustca).</summary>
    public static IReadOnlyList<VerificationReport> ValidatePdf(byte[] pdf)
    {
        ArgumentNullException.ThrowIfNull(pdf);
        try
        {
            using var processing = DocumentRegex.BeginProcessing();
            return ValidatePdfCore(pdf);
        }
        catch (Exception error) when (IsFormatFailure(error))
        { return [Failed("PAdES", "", error)]; }
    }

#if LEGACY
    // A delimiter in a string, a name, a comment or an image is data. Only
    // recognize standalone keywords, and keep the original offsets for Contents.
    private static (int End, int Next) PdfObjectEnd(byte[] pdf, int start, System.Diagnostics.Stopwatch watch)
    {
        var parser = new PdfParser(pdf, start);
        var checkAt = start;
        while (parser.Position < pdf.Length)
        {
            parser.SkipSpace();
            var at = parser.Position;
            if (at >= pdf.Length) break;
            if (at >= checkAt)
            {
                DocumentRegex.CheckMatchBudget(0, watch);
                checkAt = at + 65536;
            }
            var c = pdf[at];
            if (c == (byte)'<' && at + 1 < pdf.Length && pdf[at + 1] == (byte)'<')
            {
                parser.Position += 2;
                continue;
            }
            if (c is (byte)'(' or (byte)'<')
            {
                // PdfParser handles nested parentheses and escaped characters.
                if (parser.Value() is null) throw new FormatException("Invalid PDF string");
                continue;
            }
            if (c == (byte)'/') parser.Position++;
            else if (PdfParser.IsDelimiter(c))
            {
                parser.Position++;
                continue;
            }
            while (parser.Position < pdf.Length && !PdfParser.IsSpace(pdf[parser.Position]) &&
                !PdfParser.IsDelimiter(pdf[parser.Position])) parser.Position++;
            var token = pdf.AsSpan(at, parser.Position - at);
            if (token.SequenceEqual("endobj"u8)) return (at, parser.Position);
            if (token.SequenceEqual("obj"u8) && PdfStructure.ObjectHeader(pdf, at, verification: true) is not null)
                throw new FormatException("Unterminated PDF object");
            if (!token.SequenceEqual("stream"u8)) continue;

            // Do not let a forged /Length jump over a previous signed revision.
            // Look for the first endstream paired with endobj. Indirect lengths
            // and damaged length entries otherwise still allow normal scanning.
            var data = parser.Position;
            if (data < pdf.Length && pdf[data] == 13) data++;
            if (data < pdf.Length && pdf[data] == 10) data++;
            if (data == parser.Position) throw new FormatException("Invalid PDF stream header");
            var stop = data;
            while (true)
            {
                stop = PdfStructure.Find("endstream"u8, pdf, stop, pdf.Length);
                if (stop < 0) throw new FormatException("Unterminated PDF stream");
                DocumentRegex.CheckMatchBudget(0, watch);
                parser.Position = stop;
                if (parser.Take("endstream"u8))
                {
                    parser.SkipSpace();
                    if (parser.Take("endobj"u8)) break;
                    stop = parser.Position;
                }
                else stop += 9;
            }
            // Before discarding apparent signatures as stream data, require an
            // independently matching direct length on this exact dictionary.
            if (PdfStructure.Find("/ByteRange"u8, pdf, data, stop) >= 0)
            {
                // Never materialize an arbitrarily large dictionary to resolve
                // ambiguity. This cap applies only to the additional dictionary parse.
                if (at - start > 65536) throw new FormatException("Ambiguous PDF signature in stream");
                var header = new PdfParser(pdf.AsSpan(start, at - start).ToArray());
                var length = header.Value()?.DictValue?["/Length"]?.IntValue;
                header.SkipSpace();
                if (header.Position != at - start || length is not { } size || size < 0 || size > stop - data)
                    throw new FormatException("Ambiguous PDF signature in stream");
                var tail = new PdfParser(pdf, data + (int)size);
                if (!tail.Take("endstream"u8) || tail.Position != stop + 9)
                    throw new FormatException("Ambiguous PDF signature in stream");
            }
            return (at, parser.Position);
        }
        throw new FormatException("Unterminated PDF object");
    }

    // Inspect every revision in file order, including damaged and superseded objects.
    // Following only the newest xref could hide a signature. Walking obj/endobj on
    // bytes avoids running the CLR 4 regex interpreter over binary image data.
    private static List<((int Number, int Generation) Reference, int Start, int End)> PdfSignatures(
        byte[] pdf, Dictionary<(int Number, int Generation), string> fields)
    {
        var watch = System.Diagnostics.Stopwatch.StartNew();
        var objects = new List<(int Offset, int NumberLength, int GenerationStart, int GenerationLength, int Start, int End)>();
        var cursor = 0;
        while (PdfStructure.Find("obj"u8, pdf, cursor, pdf.Length) is var at and >= 0)
        {
            cursor = at + 3;
            DocumentRegex.CheckMatchBudget(objects.Count, watch);
            if (PdfStructure.ObjectHeader(pdf, at, verification: true) is not { } header) continue;
            var (end, next) = PdfObjectEnd(pdf, cursor, watch);
            objects.Add((header.Offset, header.NumberLength, header.GenerationStart, header.GenerationLength, cursor, end));
            cursor = next;
        }
        DocumentRegex.CheckMatchBudget(objects.Count, watch);
        var signatures = new List<((int, int), int, int)>();
        foreach (var obj in objects)
        {
            DocumentRegex.CheckBudget();
            if (PdfStructure.Find("/ByteRange"u8, pdf, obj.Start, obj.End) >= 0)
            {
                var body = Encoding.Latin1.GetString(pdf, obj.Start, obj.End - obj.Start);
                if (DocumentRegex.IsMatch(body, @"/ByteRange\b"))
                {
                    var number = int.Parse(Encoding.Latin1.GetString(pdf, obj.Offset, obj.NumberLength), CultureInfo.InvariantCulture);
                    var generation = int.Parse(Encoding.Latin1.GetString(pdf, obj.GenerationStart, obj.GenerationLength), CultureInfo.InvariantCulture);
                    signatures.Add(((number, generation), obj.Start, obj.End));
                }
            }
            // A field name is display metadata. Restrict this optional lookup to
            // the dictionary, never the potentially large data stream following it.
            if (PdfStructure.Find("/V"u8, pdf, obj.Start, obj.End) < 0 ||
                PdfStructure.Find("/T"u8, pdf, obj.Start, obj.End) < 0) continue;
            var dictionary = Encoding.Latin1.GetString(pdf, obj.Start, obj.End - obj.Start);
            var name = DocumentRegex.Match(dictionary, @"/T\s*\(([^)]*)\)");
            var value = DocumentRegex.Match(dictionary, @"/V\s+(\d+)\s+(\d+)\s+R\b");
            if (name.Success && value.Success)
                fields[(int.Parse(value.Groups[1].Value, CultureInfo.InvariantCulture),
                    int.Parse(value.Groups[2].Value, CultureInfo.InvariantCulture))] = name.Groups[1].Value;
        }
        return signatures;
    }
#endif

    private static List<VerificationReport> ValidatePdfCore(byte[] pdf)
    {
        ArgumentNullException.ThrowIfNull(pdf);
        DocumentRegex.CheckLength(pdf.Length);
        // Bytes before the header are allowed, as viewers and the signer allow them; /ByteRange counts from the first byte.
        if (PdfStructure.Find("%PDF-"u8, pdf, 0, Math.Min(pdf.Length, 1024)) < 0) return [Failed("PAdES", "", "Not a PDF")];
#if LEGACY
        var fields = new Dictionary<(int Number, int Generation), string>();
        var signatures = PdfSignatures(pdf, fields);
#else
        var fields = new Dictionary<int, string>();
        var text = Encoding.Latin1.GetString(pdf);
        var objects = DocumentRegex.Matches(text, @"(?<!\d)(\d+)\s+0\s+obj\b(?<body>.*?)endobj", RegexOptions.Singleline);
        foreach (Match obj in objects)
        {
            var body = obj.Groups["body"].Value;
            var name = DocumentRegex.Match(body, @"/T\s*\(([^)]*)\)");
            var value = DocumentRegex.Match(body, @"/V\s+(\d+)\s+0\s+R\b");
            if (name.Success && value.Success) fields[int.Parse(value.Groups[1].Value, CultureInfo.InvariantCulture)] = name.Groups[1].Value;
        }
        var signatures = objects.Cast<Match>().Where(obj => DocumentRegex.IsMatch(obj.Groups["body"].Value, @"/ByteRange\b")).ToList();
#endif
        var reports = new List<VerificationReport>();
        foreach (var obj in signatures)
        {
            // Exit the entire parse once its budget is spent, rather than producing
            // one more failure report for every remaining attacker-supplied object.
            DocumentRegex.CheckLength(pdf.Length);
#if LEGACY
            var number = obj.Reference;
            var bodyStart = obj.Start;
            var body = Encoding.Latin1.GetString(pdf, obj.Start, obj.End - obj.Start);
#else
            var number = int.Parse(obj.Groups[1].Value, CultureInfo.InvariantCulture);
            var bodyStart = obj.Groups["body"].Index;
            var body = obj.Groups["body"].Value;
#endif
            var name = fields.GetValueOrDefault(number, $"Signature{reports.Count + 1}");
            try
            {
                var range = DocumentRegex.Match(body, @"/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]");
                var contents = DocumentRegex.Match(body, @"/Contents\s*<([0-9a-fA-F\s]+)>");
                if (!range.Success || !contents.Success) throw new FormatException("Invalid PDF signature dictionary");
                var values = Enumerable.Range(1, 4).Select(i => long.Parse(range.Groups[i].Value, CultureInfo.InvariantCulture)).ToArray();
                var a = values[1];
                var b = values[2];
                var end = checked(b + values[3]);
                var hexOpen = bodyStart + contents.Index + contents.Value.IndexOf('<');
                var hexClose = bodyStart + contents.Index + contents.Length;
                if (values[0] != 0 || a != hexOpen || b != hexClose || a <= 0 || b <= a || end > pdf.Length || end < b)
                    throw new FormatException("PDF ByteRange does not exactly exclude Contents");
                var content = new byte[checked((int)(a + values[3]))];
                pdf.AsSpan(0, (int)a).CopyTo(content);
                pdf.AsSpan((int)b, (int)values[3]).CopyTo(content.AsSpan((int)a));
                var padded = Convert.FromHexString(DocumentRegex.Replace(contents.Groups[1].Value, @"\s", ""));
                AsnDecoder.ReadEncodedValue(padded, AsnEncodingRules.BER, out _, out _, out var length);
                if (padded.AsSpan(length).ContainsAnyExcept((byte)0)) throw new FormatException("Nonzero CMS padding");
                var cms = new SignedCms(new ContentInfo(content), detached: true);
                var encoded = padded.AsSpan(0, length).ToArray();
                cms.Decode(encoded);
                var signedData = SigningAsn.Read(encoded).Children()[1].Children()[0].Children();
                var infos = signedData[^1].Children();
                if (cms.SignerInfos.Count == 0 || infos.Count != cms.SignerInfos.Count) throw new FormatException("Missing CMS signer");
                for (var i = 0; i < cms.SignerInfos.Count; i++)
                {
                    var signer = cms.SignerInfos[i];
                    var certificate = signer.Certificate ?? throw new FormatException("Missing CMS signer certificate");
                    var info = infos[i].Children();
                    if (info.Count < 6 || info[3].Tag != 0xa0) throw new FormatException("Missing CMS signed attributes");
                    var digestOid = info[2].Children()[0].ObjectIdentifier();
                    var hashName = HashName(digestOid);
                    var attrs = Attributes(info[3]);
                    var intact = attrs.TryGetValue("1.2.840.113549.1.9.4", out var messageDigest) &&
                        messageDigest.Tag == 4 && CryptographicOperations.FixedTimeEquals(messageDigest.Value, Hash(content, hashName));
                    intact &= attrs.TryGetValue("1.2.840.113549.1.9.3", out var type) &&
                        type.ObjectIdentifier() == SigningAsn.DataOid;
                    if (attrs.TryGetValue("1.2.840.113549.1.9.16.2.47", out var ess))
                    {
                        var essCert = ess.Children()[0].Children()[0].Children();
                        var essHashAlgorithm = essCert[0].Tag == 0x30
                            ? HashName(essCert[0].Children()[0].ObjectIdentifier()) : HashAlgorithmName.SHA256;
                        var essHash = essCert[essCert[0].Tag == 0x30 ? 1 : 0];
                        intact &= CryptographicOperations.FixedTimeEquals(essHash.Value, Hash(certificate.RawData, essHashAlgorithm));
                    }
                    using var rsa = certificate.GetRSAPublicKey();
                    var signatureAlgorithm = info[4].Children()[0].ObjectIdentifier();
                    var signatureAlgorithmMatches = signatureAlgorithm == "1.2.840.113549.1.1.1" ||
                        (signatureAlgorithm == "1.2.840.113549.1.1.11" && hashName == HashAlgorithmName.SHA256) ||
                        (signatureAlgorithm == "1.2.840.113549.1.1.12" && hashName == HashAlgorithmName.SHA384) ||
                        (signatureAlgorithm == "1.2.840.113549.1.1.13" && hashName == HashAlgorithmName.SHA512) ||
                        (signatureAlgorithm == "1.2.840.113549.1.1.5" && hashName == HashAlgorithmName.SHA1);
                    var valid = rsa is not null &&
                        signatureAlgorithmMatches &&
                        rsa.VerifyData(SigningAsn.Retag(info[3].Encoded, 0x31), info[5].Value, hashName, RSASignaturePadding.Pkcs1);
                    var trusted = Trusted(certificate, cms.Certificates);
#if !LEGACY
                    if (signatureAlgorithm == RomanianTrust.EcdsaSha384Oid && hashName == HashAlgorithmName.SHA384)
                    {
                        using var key = certificate.GetECDsaPublicKey();
                        valid = key is not null && RomanianCEIProfile.Issued(certificate) &&
                            key.VerifyData(SigningAsn.Retag(info[3].Encoded, 0x31), info[5].Value,
                                HashAlgorithmName.SHA384, DSASignatureFormat.Rfc3279DerSequence);
                        // A Romanian signer is the CEI authorities' only: the two bundled ones, never a certificate
                        // the document brings and never the Moldovan chain.
                        trusted = RomanianTrust.IsTrusted(certificate.RawData);
                    }
#endif
                    string? timestampTime = null;
                    bool? timestampValid = null;
                    if (info.Count > 6 && info[6].Tag == 0xa1)
                    {
                        var unsigned = Attributes(info[6]);
                        if (unsigned.TryGetValue(SigningAsn.TimestampOid, out var token))
                            timestampValid = CheckTimestamp(token.Encoded, info[5].Value, out timestampTime);
                    }
                    // Earlier signed revisions may be followed by another signature. The newest must cover the file.
#if LEGACY
                    if (obj == signatures[^1] && end != pdf.Length) intact = false;
#else
                    if (obj == signatures[^1] && text[(int)end..].Any(c => !char.IsWhiteSpace(c))) intact = false;
#endif
                    reports.Add(new VerificationReport
                    {
                        Kind = "PAdES", Name = name, Signer = certificate.GetNameInfo(X509NameType.SimpleName, false), CertificateDetails = DescribeCertificate(certificate),
                        CertificateNotBefore = certificate.NotBefore.ToUniversalTime(), CertificateNotAfter = certificate.NotAfter.ToUniversalTime(),
                        ContentIntact = intact, SignatureValid = valid, ChainTrusted = trusted,
                        SigningTime = attrs.TryGetValue("1.2.840.113549.1.9.5", out var signingTime) ? signingTime.Time().ToString("O", CultureInfo.InvariantCulture) : "",
                        TimestampTime = timestampTime, TimestampImprintValid = timestampValid,
                        Level = timestampValid.HasValue ? "PAdES-B-T" : "PAdES-B-B", Notes = OfflineLimits,
                    });
                }
            }
            catch (Exception e) when (IsFormatFailure(e))
            {
                reports.Add(Failed("PAdES", name, e));
            }
        }
        return reports;
    }

    /// <summary>XAdES signature with its referenced files (basename → bytes) for detached references.</summary>
    public static IReadOnlyList<VerificationReport> ValidateXades(byte[] xml, IReadOnlyDictionary<string, byte[]> referencedFiles)
    {
        ArgumentNullException.ThrowIfNull(referencedFiles);
        XmlDocument document;
        try { document = XadesXml.Parse(xml); }
        catch (Exception e) when (IsFormatFailure(e)) { return [Failed("XAdES", "", e)]; }
        var reports = new List<VerificationReport>();
        var signatures = document.GetElementsByTagName("Signature", XadesXml.Ds).OfType<XmlElement>().ToArray();
        // Never resolve arbitrary URLs or ambiguous IDs. Only caller-supplied bytes may satisfy detached references.
        var ids = new Dictionary<string, XmlElement>(StringComparer.Ordinal);
        var duplicateId = false;
        foreach (var element in document.GetElementsByTagName("*").OfType<XmlElement>())
            foreach (var attribute in element.Attributes.OfType<XmlAttribute>().Where(a =>
                a.LocalName is "Id" or "ID" or "id"))
                if (!ids.TryAdd(attribute.Value, element)) duplicateId = true;
        foreach (var signature in signatures)
        {
            var name = signature.GetAttribute("Id");
            try
            {
                if (duplicateId) throw new FormatException("Duplicate XML ID");
                var info = XadesXml.Child(signature, "SignedInfo");
                var value = XadesXml.Child(signature, "SignatureValue");
                var certificateElement = XadesXml.Child(XadesXml.Child(XadesXml.Child(signature, "KeyInfo"), "X509Data"), "X509Certificate");
                using var cert = SigningAsn.Certificate(Convert.FromBase64String(certificateElement.InnerText));
                var canonicalization = XadesXml.Child(info, "CanonicalizationMethod").GetAttribute("Algorithm");
                if (canonicalization != XadesXml.C14n && canonicalization != XadesXml.C14n + "#WithComments")
                    throw new FormatException("Unsupported SignedInfo canonicalization");
                var signatureAlgorithm = XadesXml.Child(info, "SignatureMethod").GetAttribute("Algorithm");
                var signatureHash = signatureAlgorithm switch
                {
                    XadesXml.RsaSha256 => HashAlgorithmName.SHA256, XadesXml.RsaSha1 => HashAlgorithmName.SHA1,
#if !LEGACY
                    XadesXml.EcdsaSha384 => HashAlgorithmName.SHA384,
#endif
                    _ => throw new FormatException("Unsupported XML signature algorithm"),
                };
                var intact = true;
                var missing = new List<string>();
                var references = XadesXml.Children(info, "Reference").ToArray();
                var propertyReferenceCount = 0;
                var dataReferenceCount = 0;
                XmlElement? signedProperties = null;
                foreach (var reference in references)
                {
                    var uri = reference.GetAttribute("URI");
                    byte[] data;
                    if (uri.StartsWith('#'))
                    {
                        if (!ids.TryGetValue(uri[1..], out var target) || !IsDescendant(target, signature))
                            throw new FormatException("Missing or external XML reference target");
                        var comments = false;
                        var transforms = XadesXml.Children(reference, "Transforms").ToArray();
                        if (transforms.Length > 1) throw new FormatException("Ambiguous reference transforms");
                        if (transforms.Length == 1)
                        {
                            var list = XadesXml.Children(transforms[0], "Transform").ToArray();
                            if (list.Length != 1 || (list[0].GetAttribute("Algorithm") != XadesXml.C14n &&
                                list[0].GetAttribute("Algorithm") != XadesXml.C14n + "#WithComments"))
                                throw new FormatException("Unsupported XML reference transform");
                            comments = list[0].GetAttribute("Algorithm").EndsWith("#WithComments", StringComparison.Ordinal);
                        }
                        data = XadesXml.Canonical(target, comments);
                        if (reference.GetAttribute("Type") == "http://uri.etsi.org/01903#SignedProperties")
                        {
                            if (target.LocalName != "SignedProperties" || target.NamespaceURI != XadesXml.Xades)
                                throw new FormatException("Invalid SignedProperties target");
                            signedProperties = target;
                            propertyReferenceCount++;
                        }
                        else dataReferenceCount++;
                    }
                    else
                    {
                        if (XadesXml.Children(reference, "Transforms").Any())
                            throw new FormatException("Detached transforms are not supported");
                        if (!uri.StartsWith("file:/", StringComparison.Ordinal)) throw new FormatException("Unsupported detached URI");
                        var path = Uri.UnescapeDataString(uri["file:/".Length..]).Replace('\\', '/');
                        var basename = path[(path.LastIndexOf('/') + 1)..];
                        if (!referencedFiles.TryGetValue(basename, out var bytes))
                        {
                            missing.Add(basename);
                            intact = false;
                            dataReferenceCount++;
                            continue;
                        }
                        data = bytes;
                        dataReferenceCount++;
                    }
                    var digest = XadesXml.Child(reference, "DigestMethod").GetAttribute("Algorithm");
                    intact &= CryptographicOperations.FixedTimeEquals(XadesXml.Hash(data, digest),
                        Convert.FromBase64String(XadesXml.Child(reference, "DigestValue").InnerText));
                }
                if (propertyReferenceCount != 1 || dataReferenceCount == 0 || signedProperties is null)
                    throw new FormatException("XAdES requires signed properties and document references");
                var qualifying = signedProperties.ParentNode as XmlElement;
                if (qualifying is null || qualifying.LocalName != "QualifyingProperties" ||
                    qualifying.NamespaceURI != XadesXml.Xades || qualifying.GetAttribute("Target") != "#" + name)
                    throw new FormatException("SignedProperties is not bound to this signature");
                var signedSignature = XadesXml.Child(signedProperties, "SignedSignatureProperties", XadesXml.Xades);
                var signingCertificate = XadesXml.Child(XadesXml.Child(signedSignature, "SigningCertificate", XadesXml.Xades), "Cert", XadesXml.Xades);
                var certificateDigest = XadesXml.Child(signingCertificate, "CertDigest", XadesXml.Xades);
                intact &= CryptographicOperations.FixedTimeEquals(
                    XadesXml.Hash(cert.RawData, XadesXml.Child(certificateDigest, "DigestMethod").GetAttribute("Algorithm")),
                    Convert.FromBase64String(XadesXml.Child(certificateDigest, "DigestValue").InnerText));
                var signedInfoBytes = XadesXml.Canonical(info, canonicalization.EndsWith("#WithComments", StringComparison.Ordinal));
                var signatureBytes = Convert.FromBase64String(value.InnerText);
                bool valid, trusted;
#if !LEGACY
                if (signatureAlgorithm == XadesXml.EcdsaSha384)
                {
                    // The Romanian identity card: r and s side by side, 48 bytes each, under a P-384 key. Its
                    // signer is trusted from the two bundled CEI authorities only.
                    using var key = cert.GetECDsaPublicKey();
                    valid = signatureBytes.Length == 96 && key is not null && RomanianCEIProfile.Issued(cert) &&
                        key.VerifyData(signedInfoBytes, signatureBytes, HashAlgorithmName.SHA384, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
                    trusted = RomanianTrust.IsTrusted(cert.RawData);
                }
                else
#endif
                {
                    using var rsa = cert.GetRSAPublicKey();
                    valid = rsa is not null && rsa.VerifyData(signedInfoBytes, signatureBytes, signatureHash, RSASignaturePadding.Pkcs1);
                    trusted = Trusted(cert, new X509Certificate2Collection());
                }
                var unsigned = qualifying.GetElementsByTagName("UnsignedSignatureProperties", XadesXml.Xades).OfType<XmlElement>().SingleOrDefault();
                var timestamps = unsigned?.GetElementsByTagName("SignatureTimeStamp", XadesXml.Xades).OfType<XmlElement>().ToArray() ?? [];
                bool? timestampValid = null;
                string? timestampTime = null;
                foreach (var timestamp in timestamps)
                {
                    var cm = XadesXml.Children(timestamp, "CanonicalizationMethod").SingleOrDefault()?.GetAttribute("Algorithm") ?? XadesXml.C14n;
                    if (cm != XadesXml.C14n && cm != XadesXml.C14n + "#WithComments")
                        throw new FormatException("Unsupported timestamp canonicalization");
                    var token = Convert.FromBase64String(XadesXml.Child(timestamp, "EncapsulatedTimeStamp", XadesXml.Xades).InnerText);
                    var matches = CheckTimestamp(token, XadesXml.Canonical(value, cm.EndsWith("#WithComments", StringComparison.Ordinal)), out var time);
                    timestampValid = (timestampValid ?? true) && matches;
                    timestampTime ??= time;
                }
                var complete = unsigned is not null &&
                    unsigned.GetElementsByTagName("CompleteRevocationRefs", XadesXml.Xades).Count > 0 &&
                    unsigned.GetElementsByTagName("CompleteCertificateRefs", XadesXml.Xades).Count > 0;
                reports.Add(new VerificationReport
                {
                    Kind = "XAdES", Name = name, Signer = cert.GetNameInfo(X509NameType.SimpleName, false), CertificateDetails = DescribeCertificate(cert),
                    MissingDetachedReferences = missing,
                    ContentIntact = intact, SignatureValid = valid, ChainTrusted = trusted,
                    SigningTime = XadesXml.Child(signedSignature, "SigningTime", XadesXml.Xades).InnerText,
                    TimestampTime = timestampTime, TimestampImprintValid = timestampValid,
                    Level = complete && timestamps.Length > 0 ? "XAdES-C" : timestamps.Length > 0 ? "XAdES-T" : "XAdES-BES",
                    Notes = OfflineLimits,
                });
            }
            catch (Exception e) when (IsFormatFailure(e)) { reports.Add(Failed("XAdES", name, e)); }
        }
        return reports;
    }

    private const string OfflineLimits = "Offline integrity/RSA and current-time pinned CA path only. " +
        "Timestamp imprint checked when present; TSA signature/path and revocation evidence are not validated.";

    /// <summary>The names and fingerprint of one certificate, read as those of a signer are. It is no verdict.</summary>
    internal static VerificationReport Describe(byte[] certificate)
    {
        using var cert = SigningAsn.Certificate(certificate);
        return new() { Kind = "", Name = "", Signer = "", CertificateDetails = DescribeCertificate(cert) };
    }

    private static Dictionary<string, string> DescribeCertificate(X509Certificate2 cert)
    {
        using var key = cert.GetRSAPublicKey();
        var result = new Dictionary<string, string> {
            ["Serial number"] = cert.SerialNumber,
            ["Valid from"] = cert.NotBefore.ToString("f"), ["Valid until"] = cert.NotAfter.ToString("f"),
            ["SHA-256 fingerprint"] = Convert.ToHexString(SHA256.HashData(cert.RawData)),
            ["Public key"] = key is null ? cert.PublicKey.Oid.FriendlyName ?? cert.PublicKey.Oid.Value ?? "" : $"RSA {key.KeySize} bits",
            ["Certificate signature algorithm"] = cert.SignatureAlgorithm.FriendlyName ?? cert.SignatureAlgorithm.Value ?? ""
        };
        var labels = new Dictionary<string, string> { ["2.5.4.3"] = "Name", ["2.5.4.5"] = "Personal identifier",
            ["2.5.4.6"] = "Country", ["2.5.4.7"] = "City", ["2.5.4.8"] = "Region", ["2.5.4.10"] = "Organization",
            ["2.5.4.11"] = "Department", ["2.5.4.20"] = "Telephone", ["2.5.4.97"] = "Organization identifier" };
        foreach (var (group, name) in new[] { ("Subject", cert.SubjectName), ("Issuer", cert.IssuerName) })
        {
            var sequence = new AsnReader(name.RawData, AsnEncodingRules.DER).ReadSequence();
            while (sequence.HasData)
            {
                var set = sequence.ReadSetOf();
                while (set.HasData)
                {
                    var attribute = set.ReadSequence();
                    var oid = attribute.ReadObjectIdentifier();
                    var tag = attribute.PeekTag();
                    string value;
                    try { value = attribute.ReadCharacterString((UniversalTagNumber)tag.TagValue); }
                    catch (AsnContentException) { value = "#" + Convert.ToHexString(attribute.ReadEncodedValue().Span); }
                    var attributeKey = group + " · " + (labels.TryGetValue(oid, out var label) ? label : oid);
                    result[attributeKey] = result.TryGetValue(attributeKey, out var previous) ? previous + "; " + value : value;
                }
            }
        }
        foreach (var extension in cert.Extensions)
            result[extension.Oid?.FriendlyName ?? extension.Oid?.Value ?? "Extension"] = extension.Format(true);
        return result;
    }

    private static bool Trusted(X509Certificate2 leaf, X509Certificate2Collection certificates)
    {
#if LEGACY
        // Framework's X509Chain cannot restrict roots or disable network downloads.
        // Accept only the embedded MDQSign path, never roots supplied by the document.
        return PinnedPath.Validate(leaf.RawData, ChainCertificates.MdqSign, ChainCertificates.MdTrustCa);
#else
        using var root = SigningAsn.Certificate(ChainCertificates.MdTrustCa);
        using var issuer = SigningAsn.Certificate(ChainCertificates.MdqSign);
        using var chain = new X509Chain();
        chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
        chain.ChainPolicy.CustomTrustStore.Add(root);
        chain.ChainPolicy.ExtraStore.Add(issuer);
        chain.ChainPolicy.ExtraStore.AddRange(certificates);
        chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
        chain.ChainPolicy.DisableCertificateDownloads = true;
        chain.ChainPolicy.VerificationFlags = X509VerificationFlags.NoFlag;
        return chain.Build(leaf);
#endif
    }

    private static Dictionary<string, SigningAsn.Node> Attributes(SigningAsn.Node node)
    {
        var values = new Dictionary<string, SigningAsn.Node>(StringComparer.Ordinal);
        foreach (var attribute in node.Children())
        {
            var fields = attribute.Children();
            if (fields.Count != 2 || fields[1].Tag != 0x31 || fields[1].Children().Count != 1 ||
                !values.TryAdd(fields[0].ObjectIdentifier(), fields[1].Children()[0]))
                throw new FormatException("Ambiguous CMS attribute");
        }
        return values;
    }

    private static bool CheckTimestamp(byte[] token, byte[] data, out string? time)
    {
        try { return TrustServices.TimestampMatchesData(token, data, out time); }
        catch (Exception e) when (IsFormatFailure(e)) { time = null; return false; }
    }
    private static HashAlgorithmName HashName(string oid) => oid switch
    {
        SigningAsn.Sha256Oid => HashAlgorithmName.SHA256, SigningAsn.Sha1Oid => HashAlgorithmName.SHA1,
        "2.16.840.1.101.3.4.2.2" => HashAlgorithmName.SHA384, "2.16.840.1.101.3.4.2.3" => HashAlgorithmName.SHA512,
        _ => throw new FormatException("Unsupported digest algorithm"),
    };
    private static byte[] Hash(byte[] bytes, HashAlgorithmName hash) => hash.Name switch
    {
        "SHA256" => SHA256.HashData(bytes), "SHA1" => SHA1.HashData(bytes),
        "SHA384" => SHA384.HashData(bytes), "SHA512" => SHA512.HashData(bytes),
        _ => throw new FormatException("Unsupported digest algorithm"),
    };
    private static bool IsDescendant(XmlElement child, XmlElement ancestor)
    {
        for (XmlNode? node = child; node is not null; node = node.ParentNode)
            if (node == ancestor) return true;
        return false;
    }
    private static bool IsFormatFailure(Exception e) => e is FormatException or XmlException or CryptographicException
        or ArgumentException or InvalidOperationException or AsnContentException or OverflowException or IndexOutOfRangeException
        || e is CardException { Kind: CardErrorKind.Format };
    private static VerificationReport Failed(string kind, string name, Exception error) =>
        Failed(kind, name, error.Message, DocumentRegex.IsLimit(error));
    private static VerificationReport Failed(string kind, string name, string message, bool incomplete = false) => new()
    {
#if LEGACY
        VerificationIncomplete = incomplete,
#endif
        Kind = kind, Name = name, Signer = "", ContentIntact = false, SignatureValid = false,
        ChainTrusted = false, Notes = message + ". " + OfflineLimits,
    };
}
