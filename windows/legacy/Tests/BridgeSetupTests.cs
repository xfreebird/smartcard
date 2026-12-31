using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Generated identities in a disposable test directory and an injected resolver only.</summary>
public sealed class BridgeSetupTests
{
    private const string Host = "localhost.cts.md";

    private static byte[] Bundle(string password, string dns = Host, bool expired = false, bool publicOnly = false)
    {
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest("CN=" + Host, rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var names = new SubjectAlternativeNameBuilder();
        names.AddDnsName(dns);
        request.CertificateExtensions.Add(names.Build());
        var now = DateTimeOffset.UtcNow;
        using var cert = request.CreateSelfSigned(now.AddDays(-2), now.AddDays(expired ? -1 : 1));
        if (!publicOnly) return cert.Export(X509ContentType.Pfx, password);
        using var leaf = X509CertificateLoader.LoadCertificate(cert.RawData);
        return leaf.Export(X509ContentType.Pfx, password);
    }

    [Fact]
    public void Import_is_isolated_and_an_explicit_override_always_wins()
    {
        using var files = new TestFiles();
        var password = Guid.NewGuid().ToString("N");
        var first = Bundle(password);
        var next = Bundle(password);
        var modern = files.Write("modern.p12", first);
        var chosen = files.Write("selected.p12", next);
        var local = Path.Combine(files.DirectoryPath, "Legacy", "localhost.p12");
        Assert.Equal(modern, LegacyBridgeHost.SelectIdentityPath(null, local, modern));

        LegacyBridgeHost.ImportIdentity(modern, local, password, null);
        Assert.True(LegacyBridgeHost.IsValidIdentity(local, password));
        Assert.Equal(local, LegacyBridgeHost.SelectIdentityPath(null, local, modern));
        LegacyBridgeHost.ImportIdentity(chosen, local, password, null);
        Assert.Equal(SHA256.HashData(next), SHA256.HashData(File.ReadAllBytes(local)));
        Assert.Equal(SHA256.HashData(first), SHA256.HashData(File.ReadAllBytes(modern)));
        Assert.Single(Directory.GetFiles(Path.GetDirectoryName(local)!));

        var missing = Path.Combine(files.DirectoryPath, "override.p12");
        Assert.Equal(missing, LegacyBridgeHost.SelectIdentityPath(missing, local, modern));
        Assert.False(LegacyBridgeHost.IsValidIdentity(missing, password));
        Assert.Throws<InvalidOperationException>(() => LegacyBridgeHost.ImportIdentity(modern, local, password, missing));
        Assert.False(File.Exists(missing));
        Assert.Equal(SHA256.HashData(next), SHA256.HashData(File.ReadAllBytes(local)));
    }

    [Fact]
    public void Invalid_identity_never_replaces_the_previous_one_or_leaves_a_staged_file()
    {
        using var files = new TestFiles();
        var password = Guid.NewGuid().ToString("N");
        var original = Bundle(password);
        var destination = Path.Combine(files.DirectoryPath, "Legacy", "localhost.p12");
        LegacyBridgeHost.ImportIdentity(files.Write("valid.p12", original), destination, password, null);
        foreach (var rejected in new[]
        {
            Bundle(password, dns: "different.invalid"), Bundle(password, expired: true),
            Bundle(password, publicOnly: true), Bundle(Guid.NewGuid().ToString("N")),
            Array.Empty<byte>(), new byte[1024 * 1024 + 1]
        })
        {
            var input = files.Write("invalid.p12", rejected);
            Assert.Throws<InvalidDataException>(() => LegacyBridgeHost.ImportIdentity(input, destination, password, null));
            Assert.Equal(SHA256.HashData(original), SHA256.HashData(File.ReadAllBytes(destination)));
            Assert.Single(Directory.GetFiles(Path.GetDirectoryName(destination)!));
        }
    }

    [Fact]
    public async Task The_bridge_name_must_resolve_exclusively_to_the_bound_address()
    {
        // Not under test here: a busy build machine once started a lookup only after five seconds.
        var timeout = TimeSpan.FromMinutes(1);
        var ipv4 = IPAddress.Loopback;
        var other = IPAddress.Parse("192.0.2.1");
        var names = new List<string>();
        Task<bool> Check(params IPAddress[] answers) => LegacyBridgeHost.ResolveNameAsync(name =>
        {
            names.Add(name);
            return Task.FromResult(answers);
        }, timeout);

        Assert.True(await Check(ipv4));
        Assert.False(await Check());
        Assert.False(await Check(IPAddress.IPv6Loopback));
        Assert.False(await Check(IPAddress.Parse("127.0.0.2")));
        Assert.False(await Check(ipv4, other));
        Assert.Equal(Enumerable.Repeat(Host, 5), names);
        Assert.False(await LegacyBridgeHost.ResolveNameAsync(_ => throw new IOException(), timeout));
        var pending = new TaskCompletionSource<IPAddress[]>(TaskCreationOptions.RunContinuationsAsynchronously);
        Assert.False(await LegacyBridgeHost.ResolveNameAsync(_ => pending.Task, TimeSpan.FromMilliseconds(20)));
        pending.SetResult([ipv4]);
    }
}
