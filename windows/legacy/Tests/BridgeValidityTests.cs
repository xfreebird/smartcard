using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class ParityBridgeTests
{
    [Fact]
    public async Task Bridge_omits_expired_and_future_eIDs_and_rejects_their_exact_DER()
    {
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=Synthetic eID", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var now = DateTimeOffset.UtcNow;
        using var expired = request.CreateSelfSigned(now.AddDays(-2), now.AddDays(-1));
        using var current = request.CreateSelfSigned(now.AddDays(-1), now.AddDays(1));
        using var future = request.CreateSelfSigned(now.AddDays(1), now.AddDays(2));
        foreach (var certificate in new[] { expired, current, future })
            _additionalOffers.Add(new LegacyCertificate(LegacySigningTests.EidReader, [0x3b, 0], certificate.RawData, null));

        using var list = await Send(HttpMethod.Get, Endpoint(true, "/certificates"));
        Assert.Equal(HttpStatusCode.OK, list.StatusCode);
        using var json = JsonDocument.Parse(await list.Content.ReadAsByteArrayAsync());
        var offered = json.RootElement.GetProperty("certificateModel").EnumerateArray()
            .Select(item => item.GetProperty("certificateBase64").GetString()).ToArray();
        Assert.Contains(Convert.ToBase64String(current.RawData), offered);
        foreach (var invalid in new[] { expired, future })
        {
            Assert.DoesNotContain(Convert.ToBase64String(invalid.RawData), offered);
            using var body = new StringContent(JsonSerializer.Serialize(new
            {
                contentType = "Pdf", data = _document, certificateBase64 = invalid.RawData
            }), Encoding.UTF8, "application/json");
            using var refused = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), content: body);
            Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
            Assert.Null(refused.Headers.Location);
        }
        Assert.Equal(0, _approvals + _tokens.Sum(token => token.PinAttempts) + _pki.TimestampRequests);
    }
}

public sealed partial class LegacySigningTests
{
    [Fact]
    public void Expired_eID_is_visible_in_card_details_but_cannot_reach_consent_or_VERIFY()
    {
        using var identity = new TestIdentity(expired: true);
        using var pki = new FakePki(identity);
        var cards = new List<Eid>();
        var service = Service(identity, pki, () =>
        {
            var card = new Eid(identity);
            cards.Add(card);
            return card;
        });
        var expired = Assert.Single(service.Certificates(EidReader));
        Assert.True(expired.Details.IsExpired);
        var error = Assert.Throws<CardException>(() => service.SignPdf(MinimalPdf(), expired,
            _ => throw new InvalidOperationException("Unexpected approval")));
        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.Equal(0, cards.Sum(card => card.PinAttempts) + identity.SignCalls + pki.TimestampRequests);
    }
}
