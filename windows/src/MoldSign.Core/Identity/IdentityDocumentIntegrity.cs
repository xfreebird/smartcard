using System.Security.Cryptography;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

/// <summary>
/// ICAO Doc 9303-10 §4.6.2 and RFC 5652. Checks the consistency of the supplied chip files with one RSA/SHA-256
/// document signer. The embedded certificate alone cannot establish country trust.
/// </summary>
internal static class IdentityDocumentIntegrity
{
    private static ReadOnlySpan<byte> SignedData => [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02];
    private static ReadOnlySpan<byte> LdsObject => [0x67, 0x81, 0x08, 0x01, 0x01, 0x01]; // 2.23.136.1.1.1
    private static ReadOnlySpan<byte> Sha256Oid => [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01];
    private static ReadOnlySpan<byte> RsaEncryption => [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01];
    private static ReadOnlySpan<byte> Sha256WithRsa => [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B];
    private static ReadOnlySpan<byte> ContentType => [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x03];
    private static ReadOnlySpan<byte> MessageDigest => [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x04];
    private static ReadOnlySpan<byte> SubjectKeyIdentifierOid => [0x55, 0x1D, 0x0E];

    /// <summary>All inputs include their original file tags and lengths. The SOD covers these exact DG bytes.</summary>
    /// <exception cref="IdentityDocumentException">The files do not agree with the document signer's statement.</exception>
    private static ReadOnlySpan<byte> Sha384Oid => [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02];

    public static void Verify(ReadOnlyMemory<byte> sod, ReadOnlyMemory<byte> dg1, ReadOnlyMemory<byte> dg2, byte[]? dg11,
                              byte[]? dg7 = null, bool romanian = false)
    {
        Require(sod.Length <= 65_536);
        var contentInfo = new DerReader(sod).Only(0x77).Only(0x30);
        Require(contentInfo.Read(0x06).Span.SequenceEqual(SignedData));
        var signed = contentInfo.Only(0xA0).Only(0x30);
        Require(signed.Number() == 3);
        var digests = signed.Child(0x31);
        var digest = Algorithm(ref digests);
        var sha384 = romanian && digest.Span.SequenceEqual(Sha384Oid);
        Require(sha384 || digest.Span.SequenceEqual(Sha256Oid));
        digests.Finish();

        var encapsulated = signed.Child(0x30);
        Require(encapsulated.Read(0x06).Span.SequenceEqual(LdsObject));
        var lds = encapsulated.Only(0xA0).OnlyValue(0x04);
        var certificates = signed.Child(0xA0);
        VerifySigner(signed.Only(0x31).Only(0x30), certificates, lds.Span, romanian, sha384);
        var hashes = GroupHashes(lds, romanian);
        CheckGroup(dg1, 0x61, hashes.GetValueOrDefault(1));
        CheckGroup(dg2, 0x75, hashes.GetValueOrDefault(2));
        if (dg7 is not null) CheckGroup(dg7, 0x67, hashes.GetValueOrDefault(7));
        if (romanian && dg7 is null) Require(!hashes.ContainsKey(7));
        if (dg11 is not null) CheckGroup(dg11, 0x6B, hashes.GetValueOrDefault(11));
    }

    private static void Require(bool condition)
    {
        if (!condition) throw new IdentityDocumentException();
    }

    private static byte[] Hash(ReadOnlySpan<byte> data, bool sha384)
    {
        if (!sha384) return SHA256.HashData(data);
#if LEGACY
        throw new IdentityDocumentException();
#else
        return SHA384.HashData(data);
#endif
    }

    private static void CheckGroup(ReadOnlyMemory<byte> group, byte tag, byte[]? hash)
    {
        Require(hash is not null && group.Length <= 4 * 1024 * 1024);
        Require(new DerReader(group).OnlyValue(tag).Length > 0);
        var digest = Hash(group.Span, hash?.Length == 48);
        Require(digest.AsSpan().SequenceEqual(hash));
    }

    /// <summary>An AlgorithmIdentifier's OID; parameters are absent or NULL.</summary>
    private static ReadOnlyMemory<byte> Algorithm(ref DerReader reader)
    {
        var value = reader.Child(0x30);
        var oid = value.Read(0x06);
        if (!value.Done) Require(value.OnlyValue(0x05).IsEmpty);
        return oid;
    }

    private static void VerifySigner(DerReader signer, DerReader certificates, ReadOnlySpan<byte> lds, bool romanian, bool sha384)
    {
        byte[] certificate;
        switch (signer.Number())
        {
            case 1:
                var issuerAndSerial = signer.Read(0x30);
                certificate = MatchingCertificate(certificates, candidate =>
                {
                    var tbs = ToBeSigned(candidate);
                    var serial = tbs.Read(0x02, encoded: true);
                    tbs.Read(0x30); // signature algorithm
                    var issuer = tbs.Read(0x30, encoded: true);
                    return issuerAndSerial.Length == issuer.Length + serial.Length
                        && issuerAndSerial.Span[..issuer.Length].SequenceEqual(issuer.Span)
                        && issuerAndSerial.Span[issuer.Length..].SequenceEqual(serial.Span);
                });
                break;
            case 3:
                var identifier = signer.Read(0x80);
                Require(!identifier.IsEmpty);
                certificate = MatchingCertificate(certificates, candidate =>
                    SubjectKeyIdentifier(candidate) is { } own && own.Span.SequenceEqual(identifier.Span));
                break;
            default:
                throw new IdentityDocumentException();
        }
        Require(Algorithm(ref signer).Span.SequenceEqual(sha384 ? Sha384Oid : Sha256Oid));
        var encoded = signer.Read(0xA0, encoded: true);
        CheckAttributes(new DerReader(encoded).OnlyValue(0xA0), Hash(lds, sha384));
        var algorithm = Algorithm(ref signer).Span;

        var signature = signer.Read(0x04);
        signer.Finish();
        // RFC 5652 §5.4 signs the DER SET, replacing the implicit [0] tag.
        var set = encoded.ToArray();
        set[0] = 0x31;
#if !LEGACY
        if (romanian && algorithm.SequenceEqual((ReadOnlySpan<byte>)[0x2A, 0x86, 0x48, 0xCE, 0x3D, 4, 3, sha384 ? (byte)3 : (byte)2]))
        {
            using var cert = System.Security.Cryptography.X509Certificates.X509CertificateLoader.LoadCertificate(certificate);
            using var ec = System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions.GetECDsaPublicKey(cert);
            Require(ec is not null && ec.VerifyData(set, signature.Span, sha384 ? HashAlgorithmName.SHA384 : HashAlgorithmName.SHA256,
                                                     DSASignatureFormat.Rfc3279DerSequence));
            return;
        }
#endif
        Require(!sha384 && (algorithm.SequenceEqual(RsaEncryption) || algorithm.SequenceEqual(Sha256WithRsa)));
        Require(!signature.IsEmpty && PhoneSignerDigestPolicy.Verify(signature.ToArray(), DigestInfo.Sha256(set), certificate));
    }

