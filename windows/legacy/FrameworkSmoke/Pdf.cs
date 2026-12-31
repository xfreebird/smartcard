using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using MoldSign.Core;
using Org.BouncyCastle.Asn1;
using Org.BouncyCastle.Asn1.X509;
using Org.BouncyCastle.Cms;
using Org.BouncyCastle.Crypto;
using Org.BouncyCastle.Crypto.Operators;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Math;
using Org.BouncyCastle.Security;
using Org.BouncyCastle.X509;
using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // Make a temporary chain entirely in memory, without installing a certificate or importing a PFX.
    private static (AsymmetricCipherKeyPair Key, X509Certificate Cert) Issue(int serial, string name, bool ca,
        (AsymmetricCipherKeyPair Key, X509Certificate Cert)? parent = null, string? dns = null, string? holder = null)
    {
        // Each fixture gets a fresh ephemeral key from the explicit Windows software provider.
        var parameters = new CspParameters(24, "Microsoft Enhanced RSA and AES Cryptographic Provider")
        {
            Flags = CspProviderFlags.CreateEphemeralKey | CspProviderFlags.NoPrompt
        };
        using var rsa = new RSACryptoServiceProvider(2048, parameters);
        Require(rsa.KeySize == 2048, "fixture RSA key size");
        var key = DotNetUtilities.GetRsaKeyPair(rsa);
        var subject = new X509Name(holder ?? "CN=Fixture " + name);
        var cert = new X509V3CertificateGenerator();
        cert.SetSerialNumber(BigInteger.ValueOf(serial));
        cert.SetSubjectDN(subject);
        cert.SetIssuerDN(parent?.Cert.SubjectDN ?? subject);
        cert.SetPublicKey(key.Public);
        cert.SetNotBefore(DateTime.UtcNow.AddDays(-1));
        cert.SetNotAfter(DateTime.UtcNow.AddDays(holder == null ? 1 : 900));
        cert.AddExtension(X509Extensions.BasicConstraints, true, new BasicConstraints(ca));
        if (dns != null)
            cert.AddExtension(X509Extensions.SubjectAlternativeName, false,
                new GeneralNames(new GeneralName(GeneralName.DnsName, dns)));
        cert.AddExtension(X509Extensions.KeyUsage, true, new KeyUsage(ca ? KeyUsage.KeyCertSign : KeyUsage.DigitalSignature));
        return (key, cert.Generate(new Asn1SignatureFactory("SHA256WITHRSA", parent?.Key.Private ?? key.Private)));
    }

    private sealed class Reader : ICardTransport
    {
        public const string Name = "Fixture client 0";
        public string ReaderName => Name;
        public bool IsLocalReader => false;
        public byte[] Atr => Hex.Decode("3BD518008131FE7D8073C82110F4");
        public bool UsesT0 => false;
        public byte[] Transmit(byte[] apdu) => throw new InvalidOperationException();
        public bool PowerCycle() => throw new InvalidOperationException();
        public void BeginExclusive() => throw new InvalidOperationException();
        public void BeginExclusive(bool required) => throw new InvalidOperationException();
        public void EndExclusive() => throw new InvalidOperationException();
        public void EndExclusive(bool unpower) => throw new InvalidOperationException();
        public void Dispose() { }
    }

    private sealed class FixtureClient(byte[] der, RSA key) : ISafeNetClientProvider
    {
        internal int Calls;
        public ClientCertificates Certificates(string reader) => new([der], new byte[16]);
        public byte[] Sign(byte[] info, byte[] selected, string pin, string reader, byte[] serial)
        {
            Require(++Calls == 1 && selected.SequenceEqual(der) && reader == Reader.Name, "single bound signature");
            Require(pin == "demo", "fixture input");
            return key.SignHash(info.Skip(info.Length - 32).ToArray(), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        }
    }

    private sealed class Timestamp((AsymmetricCipherKeyPair Key, X509Certificate Cert) tsa) : HttpMessageHandler
    {
        internal int Calls;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Require(++Calls == 1 && request.RequestUri == TrustServices.TsaUri, "single timestamp");
            var query = SigningAsn.Read(await request.Content.ReadAsByteArrayAsync()).Children();
            var tst = SigningAsn.Sequence(SigningAsn.Integer(1), SigningAsn.Oid("1.2.3.4"), query[1].Encoded,
                SigningAsn.Integer(42), SigningAsn.Encode(w => w.WriteGeneralizedTime(DateTimeOffset.UtcNow, true)));
            var cms = new CmsSignedDataGenerator();
            cms.AddCertificate(tsa.Cert);
            cms.AddSignerInfoGenerator(new SignerInfoGeneratorBuilder().Build(
                new Asn1SignatureFactory("SHA256WITHRSA", tsa.Key.Private), tsa.Cert));
            var data = new CmsProcessableByteArray(new DerObjectIdentifier("1.2.840.113549.1.9.16.1.4"), tst);
            var token = cms.Generate(data, true).GetEncoded("DER");
            var response = SigningAsn.Sequence(SigningAsn.Sequence(SigningAsn.Integer(0)), token);
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(response) };
        }
    }

    private static byte[] CheckPdf(bool desktop, bool browser = false)
    {
        var root = Issue(1, "Root", true);
        var issuer = Issue(2, "Issuer", true, root);
        var signer = Issue(3, "Signer", false, issuer);
        var tsa = Issue(4, "Timestamp", false, issuer);
        var timestamp = new Timestamp(tsa);
        using var http = new HttpClient(timestamp);
        using var key = RSA.Create();
        key.ImportParameters(DotNetUtilities.ToRSAParameters((RsaPrivateCrtKeyParameters)signer.Key.Private));
        var client = new FixtureClient(signer.Cert.GetEncoded(), key);
        var service = new LegacySigningService(_ => new Reader(), new TrustServices(http),
            issuer.Cert.GetEncoded(), root.Cert.GetEncoded(), family =>
                family == TokenFamily.SafeNetJava ? client : throw new InvalidOperationException());
        var files = (Fields)Load("manifest.json")["files"];
        var pdf = Convert.FromBase64String((string)((Fields)files["object-streams"])["pdfBase64"]);
        if (browser)
        {
            service.ExperimentalTokens = service.SafeNetClientEnabled = true;
            RunBrowser(service, pdf, result =>
            {
                Require(client.Calls == 1 && timestamp.Calls == 1 && result.Take(pdf.Length).SequenceEqual(pdf), "browser PDF update");
                VerifyPdfSignature(result, signer.Cert);
                CheckOfflineVerification(result);
            });
            return [];
        }
        byte[] signed;
        if (desktop)
            signed = Desktop(service, pdf);
        else
        {
            service.ExperimentalTokens = service.SafeNetClientEnabled = true;
            var selected = service.Certificates(Reader.Name).Single();
            var approvals = 0;
            signed = service.SignPdf(pdf, selected, live =>
            {
                Require(live.Sha256 == selected.Sha256 && ++approvals == 1, "single approval");
                return "demo";
            });
        }
        Require(client.Calls == 1 && timestamp.Calls == 1 && signed.Take(pdf.Length).SequenceEqual(pdf), "PDF update");
        VerifyPdfSignature(signed, signer.Cert);
        CheckImagePdf(pdf, signer.Cert.GetEncoded(), key, new Timestamp(tsa));
        return signed;
    }

    private static void VerifyPdfSignature(byte[] signed, X509Certificate signer)
    {
        var contents = Encoding.ASCII.GetString(signed);
        var match = Regex.Match(contents, @"/ByteRange \[0 (\d+) (\d+) (\d+) \]");
        var start = int.Parse(match.Groups[1].Value);
        var end = int.Parse(match.Groups[2].Value);
        Require(end + int.Parse(match.Groups[3].Value) == signed.Length && contents[start] == '<' &&
            contents[end - 1] == '>', "complete PDF byte range");
        var encoded = Hex.Decode(contents.Substring(start + 1, end - start - 2));
        System.Formats.Asn1.AsnDecoder.ReadEncodedValue(encoded, System.Formats.Asn1.AsnEncodingRules.DER,
            out _, out _, out var length);
        Require(encoded.Skip(length).All(b => b == 0), "CMS padding");
        Array.Resize(ref encoded, length);
        var detached = signed.Take(start).Concat(signed.Skip(end)).ToArray();
        bool Verified()
        {
            var cms = new CmsSignedData(new CmsProcessableByteArray(detached), encoded);
            return cms.GetSignerInfos().GetSigners().Single().Verify(signer);
        }
        Require(Verified(), "detached CMS signature");
        detached[0] ^= 1;
        try { Require(!Verified(), "changed PDF rejected"); }
        catch (CmsException) { /* Expected message-digest mismatch. */ }
    }
}
