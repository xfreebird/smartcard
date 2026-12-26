using System.Security.Cryptography;
using MoldSign.Desktop.Mcp;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class LegacySigningTests
{
    // Install the hook only after consent, so cancellation lands in a real
    // simulated READ BINARY during revalidation, without timing or a physical reader.
    private sealed class DuringRead(ICardTransport inner) : ICardTransport
    {
        public string ReaderName => inner.ReaderName;
        public byte[]? Atr => inner.Atr;
        public bool UsesT0 => inner.UsesT0;
        public void BeginExclusive() => inner.BeginExclusive();
        public void BeginExclusive(bool required) => inner.BeginExclusive(required);
        public void EndExclusive() => inner.EndExclusive();
        public void EndExclusive(bool unpower) => inner.EndExclusive(unpower);
        internal Action? AfterRead;
        internal int PinAttempts;

        public byte[] Transmit(byte[] command)
        {
            if (command[1] == 0x20) PinAttempts++;
            var response = inner.Transmit(command);
            if (command[1] == 0xb0 && AfterRead is { } cancel)
            {
                AfterRead = null;
                cancel();
            }
            return response;
        }

        public void Dispose() => inner.Dispose();
    }

    [Fact]
    public void Pre_cancelled_reader_job_never_opens_the_device_or_asks_for_a_PIN()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var service = Service(identity, pki, () => throw new InvalidOperationException("Unexpected connection"));
        var selected = new LegacyCertificate(EidReader, Hex.Decode(EidAtr), identity.Certificate, null);
        Assert.Throws<OperationCanceledException>(() => service.SignSnapshot("", MinimalPdf(), selected,
            _ => throw new InvalidOperationException("Unexpected consent"), new LegacySigningOptions(),
            cancellation: new CancellationToken(canceled: true)));
        Assert.Equal(0, identity.SignCalls + pki.TimestampRequests);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Cancellation_during_live_recheck_clears_the_pending_save_without_login_or_retry(bool usb)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var stop = new CancellationTokenSource();
        var readers = new List<DuringRead>();
        var service = Service(identity, pki, () =>
        {
            var card = new DuringRead(usb ? new SimulatedIDPrime(identity, IDPrimeProfile.Md930) : new Eid(identity));
            readers.Add(card);
            return card;
        });
        service.ExperimentalTokens = usb;
        var selected = Assert.Single(service.Certificates(usb ? SimulatedIDPrime.Name : EidReader));
        // Opaque synthetic test record. No Windows profile, PIN decryption or user data.
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"),
            (_, _) => RandomNumberGenerator.GetBytes(32), (_, _) => throw new InvalidOperationException());
        service.PinVault = vault;
        const string scope = "local:sign";
        var pin = new string('0', 4);
        Assert.True(vault.Stage(selected, pin, remember: true, scope, true));
        Assert.True(vault.Confirm(selected, pin));
        Assert.True(vault.IsTrusted(selected, scope));
        var approvals = 0;
        var input = files.Write("source.pdf", MinimalPdf());
        var output = Path.Combine(files.DirectoryPath, "result.pdf");
        var cancelled = Assert.Throws<OperationCanceledException>(() => service.SignFile(input, output, selected, current =>
        {
            approvals++;
            Assert.True(vault.Stage(current, pin, remember: false, scope, true));
            readers[^1].AfterRead = stop.Cancel;
            return pin;
        }, new LegacySigningOptions(), cancellation: stop.Token));
        Assert.Equal(stop.Token, cancelled.CancellationToken);
        Assert.True(stop.IsCancellationRequested);
        Assert.Equal(1, approvals);
        Assert.Collection(readers,
            discovery => Assert.Equal(0, discovery.PinAttempts),
            signing => Assert.Equal(0, signing.PinAttempts));
        Assert.Equal(0, identity.SignCalls + pki.TimestampRequests);
        Assert.False(File.Exists(output));
        Assert.False(vault.Confirm(selected, pin)); // Staged changes were discarded.
        Assert.False(vault.IsTrusted(selected, scope));
        Assert.True(vault.HasSaved(selected)); // No failed or indeterminate PIN command.
    }

    [Fact]
    public async Task Mcp_withdrawal_during_eID_certificate_reread_does_not_start_the_job()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var folder = new AppMcpFolder(AppMcpFolder.Select(files.DirectoryPath));
        var pdf = MinimalPdf();
        var document = new AppMcpDocument("test.pdf", Convert.ToHexString(SHA256.HashData(pdf)), null);
        var job = new AppMcpJob(AppMcpClient.Issue("Synthetic").Client, [document], AppMcpJobs.DefaultTimeout, folder);
        DuringRead? connected = null;
        var service = Service(identity, pki, () => connected = new DuringRead(new Eid(identity)));
        var selected = Assert.Single(service.Certificates(EidReader));
        var review = new LegacyMcpSigning(service, job, [pdf], [new LegacySigningOptions()]);
        Assert.ThrowsAny<OperationCanceledException>(() => review.SignReader(selected, (_, _) =>
        {
            connected!.AfterRead = job.Cancel;
            return new string('0', 4);
        }));
        Assert.True(job.Withdrawn.IsCancellationRequested);
        Assert.False(job.IsSigning);
        Assert.Equal(0, connected!.PinAttempts + identity.SignCalls + pki.TimestampRequests);
        job.Fail(cancelled: true);
        await job.ReleaseAsync();
    }
}