    private static byte[] MatchingCertificate(DerReader certificates, Func<ReadOnlyMemory<byte>, bool> matches)
    {
        byte[]? found = null;
        while (!certificates.Done)
        {
            var certificate = certificates.Read(0x30, encoded: true);
            if (!matches(certificate)) continue;
            Require(found is null);
            found = certificate.ToArray();
        }
        return found ?? throw new IdentityDocumentException();
    }

    /// <summary>A certificate's TBSCertificate, past the optional version.</summary>
    private static DerReader ToBeSigned(ReadOnlyMemory<byte> certificate)
    {
        var tbs = new DerReader(certificate).Only(0x30).Child(0x30);
        if (tbs.Tag == 0xA0) tbs.Read(0xA0);
        return tbs;
    }

    private static ReadOnlyMemory<byte>? SubjectKeyIdentifier(ReadOnlyMemory<byte> certificate)
    {
        var tbs = ToBeSigned(certificate);
        tbs.Read(0x02); // serial number
        for (var i = 0; i < 5; i++) tbs.Read(0x30); // signature, issuer, validity, subject, key
        if (tbs.Tag == 0x81) tbs.Read(0x81);
        if (tbs.Tag == 0x82) tbs.Read(0x82);
        if (tbs.Done) return null;
        var extensions = tbs.Only(0xA3).Only(0x30);
        ReadOnlyMemory<byte>? identifier = null;
        while (!extensions.Done)
        {
            var item = extensions.Child(0x30);
            if (!item.Read(0x06).Span.SequenceEqual(SubjectKeyIdentifierOid)) continue;
            Require(identifier is null);
            if (item.Tag == 0x01) item.Read(0x01);
            identifier = item.Only(0x04).OnlyValue(0x04);
        }
        return identifier;
    }

    private static void CheckAttributes(ReadOnlyMemory<byte> encoded, byte[] digest)
    {
        var attributes = new DerReader(encoded);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        ReadOnlyMemory<byte> previous = default;
        bool hasType = false, hasDigest = false;
        while (!attributes.Done)
        {
            var raw = attributes.Read(0x30, encoded: true);
            Require(previous.Span.SequenceCompareTo(raw.Span) < 0);
            previous = raw;
            var attribute = new DerReader(raw).Only(0x30);
            var oid = attribute.Read(0x06).Span;
            Require(!oid.IsEmpty && seen.Add(Convert.ToHexString(oid)));
            var values = attribute.Only(0x31);
            if (oid.SequenceEqual(ContentType))
            {
                Require(values.OnlyValue(0x06).Span.SequenceEqual(LdsObject));
                hasType = true;
            }
            else if (oid.SequenceEqual(MessageDigest))
            {
                Require(values.OnlyValue(0x04).Span.SequenceEqual(digest));
                hasDigest = true;
            }
            else
            {
                // Additional signed attributes (e.g. signing time) are covered by the same signature.
                Require(!values.Done);
                while (!values.Done) values.Read((byte)values.Tag);
            }
        }
        Require(hasType && hasDigest);
    }

    private static Dictionary<int, byte[]> GroupHashes(ReadOnlyMemory<byte> lds, bool romanian)
    {
        var security = new DerReader(lds).Only(0x30);
        var version = security.Number();
        var digestOid = Algorithm(ref security).Span;
        var sha384 = romanian && digestOid.SequenceEqual(Sha384Oid);
        Require(sha384 || digestOid.SequenceEqual(Sha256Oid));
        var groups = security.Child(0x30);
        var hashes = new Dictionary<int, byte[]>();
        while (!groups.Done)
        {
            var pair = groups.Child(0x30);
            var number = pair.Number();
            var digest = pair.OnlyValue(0x04);
            Require(number is >= 1 and <= 16 && digest.Length == (sha384 ? 48 : 32) && hashes.TryAdd(number, digest.ToArray()));
        }
        Require(hashes.Count >= 2);
        if (version == 1)
        {
            var versions = security.Child(0x30);
            foreach (var length in (int[])[4, 6])
            {
                var value = versions.Read(0x13).Span;
                Require(value.Length == length && !value.ContainsAnyExceptInRange((byte)'0', (byte)'9'));
            }
            versions.Finish();
        }
        else
        {
            Require(version == 0);
        }
        security.Finish();
        return hashes;
    }
}
