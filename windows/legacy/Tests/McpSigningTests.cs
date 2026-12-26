using System.Security.Cryptography;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.Mcp;
using static MoldSign.Core.Tests.LegacySigningTests;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class McpSigningTests : IDisposable
{
    private readonly TestFiles _files = new();
    private readonly TestIdentity _identity = new();
    private readonly List<Eid> _cards = [];
    private readonly FakePki _pki;
    private readonly LegacySigningService _signing;
    private readonly AppMcpFolder _folder;
    private readonly byte[][] _pdfs = [TestPdf.Pages(1), TestPdf.Pages(2)];

    public McpSigningTests()
    {
        _pki = new FakePki(_identity);
        _signing = Service(_identity, _pki, () =>
        {
            var card = new Eid(_identity);
            _cards.Add(card);
            return card;
        });
        _folder = new AppMcpFolder(AppMcpFolder.Select(_files.DirectoryPath));
    }

    public void Dispose()
    {
        _folder.Dispose();
        _identity.Dispose();
        _pki.Dispose();
        _files.Dispose();
    }

    private AppMcpJob NewJob(int count = 2) => new(AppMcpClient.Issue("Synthetic").Client,
        _pdfs.Take(count).Select((pdf, index) =>
            new AppMcpDocument($"doc{index}.pdf", Convert.ToHexString(SHA256.HashData(pdf)), null)).ToArray(),
        AppMcpJobs.DefaultTimeout, _folder);

    private LegacyMcpSigning Review(AppMcpJob job) => new(_signing, job, _pdfs.Take(job.Documents.Count).ToArray(),
        job.Documents.Select(_ => new LegacySigningOptions()).ToArray());

    private void VerifySaved(AppMcpJob job)
    {
        job.FinishBatch();
        var result = job.Describe(includePaths: true);
        Assert.Equal("completed", (string?)result["state"]);
        var entries = result["documents"]!.AsArray();
        for (var i = 0; i < _pdfs.Length; i++)
        {
            var bytes = File.ReadAllBytes((string)entries[i]!["output_path"]!);
            Assert.Equal(Convert.ToHexString(SHA256.HashData(bytes)), (string?)entries[i]!["output_sha256"]);
            VerifyPdf(_pdfs[i], bytes, _identity);
        }
    }

    [Fact]
    public async Task Reader_signs_the_reviewed_snapshots_once_in_order_without_opening_client_paths()
    {
        var job = NewJob();
        var review = Review(job);
        var selected = Assert.Single(_signing.Certificates(EidReader));
        var approvals = 0;
        Assert.Null(review.SignReader(selected, (live, documents) =>
        {
            approvals++;
            Assert.Equal(selected.Sha256, live.Sha256);
            Assert.Equal(job.Documents.Select(item => item.Hash), documents.Select(item => item.InputSha256));
            _files.Write(job.FileName, TestPdf.Pages(2, "different"));
            return new string('0', 4);
        }));
        Assert.Equal(1, approvals);
        Assert.Equal(2, _cards.Sum(card => card.PinAttempts));
        VerifySaved(job);
        Assert.ThrowsAny<OperationCanceledException>(() => review.SignReader(selected, (_, _) => null));
        Assert.Equal(2, _identity.SignCalls);
        await job.ReleaseAsync();
    }

    [Theory]
    [InlineData("withdraw")]
    [InlineData("revoke")]
    [InlineData("decline")]
    [InlineData("changed")]
    public async Task No_PIN_after_withdrawal_decline_or_changed_batch(string scenario)
    {
        var job = NewJob();
        var review = Review(job);
        var selected = Assert.Single(_signing.Certificates(EidReader));
        Assert.ThrowsAny<OperationCanceledException>(() => review.SignReader(selected, (_, _) =>
        {
            switch (scenario)
            {
                case "withdraw": job.Cancel(); break;
                case "revoke": job.Revoke(); break;
                case "decline": return null;
                case "changed": _pdfs[1][53] ^= 1; break;
            }
            return new string('0', 4);
        }));
        Assert.Equal(0, _cards.Sum(card => card.PinAttempts) + _identity.SignCalls + _pki.TimestampRequests);
        Assert.Empty(Directory.GetFiles(_files.DirectoryPath));
        job.Fail(cancelled: true);
        await job.ReleaseAsync();
    }

    [Fact]
    public async Task Wrong_snapshot_or_stamp_and_non_PDF_format_never_reach_a_reader()
    {
        var job = NewJob(1);
        var other = new PdfStampPlacement().BoundTo(_pdfs[1]);
        Assert.Throws<InvalidDataException>(() => new LegacyMcpSigning(_signing, job, [_pdfs[0]], [new(Stamp: other)]));
        Assert.Throws<InvalidDataException>(() => new LegacyMcpSigning(_signing, job, [_pdfs[0]], [new(LegacySignatureFormat.XadesBes)]));
        Assert.Throws<InvalidDataException>(() => new LegacyMcpSigning(_signing, job, [_pdfs[1]], [new()]));
        Assert.Empty(_cards);
        job.Fail(cancelled: true);
        await job.ReleaseAsync();
    }

    private async Task<(LegacyPhoneSigner, TestPhoneSession)> ConnectPhone()
    {
        var computer = new PhoneSignerIdentityKey();
        var (link, other) = MemoryLink.Pair();
        var phone = new TestPhone();
        var served = new TestPhoneSession(other, phone, [computer.PublicKey], _identity.Certificate);
        var peer = new PhoneSignerPeer(phone.Identity.PublicPoint, phone.Name, DateTimeOffset.UtcNow);
        var session = await PhoneSignerComputerSession.OpenAsync(link, computer, peer, "Test PC", TestTimeouts.Patient);
        return (Assert.IsType<LegacyPhoneSigner>(LegacyPhoneSigner.Capture(session)), served);
    }

    [Theory]
    [InlineData(1, false)]
    [InlineData(1, true)]
    [InlineData(2, false)]
    [InlineData(2, true)]
    public async Task Pending_phone_request_can_be_withdrawn_without_reaching_a_reader(int count, bool byOwner)
    {
        var job = NewJob(count);
        var (signer, served) = await ConnectPhone();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        using var owner = new CancellationTokenSource();
        try
        {
            var run = Task.Run(() => Review(job).SignPhone(signer, _ => { }, owner.Token));
            var pending = Assert.IsType<PhoneSignerMessage.Sign>(await served.Received.Reader.ReadAsync(timeout.Token));
            if (byOwner) owner.Cancel();
            else job.Cancel();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => run.WaitAsync(timeout.Token));
            var withdrawn = Assert.IsType<PhoneSignerMessage.Cancel>(await served.Received.Reader.ReadAsync(timeout.Token));
            Assert.Equal(pending.Request.Id, withdrawn.Id);
            Assert.Empty(_cards);
            Assert.Equal(0, _identity.SignCalls + _pki.TimestampRequests);
            Assert.Empty(Directory.GetFiles(_files.DirectoryPath));
            job.Fail(cancelled: true);
            Assert.Equal("cancelled", (string?)job.Result["state"]);
        }
        finally { signer.Session.Close(); await job.ReleaseAsync(); }
    }

    [Theory]
    [InlineData(1)]
    [InlineData(2)]
    public async Task Phone_signs_only_the_approved_names_and_digests_without_opening_a_reader(int count)
    {
        var job = NewJob(count);
        var (signer, served) = await ConnectPhone();
        try
        {
            served.OnMessage = (message, connection) =>
            {
                var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
                return connection.SendAsync(new PhoneSignerMessage.Signature(request.Id,
                    _identity.Sign(request.DigestInfo), _identity.Certificate));
            };
            var result = await Task.Run(() => Review(job).SignPhone(signer, _ => { }));
            Assert.Empty(_cards);
            Assert.Equal(count, _identity.SignCalls);
            for (var i = 0; i < count; i++)
            {
                var message = await served.Received.Reader.ReadAsync();
                var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
                Assert.Equal(i, request.Index);
                Assert.Equal(job.Documents.Select(d => d.FileName), request.Documents);
                Assert.Null(request.Origin);
                Assert.Equal(HashAlgorithmName.SHA256, PhoneSignerDigestPolicy.Algorithm(request.DigestInfo));
            }
            if (count == 1)
            {
                Assert.True(job.IsSigning);
                VerifyPdf(_pdfs[0], Assert.IsType<byte[]>(result), _identity);
            }
            else
            {
                Assert.Null(result);
                VerifySaved(job);
            }
        }
        finally { signer.Session.Close(); await job.ReleaseAsync(); }
    }
}
