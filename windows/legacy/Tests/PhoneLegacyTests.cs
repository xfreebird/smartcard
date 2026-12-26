using System.Security.Cryptography;
using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.SigningCoreTests;
using static MoldSign.Core.Tests.LegacySigningTests;

namespace MoldSign.Core.Tests;

public sealed class PhoneLegacyTests
{
    private static async Task<(LegacyPhoneSigner Signer, TestPhoneSession Phone)> Connect(byte[] certificate)
    {
        var identity = new PhoneSignerIdentityKey();
        var (computer, other) = MemoryLink.Pair();
        var phone = new TestPhone();
        var served = new TestPhoneSession(other, phone, [identity.PublicKey], certificate);
        var peer = new PhoneSignerPeer(phone.Identity.PublicPoint, phone.Name, DateTimeOffset.UtcNow);
        var session = await PhoneSignerComputerSession.OpenAsync(computer, identity, peer, "Test PC", TestTimeouts.Patient);
        return (Assert.IsType<LegacyPhoneSigner>(LegacyPhoneSigner.Capture(session)), served);
    }

    private static LegacySigningService NoReader(TestIdentity identity, FakePki pki) =>
        Service(identity, pki, () => throw new InvalidOperationException("Unexpected reader access"));

    private static Task Reply(PhoneSignerMessage message, TestPhoneSession phone, TestIdentity identity)
    {
        var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
        return phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, identity.Sign(request.DigestInfo), identity.Certificate));
    }

    [Fact]
    public async Task Mixed_documents_use_the_live_announcement_and_verified_phone_signatures()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var service = NoReader(identity, pki);
        var (signer, phone) = await Connect(identity.Certificate);
        try
        {
            var pdf = MinimalPdf();
            var first = files.Write("local.pdf", pdf);
            var second = files.Write("second.txt", "detached document"u8.ToArray());
            var items = new LegacyBatchItem[]
            {
                new(first, new(), LegacySigningService.InputSha256(first)),
                new(second, new(LegacySignatureFormat.XadesBes), LegacySigningService.InputSha256(second))
            };
            var output = Path.Combine(files.DirectoryPath, "first-signed.pdf");
            var xml = Path.Combine(files.DirectoryPath, "second-signed.xml");
            phone.OnMessage = (m, p) => Reply(m, p, identity);
            await Task.Run(() => signer.SignFile(service, items, 0, output, "local-batch"));
            await Task.Run(() => signer.SignFile(service, items, 1, xml, "local-batch"));
            VerifyPdf(pdf, File.ReadAllBytes(output), identity);
            var report = Assert.Single(LegacyVerification.VerifyFile(xml, [second]));
            Assert.Equal(Verdict.Indeterminate, report.Verdict); // synthetic issuer
            Assert.Equal(1, pki.TimestampRequests);
            for (var i = 0; i < 2; i++)
            {
                var request = Assert.IsType<PhoneSignerMessage.Sign>(await phone.Received.Reader.ReadAsync()).Request;
                Assert.Equal(i, request.Index);
                Assert.Equal("local-batch-0", request.Batch);
                Assert.Equal(["local.pdf", "second.txt"], request.Documents);
                Assert.Null(request.Origin);
                Assert.Equal(Convert.ToHexStringLower(SHA256.HashData(identity.Certificate)), request.CertificateSha256);
            }
            Assert.Throws<PhoneSignerException>(() => signer.SignFile(service, items, 1, xml, "local-batch"));
            Assert.Equal(2, identity.SignCalls);
        }
        finally { signer.Session.Close(); }
    }

    [Fact]
    public async Task A_changed_later_file_does_not_receive_the_phones_prior_batch_approval()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var service = NoReader(identity, pki);
        var (signer, phone) = await Connect(identity.Certificate);
        try
        {
            var items = new[] { "first.txt", "second.txt" }.Select(name =>
            {
                var path = files.Write(name, "test"u8.ToArray());
                return new LegacyBatchItem(path, new(LegacySignatureFormat.XadesBes), LegacySigningService.InputSha256(path));
            }).ToArray();
            phone.OnMessage = (m, p) => Reply(m, p, identity);
            await Task.Run(() => signer.SignFile(service, items, 0, Path.Combine(files.DirectoryPath, "first.xml"), "batch"));
            File.WriteAllText(items[1].Path, "changed");
            var output = Path.Combine(files.DirectoryPath, "second.xml");
            var error = Assert.Throws<CardException>(() => signer.SignFile(service, items, 1, output, "batch"));
            Assert.Equal(CardErrorKind.Format, error.Kind);
            Assert.Equal(1, identity.SignCalls);
            Assert.False(File.Exists(output));
        }
        finally { signer.Session.Close(); }
    }

    [Fact]
    public async Task Portal_origin_and_sha1_apply_only_to_explicit_XML_requests()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var service = NoReader(identity, pki);
        var (signer, phone) = await Connect(identity.Certificate);
        try
        {
            const string origin = "https://example.invalid";
            phone.OnMessage = (m, p) => Reply(m, p, identity);
            var xml = await Task.Run(() => signer.SignSnapshot(service, "test.txt", "document"u8.ToArray(),
                new(LegacySignatureFormat.XadesBes), origin, "portal", xadesAlgorithm: "SHA-1"));
            var request = Assert.IsType<PhoneSignerMessage.Sign>(await phone.Received.Reader.ReadAsync()).Request;
            Assert.Equal(origin, request.Origin);
            Assert.Equal("portal", request.Batch);
            Assert.Equal(0, request.Index);
            Assert.Equal("test.txt", Assert.Single(request.Documents));
            Assert.Equal(HashAlgorithmName.SHA1, PhoneSignerDigestPolicy.Algorithm(request.DigestInfo));
            Assert.NotEmpty(xml);
            Assert.Throws<PhoneSignerException>(() => signer.SignSnapshot(service, "test.pdf", MinimalPdf(), new(),
                origin, "other", xadesAlgorithm: "SHA-1"));
            Assert.Equal(1, identity.SignCalls);
        }
        finally { signer.Session.Close(); }
    }

    [Fact]
    public async Task Another_card_on_the_same_link_withdraws_pending_work_without_retry()
    {
        using var identity = new TestIdentity(withSecond: true);
        var (signer, phone) = await Connect(identity.Certificate);
        try
        {
            var digest = DigestInfo.Sha256("sample"u8.ToArray());
            var work = Task.Run(() => signer.SignDigest("local", 0, ["file.pdf"], digest));
            var reader = phone.Received.Reader;
            var sent = Assert.IsType<PhoneSignerMessage.Sign>(await reader.ReadAsync()).Request;
            await phone.SendAsync(new PhoneSignerMessage.Identity(identity.Second!.Certificate, "Test phone"));
            var failure = await Assert.ThrowsAsync<PhoneSignerException>(() => work);
            Assert.Equal(PhoneSignerFailureCode.CardChanged, failure.Code);
            var cancel = Assert.IsType<PhoneSignerMessage.Cancel>(await reader.ReadAsync().AsTask().WaitAsync(TimeSpan.FromSeconds(5)));
            Assert.Equal(sent.Id, cancel.Id);
            Assert.False(signer.IsCurrent);
            Assert.False(signer.IsSameSession(LegacyPhoneSigner.Capture(signer.Session)));
            Assert.Throws<PhoneSignerException>(() => signer.SignDigest("new", 0, ["file.pdf"], digest));
            Assert.False(reader.TryRead(out _));
        }
        finally { signer.Session.Close(); }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Refuse_changed_certificate_or_bad_signature_before_timestamp_or_output(bool changeCertificate)
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var service = NoReader(identity, pki);
        var (signer, phone) = await Connect(identity.Certificate);
        try
        {
            phone.OnMessage = (m, p) =>
            {
                var request = Assert.IsType<PhoneSignerMessage.Sign>(m).Request;
                return p.SendAsync(new PhoneSignerMessage.Signature(request.Id, identity.Second!.Sign(request.DigestInfo),
                    changeCertificate ? identity.Second.Certificate : identity.Certificate));
            };
            var pdf = files.Write("local.pdf", MinimalPdf());
            LegacyBatchItem[] items = [new(pdf, new(), LegacySigningService.InputSha256(pdf))];
            var output = Path.Combine(files.DirectoryPath, "signed.pdf");
            var failure = await Assert.ThrowsAsync<PhoneSignerException>(() =>
                Task.Run(() => signer.SignFile(service, items, 0, output, "signature")));
            Assert.Equal(changeCertificate ? PhoneSignerFailureCode.CardChanged : PhoneSignerFailureCode.CardError, failure.Code);
            Assert.False(File.Exists(output));
            Assert.Equal(0, pki.TimestampRequests);
        }
        finally { signer.Session.Close(); }
    }

    [Fact]
    public void Incoming_record_overflow_closes_the_carrier_once()
    {
        int closed = 0;
        var link = new PhoneSignerRecordLink(_ => Task.CompletedTask, () => closed++);
        for (var i = 0; i < 65; i++) link.Received(new byte[] { 0, 1, 42 });
        Assert.False(link.IsOpen);
        link.Close();
        Assert.Equal(1, closed);
    }
}
