using System.Formats.Asn1;
using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace MoldSign.Core.Tests;

// Synthetic certificates, local timestamp responses and documents shared by both Windows suites.
public sealed partial class SigningCoreTests
{
    internal static byte[] MinimalPdf(bool existingAcro = false)
    {
        var text = "%PDF-1.7\n";
        string[] bodies =
        [
            "<</Type/Catalog /Pages 2 0 R>>", "<</Type/Pages /Kids[3 0 R] /Count 1>>",
            "<</Type/Page /Parent 2 0 R /MediaBox[0 0 200 200] /Contents 4 0 R>>",
            "<</Length 5>>\nstream\nHello\nendstream",
        ];
        if (existingAcro)
        {
            bodies[0] = "<</Type/Catalog /Pages 2 0 R /AcroForm 5 0 R /ViewerPreferences<</HideToolbar true>>>>";
            bodies = [.. bodies, "<</Fields[6 0 R]/SigFlags 1 /NeedAppearances false>>", "<</FT/Tx /T(ExistingField)>>"];
        }
        var offsets = new List<int>();
        for (var i = 0; i < bodies.Length; i++)
        {
            offsets.Add(text.Length);
            text += $"{i + 1} 0 obj\n{bodies[i]}\nendobj\n";
        }
        var xref = text.Length;
        text += $"xref\n0 {bodies.Length + 1}\n0000000000 65535 f \n";
        foreach (var offset in offsets) text += $"{offset:D10} 00000 n \n";
        text += $"trailer\n<</Size {bodies.Length + 1} /Root 1 0 R>>\nstartxref\n{xref}\n%%EOF\n";
        return Encoding.Latin1.GetBytes(text);
    }

    internal sealed class TestIdentity : IDisposable
    {
        internal RSA Key { get; }
        internal X509Certificate2 PrivateCertificate { get; }
        internal byte[] Certificate => PrivateCertificate.RawData;
        internal IReadOnlyList<byte[]> Chain { get; }
        internal int SignCalls { get; private set; }
        internal TestIdentity? Second { get; }
        internal TestIdentity(bool withSecond = false, bool expired = false, int keyBits = 2048)
        {
            Key = RSA.Create(keyBits);
            using var rootKey = RSA.Create(2048);
            using var issuerKey = RSA.Create(2048);
            var now = DateTimeOffset.UtcNow;
            var rootRequest = Request("CN=Fixture Root,C=MD", rootKey, true);
            using var root = rootRequest.CreateSelfSigned(now.AddDays(-2), now.AddYears(10));
            var issuerRequest = Request("CN=Fixture Issuer,C=MD", issuerKey, true);
            AddCrl(issuerRequest);
            using var issuerPublic = issuerRequest.Create(root, now.AddDays(-1), now.AddYears(5), [1, 2, 3]);
            using var issuer = issuerPublic.CopyWithPrivateKey(issuerKey);
            Chain = [issuer.RawData, root.RawData];
            PrivateCertificate = Issue(issuer, [4, 5, 6], expired);
            if (withSecond) Second = new TestIdentity(issuer, Chain);
        }
        private TestIdentity(X509Certificate2 issuer, IReadOnlyList<byte[]> chain)
        {
            Key = RSA.Create(2048);
            Chain = chain;
            PrivateCertificate = Issue(issuer, [4, 5, 7], expired: false);
        }
        private X509Certificate2 Issue(X509Certificate2 issuer, byte[] serial, bool expired)
        {
            // Renewals can carry exactly the same holder name despite using different signing keys.
            var request = Request("CN=TEST SIGNER,C=MD", Key, false);
            AddCrl(request);
            var now = DateTimeOffset.UtcNow;
            using var leaf = request.Create(issuer, now.AddHours(-2), expired ? now.AddHours(-1) : now.AddYears(1), serial);
            return leaf.CopyWithPrivateKey(Key);
        }
        private static CertificateRequest Request(string subject, RSA key, bool ca)
        {
            var request = new CertificateRequest(subject, key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            request.CertificateExtensions.Add(new X509BasicConstraintsExtension(ca, ca, ca ? 1 : 0, true));
            request.CertificateExtensions.Add(new X509KeyUsageExtension(ca
                ? X509KeyUsageFlags.KeyCertSign | X509KeyUsageFlags.CrlSign : X509KeyUsageFlags.DigitalSignature, true));
            return request;
        }
        private static void AddCrl(CertificateRequest request)
        {
            var name = SigningAsn.Encode(w => w.WriteCharacterString(UniversalTagNumber.IA5String,
                "http://pki.fixture.test/test.crl", new Asn1Tag(TagClass.ContextSpecific, 6)));
            request.CertificateExtensions.Add(new X509Extension("2.5.29.31",
                SigningAsn.Sequence(SigningAsn.Sequence(SigningAsn.Context(0, SigningAsn.Context(0, name)))), false));
        }
        internal byte[] Sign(byte[] info)
        {
            SignCalls++;
            var values = SigningAsn.Read(info).Children();
            var name = values[0].Children()[0].ObjectIdentifier() == SigningAsn.Sha1Oid ? HashAlgorithmName.SHA1 : HashAlgorithmName.SHA256;
            return Key.SignHash(values[1].Value, name, RSASignaturePadding.Pkcs1);
        }
        public void Dispose() { Second?.Dispose(); PrivateCertificate.Dispose(); Key.Dispose(); }
    }

