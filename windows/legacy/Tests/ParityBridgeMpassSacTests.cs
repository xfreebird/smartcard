using System.Net;
using System.Text;
using System.Text.Json;

namespace MoldSign.Core.Tests;

public sealed partial class ParityBridgeTests
{
    [Theory]
    [InlineData("absent", true)]
    [InlineData("null", false)]
    [InlineData("empty", false)]
    [InlineData("origin", false)]
    [InlineData("disabled", false)]
    public async Task MPass_SAC_is_explicit_manual_user_only_and_never_accepts_a_website_PIN(string mode, bool allowed)
    {
        var backend = new MpassSacOperationTests.Backend(_signer, SimulatedIDPrime.Name);
        _service.SafeNetMpassEnabled = true;
        _service.PrefersInstalledIDPrimeMPass = true;
        _service.SyntheticMpassSac = _ => backend;
        _host.ApproveMpassSacCancellable = (certificate, origin, _, options, _) =>
        {
            Interlocked.Increment(ref _approvals);
            Assert.Equal(OtherPortal, origin);
            Assert.Equal(TokenFamily.IdPrime, certificate.Family);
            Assert.False(certificate.UsesSignaturePin);
            Assert.True(options.UsesMpassSac);
            return "0000";
        };
        var origin = mode == "origin" ? Portal : OtherPortal;
        using var discovery = await Send(HttpMethod.Get, Endpoint(true, "/certificates?private_only=true"), origin);
        discovery.EnsureSuccessStatusCode();
        using var certificates = JsonDocument.Parse(await discovery.Content.ReadAsByteArrayAsync());
        var certificate = Assert.Single(certificates.RootElement.GetProperty("certificateModel").EnumerateArray(),
            entry => entry.GetProperty("certificateId").GetString() == Id(_signer));
        var request = new Dictionary<string, object?>
        {
            ["algorithm"] = "SHA-1", ["certificate"] = certificate,
            ["signatureType"] = "Embedded", ["contentType"] = "Text", ["signFormat"] = "XAdES-T", ["data"] = "AQID"
        };
        if (mode == "null") request["pin"] = null;
        if (mode == "empty") request["pin"] = "";
        if (mode == "disabled") _service.SafeNetMpassEnabled = false;
        using var created = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), origin,
            new StringContent(JsonSerializer.Serialize(request), Encoding.UTF8, "application/json"));
        if (!allowed)
        {
            Assert.Equal(HttpStatusCode.BadRequest, created.StatusCode);
            Assert.Equal(0, _approvals + backend.NativeReads + backend.ProviderReads + backend.SignCalls);
            Assert.Equal(0, _tokens.Sum(token => token.PinAttempts));
            return;
        }
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        Assert.Empty(await created.Content.ReadAsByteArrayAsync());
        var location = Assert.IsType<Uri>(created.Headers.Location);
        Assert.True(location.IsAbsoluteUri);
        using var polled = await Send(HttpMethod.Get, location, OtherPortal);
        polled.EnsureSuccessStatusCode();
        using var result = JsonDocument.Parse(await polled.Content.ReadAsByteArrayAsync());
        var report = Assert.Single(Validator.ValidateXades(result.RootElement.GetProperty("base64File").GetBytesFromBase64(), new Dictionary<string, byte[]>()));
        Assert.True(report.SignatureValid && report.ContentIntact, report.Notes);
        Assert.Equal("XAdES-T", report.Level);
        Assert.Equal(1, _approvals);
        Assert.Equal(1, backend.SignCalls);
        Assert.Equal(2, backend.NativeReads);
        Assert.Equal(2, backend.ProviderReads);
        Assert.Equal(0, _tokens.Sum(token => token.PinAttempts));
        Assert.Equal(1, _pki.TimestampRequests);
    }
}
