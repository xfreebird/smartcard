using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class ParityBridgeTests
{
    [Fact]
    public async Task A_separate_native_grant_never_grants_browser_access_and_is_revoked_on_stop()
    {
        var hello = Endpoint(false, "/hello");
        using var denied = await Send(HttpMethod.Get, hello, origin: null, desktop: true);
        Assert.Equal(HttpStatusCode.Forbidden, denied.StatusCode);
        using var files = new TestFiles();
        _host.AllowNativeFolder(files.DirectoryPath, _ => throw new InvalidOperationException());
        using var allowed = await Send(HttpMethod.Get, hello, origin: null);
        Assert.Equal(HttpStatusCode.OK, allowed.StatusCode);
        Assert.Equal("Hello world", await allowed.Content.ReadAsStringAsync());
        using var web = await Send(HttpMethod.Get, hello, Portal, desktop: true);
        Assert.Equal(HttpStatusCode.Forbidden, web.StatusCode);
        using var forged = new HttpRequestMessage(HttpMethod.Get, hello);
        forged.Headers.Add("Sec-Fetch-Site", "cross-site");
        forged.Headers.Add("moldSign", "DesktopSuiteClient");
        using var browser = await _client.SendAsync(forged);
        Assert.Equal(HttpStatusCode.Forbidden, browser.StatusCode);
        _host.RevokeNativeFolder();
        using var revoked = await Send(HttpMethod.Get, hello, origin: null);
        Assert.Equal(HttpStatusCode.Forbidden, revoked.StatusCode);
        _host.AllowNativeFolder(files.DirectoryPath, _ => false);
        _host.Stop();
        Assert.Null(_host.NativeFolder);
        Assert.Equal(0, _approvals + _discoveries);
    }

    [Theory]
    [InlineData("decline")]
    [InlineData("revoke")]
    [InlineData("sign")]
    public async Task The_native_client_must_obtain_read_permission_then_approve_exact_frozen_bytes(string action)
    {
        using var files = new TestFiles();
        var path = files.Write("source.pdf", _document);
        var requested = files.Write("existing.pdf", "untouched"u8.ToArray());
        var reads = 0;
        _host.AllowNativeFolder(files.DirectoryPath, input =>
        {
            Interlocked.Increment(ref reads);
            return input == path && action != "decline";
        });
        using var list = await Send(HttpMethod.Get, Endpoint(true, "/certificates"), origin: null);
        Assert.Equal(HttpStatusCode.OK, list.StatusCode);
        StringContent RequestFile() => new(JsonSerializer.Serialize(new
        {
            originalFile = path, signedFile = requested, certificateBase64 = _signer.Certificate
        }), Encoding.UTF8, "application/json");
        var endpoint = Endpoint(true, "/sign/pdf");
        using var web = await Send(HttpMethod.Post, endpoint, Portal, RequestFile(), desktop: true);
        Assert.Equal(HttpStatusCode.Forbidden, web.StatusCode);
        string? summary = null;
        _approve = (_, requester, description) =>
        {
            if (requester != LegacyBridgeHost.NativeRequester) return null;
            summary = description;
            if (action == "revoke") _host.RevokeNativeFolder();
            else File.WriteAllText(path, "changed during consent");
            return SimulatedIDPrime.UserPin;
        };
        using var request = new HttpRequestMessage(HttpMethod.Post, endpoint) { Content = RequestFile() };
        request.Headers.ExpectContinue = true;
        using var post = await _client.SendAsync(request);
        Assert.Equal(HttpStatusCode.Created, post.StatusCode);
        var location = Assert.IsType<Uri>(post.Headers.Location);
        Assert.StartsWith("/sign/pdf/PKCS11/", location.AbsolutePath);
        using var result = await Send(HttpMethod.Get, location, origin: null);
        // A revocation may happen before the poll or while it is waiting.
        Assert.Equal(1, reads);
        Assert.Equal(action == "decline" ? 0 : 1, _approvals);
        if (action == "sign")
        {
            Assert.Equal(HttpStatusCode.OK, result.StatusCode);
            Assert.NotNull(summary);
            Assert.Contains(Convert.ToHexString(SHA256.HashData(_document)), summary);
            using var body = JsonDocument.Parse(await result.Content.ReadAsByteArrayAsync());
            var output = body.RootElement.GetProperty("path").GetString();
            Assert.NotNull(output);
            Assert.NotEqual(requested, output);
            Assert.Equal(files.DirectoryPath, Path.GetDirectoryName(output));
            LegacySigningTests.VerifyPdf(_document, File.ReadAllBytes(output), _signer);
            Assert.Equal(1, _tokens.Sum(token => token.PinAttempts));
        }
        else
        {
            Assert.True(result.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.BadRequest);
            Assert.Equal(0, _tokens.Sum(token => token.PinAttempts) + _signer.SignCalls);
            Assert.Equal(2, Directory.GetFiles(files.DirectoryPath).Length);
        }
        Assert.Equal("untouched", File.ReadAllText(requested));
    }
}