    internal sealed class FakePki : HttpMessageHandler
    {
        private readonly TestIdentity _identity;
        private readonly HttpClient _http;
        internal TrustServices Trust { get; }
        internal int TimestampRequests { get; private set; }
        internal int OcspRequests { get; private set; }
        internal int CrlRequests { get; private set; }
        internal bool FailFirstTimestamp { get; set; }
        internal bool WrongImprint { get; set; }
        internal FakePki(TestIdentity identity)
        {
            _identity = identity;
            _http = new HttpClient(this, disposeHandler: false);
            Trust = new TrustServices(_http);
        }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            byte[] response;
            if (request.RequestUri == TrustServices.TsaUri)
            {
                TimestampRequests++;
                Assert.Equal("application/timestamp-query", request.Content!.Headers.ContentType!.MediaType);
                if (FailFirstTimestamp && TimestampRequests == 1) return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);
                var fields = SigningAsn.Read(await request.Content.ReadAsByteArrayAsync(cancellationToken)).Children();
                Assert.Equal(System.Numerics.BigInteger.One, fields[0].Number());
                Assert.Equal((byte)0xff, fields[2].Value[0]); // certReq
                var digest = fields[1].Children()[1].Value;
                response = SigningAsn.Sequence(SigningAsn.Sequence(SigningAsn.Integer(1)),
                    TimestampToken(WrongImprint ? new byte[32] : digest));
            }
            else if (request.RequestUri == TrustServices.MdqSignOcspUri)
            {
                OcspRequests++;
                Assert.Equal("application/ocsp-request", request.Content!.Headers.ContentType!.MediaType);
                var requestBytes = await request.Content.ReadAsByteArrayAsync(cancellationToken);
                Assert.Equal(RevocationData.OcspRequest(_identity.Certificate, _identity.Chain[0]), requestBytes);
                response = OcspResponse();
            }
            else
            {
                CrlRequests++;
                Assert.Equal(HttpMethod.Get, request.Method);
                response = Crl();
            }
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(response) };
        }
        internal byte[] TimestampToken(byte[] digest, string algorithm = SigningAsn.Sha256Oid)
        {
            var tst = SigningAsn.Sequence(SigningAsn.Integer(1), SigningAsn.Oid("1.2.3.4"),
                SigningAsn.Sequence(SigningAsn.Algorithm(algorithm), SigningAsn.Octet(digest)),
                SigningAsn.Integer(42), SigningAsn.Encode(w => w.WriteGeneralizedTime(DateTimeOffset.UtcNow, omitFractionalSeconds: true)));
            var cms = new SignedCms(new ContentInfo(new Oid("1.2.840.113549.1.9.16.1.4"), tst));
            var signer = new CmsSigner(SubjectIdentifierType.IssuerAndSerialNumber, _identity.PrivateCertificate)
                { IncludeOption = X509IncludeOption.EndCertOnly };
            cms.ComputeSignature(signer);
            return cms.Encode();
        }
        private byte[] Crl()
        {
            using var issuer = SigningAsn.Certificate(_identity.Chain[0]);
            var tbs = SigningAsn.Sequence(SigningAsn.Integer(1), SigningAsn.Algorithm("1.2.840.113549.1.1.11"),
                issuer.SubjectName.RawData, SigningAsn.Encode(w => w.WriteUtcTime(DateTimeOffset.UtcNow)),
                SigningAsn.Context(0, SigningAsn.Sequence(SigningAsn.Sequence(SigningAsn.Oid("2.5.29.20"),
                    SigningAsn.Octet(SigningAsn.Integer(7))))));
            return SigningAsn.Sequence(tbs, SigningAsn.Algorithm("1.2.840.113549.1.1.11"),
                SigningAsn.Encode(w => w.WriteBitString(_identity.Key.SignData(tbs, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))));
        }
        private byte[] OcspResponse()
        {
            using var issuer = SigningAsn.Certificate(_identity.Chain[0]);
            var data = SigningAsn.Sequence(SigningAsn.Context(1, issuer.SubjectName.RawData),
                SigningAsn.Encode(w => w.WriteGeneralizedTime(DateTimeOffset.UtcNow, true)), SigningAsn.Sequence());
            var basic = SigningAsn.Sequence(data, SigningAsn.Algorithm("1.2.840.113549.1.1.11"),
                SigningAsn.Encode(w => w.WriteBitString(_identity.Key.SignData(data, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))));
            return SigningAsn.Sequence([10, 1, 0], SigningAsn.Context(0,
                SigningAsn.Sequence(SigningAsn.Oid("1.3.6.1.5.5.7.48.1.1"), SigningAsn.Octet(basic))));
        }
        protected override void Dispose(bool disposing)
        {
            if (disposing) _http.Dispose();
            base.Dispose(disposing);
        }
    }

    internal sealed class TestFiles : IDisposable
    {
        internal string DirectoryPath { get; } = Path.Combine(Environment.CurrentDirectory, ".signing-test-" + Guid.NewGuid().ToString("N"));
        internal TestFiles() => Directory.CreateDirectory(DirectoryPath);
        internal string Write(string name, byte[] bytes)
        {
            var path = Path.Combine(DirectoryPath, name);
            File.WriteAllBytes(path, bytes);
            return path;
        }
        public void Dispose() => Directory.Delete(DirectoryPath, recursive: true);
    }
}
