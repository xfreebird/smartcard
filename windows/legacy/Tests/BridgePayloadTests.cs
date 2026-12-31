using System.Text;
using System.Text.Json;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class BridgePayloadTests
{
    private static readonly string Fingerprint = new('A', 64);

    private static BridgePayload Json(object input) =>
        BridgePayload.Parse(JsonSerializer.SerializeToUtf8Bytes(input), "application/json; charset=utf-8");

    private static BridgePayload Xml(string body) =>
        BridgePayload.Parse(Encoding.UTF8.GetBytes(body), "text/xml; charset=utf-8");

    [Theory]
    [InlineData("null")]
    [InlineData("\"\"")]
    public void Website_PIN_presence_is_retained_even_when_null_or_empty_without_retaining_its_value(string pin)
    {
        var payload = BridgePayload.Parse(Encoding.UTF8.GetBytes("{\"data\":\"AQ==\",\"certificateSha256\":\"" + Fingerprint + "\",\"pin\":" + pin + "}"), "application/json");
        Assert.True(payload.HasPinField);
        Assert.False(Json(new { data = "AQ==", certificateSha256 = Fingerprint }).HasPinField);
        Assert.True(Xml($"<input><data>AQ==</data><certificateSha256>{Fingerprint}</certificateSha256><pin/></input>").HasPinField);
    }

    [Fact]
    public void Only_a_unique_exact_DER_or_full_SHA256_can_select_a_certificate()
    {
        using var identity = new TestIdentity(withSecond: true);
        var first = new LegacyCertificate("Synthetic A", [0x3b, 0], identity.Certificate, null);
        var second = new LegacyCertificate("Synthetic B", [0x3b, 0], identity.Second!.Certificate, null);
        var duplicate = new LegacyCertificate("Synthetic C", [0x3b, 0], second.CopyDer(), null);
        var hash = second.Sha256.ToLowerInvariant();
        var der = Convert.ToBase64String(second.CopyDer());
        var id = second.Details.Sha1.ToUpperInvariant();
        BridgePayload[] requests =
        [
            Json(new { data = "AQ==", certificateBase64 = der }),
            Json(new { data = "AQ==", certificate = (object?)null, certificateSha256 = hash }),
            Json(new { data = "AQ==", certificate = new { CertificateSHA256 = hash.ToUpperInvariant() } }),
            Json(new { data = "AQ==", certificateSha256 = hash, certificate = new { certificateBase64 = der, certificateId = id } }),
            Xml($"<input><data>AQ==</data><certificateSha256>{hash}</certificateSha256></input>"),
            Xml($"""
                <input xmlns="urn:test">
                  <data>AQ==</data>
                  <certificateBase64>{der}</certificateBase64>
                  <certificate>
                    <certificateSha256>{hash}</certificateSha256>
                    <certificateId>{id}</certificateId>
                  </certificate>
                </input>
                """)
        ];
        foreach (var request in requests)
        {
            Assert.Same(second, request.Select([first, second]));
            Assert.Throws<InvalidDataException>(() => request.Select([first]));
            Assert.Throws<InvalidDataException>(() => request.Select([second, duplicate]));
        }

        var conflict = Json(new { data = "AQ==", certificateBase64 = der, certificate = new { certificateSha256 = first.Sha256 } });
        Assert.Throws<InvalidDataException>(() => conflict.Select([first, second]));
        var wrongId = Json(new { data = "AQ==", certificateSha256 = hash, certificateId = first.Details.Sha1 });
        Assert.Throws<InvalidDataException>(() => wrongId.Select([first, second]));
        Assert.Throws<InvalidDataException>(() => Json(new { data = "AQ==", certificateId = id }));
        Assert.Throws<InvalidDataException>(() => Xml($"<input><data>AQ==</data><certificate><certificateId>{id}</certificateId></certificate></input>"));
    }

    [Fact]
    public void Portal_certificate_model_round_trips_with_PDF_defaults_and_untrusted_PIN_ignored()
    {
        using var identity = new TestIdentity();
        var card = new LegacyCertificate("Synthetic reader", [0x3b, 0], identity.Certificate, null);
        using var list = JsonDocument.Parse(BridgePayload.ListCertificates([card]));
        var request = Json(new
        {
            data = "AQ==", certificate = list.RootElement.GetProperty("certificateModel")[0],
            contentType = "Pdf", algorithm = "SHA-1", signatureType = "Embedded", signFormat = "PAdES-T",
            pin = "ignored portal value"
        });
        Assert.Same(card, request.Select([card]));
        Assert.Equal(new LegacySigningOptions(), request.Options);
        Assert.Equal("SHA-256", request.XadesAlgorithm);
        Assert.Equal(new byte[] { 1 }, request.Data);
        var xml = Xml($"""
            <input><data>AQ==</data><certificateSha256>{card.Sha256}</certificateSha256>
            <contentType>application/pdf</contentType><pin>ignored portal value</pin></input>
            """);
        Assert.Same(card, xml.Select([card]));
        Assert.Equal(request.Options, xml.Options);
    }

    [Theory]
    [InlineData("XAdES-BES", "Detached", LegacySignatureFormat.XadesBes, XadesPackaging.Detached)]
    [InlineData("XAdES-T", "Embedded", LegacySignatureFormat.XadesT, XadesPackaging.Enveloping)]
    [InlineData("XAdES-C", "Enveloping", LegacySignatureFormat.XadesC, XadesPackaging.Enveloping)]
    public void XML_and_JSON_use_the_requested_XAdES_format(string signFormat, string signatureType,
        LegacySignatureFormat expected, XadesPackaging packaging)
    {
        var json = Json(new { data = "AQ==", certificateSha256 = Fingerprint, contentType = "Xml", signFormat, signatureType, algorithm = "SHA256" });
        var xml = Xml($"""
            <input><data>AQ==</data><certificateSha256>{Fingerprint}</certificateSha256>
              <contentType>Text</contentType><algorithm>SHA-256</algorithm>
              <signFormat>{signFormat}</signFormat><signatureType>{signatureType}</signatureType>
            </input>
            """);
        Assert.Equal(new LegacySigningOptions(expected, packaging), json.Options);
        Assert.Equal(json.Options, xml.Options);
        Assert.Equal("SHA-256", json.XadesAlgorithm);
        Assert.Equal("SHA-256", xml.XadesAlgorithm);
    }

    [Fact]
    public void Explicit_XAdES_SHA1_is_preserved_for_eID_and_ePass_but_rejected_for_IDPrime_before_approval()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var eid = new LegacyCertificate("Synthetic eID", [0x3b, 0], identity.Certificate, null);
        var token = new SimulatedIDPrime(identity);
        var service = LegacySigningTests.Service(identity, pki, () => token);
        service.ExperimentalTokens = true;
        var usb = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var epassToken = new SimulatedEPass2003(identity);
        var epassService = LegacySigningTests.Service(identity, pki, () => epassToken);
        var epass = Assert.Single(epassService.Certificates(SimulatedEPass2003.Name));
        var json = Json(new { data = "AQ==", certificateSha256 = eid.Sha256, contentType = "Xml", algorithm = "SHA-1" });
        var xml = Xml($"""
            <input><data>AQ==</data><certificateSha256>{eid.Sha256}</certificateSha256>
              <contentType>Text</contentType><algorithm>sha1</algorithm></input>
            """);
        foreach (var request in new[] { json, xml })
        {
            Assert.Equal("SHA-1", request.XadesAlgorithm);
            Assert.Equal(LegacySignatureFormat.XadesT, request.Options.Format);
            Assert.Same(eid, request.Select([eid]));
            Assert.Same(epass, request.Select([epass]));
            Assert.Throws<InvalidDataException>(() => request.Select([usb]));
            Assert.Throws<InvalidDataException>(() => request.Select([eid, usb]));
        }
        var ordinary = Json(new { data = "AQ==", certificateSha256 = eid.Sha256, contentType = "Xml" });
        Assert.Equal("SHA-256", ordinary.XadesAlgorithm);
        Assert.Same(usb, ordinary.Select([usb]));
        var pdf = Json(new { data = "AQ==", certificateSha256 = eid.Sha256, contentType = "Pdf", algorithm = "SHA-1" });
        Assert.Equal("SHA-256", pdf.XadesAlgorithm);
        Assert.Same(usb, pdf.Select([usb]));
        Assert.Equal(0, token.PinAttempts + epassToken.PinAttempts + identity.SignCalls + pki.TimestampRequests);
    }

    [Fact]
    public void Shared_selector_only_validates_the_chosen_certificate_format_and_algorithm()
    {
        var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["certificateSha256"] = Fingerprint, ["signFormat"] = "XAdES-T",
            ["signatureType"] = "Detached", ["algorithm"] = "SHA-256"
        };
        var selector = BridgePayload.CreateSelector(fields, pdf: false);
        Assert.Empty(selector.Data);
        Assert.Equal(Fingerprint, selector.CertificateSha256);
        Assert.Equal(new LegacySigningOptions(LegacySignatureFormat.XadesT, XadesPackaging.Detached), selector.Options);
        Assert.Throws<InvalidDataException>(() => BridgePayload.CreateSelector(fields, pdf: true));
        fields["algorithm"] = "SHA-512";
        Assert.Throws<InvalidDataException>(() => BridgePayload.CreateSelector(fields, pdf: false));
        fields["algorithm"] = "SHA-256";
        fields["certificateBase64"] = "invalid!";
        Assert.Throws<InvalidDataException>(() => BridgePayload.CreateSelector(fields, pdf: false));
    }

    [Fact]
    public void Malformed_or_duplicate_selectors_cannot_fall_back_to_another_field()
    {
        foreach (var value in new[] { "", Fingerprint[..40], Fingerprint[..63], Fingerprint + "0",
                     " " + Fingerprint[1..], "G" + Fingerprint[1..] })
            Assert.Throws<InvalidDataException>(() => Json(new { data = "AQ==", certificateBase64 = "AQ==", certificateSha256 = value }));
        Assert.Throws<InvalidDataException>(() => Json(new { data = "AQ==", certificateSha256 = Fingerprint, certificateBase64 = "" }));
        Assert.Throws<InvalidDataException>(() => Json(new { data = "AQ==", certificateSha256 = Fingerprint,
            certificate = new { CertificateSha256 = Fingerprint } }));
        Assert.Throws<InvalidDataException>(() => Xml($"""
            <input><data>AQ==</data><certificateSha256>{Fingerprint}</certificateSha256>
              <CERTIFICATESHA256>{Fingerprint}</CERTIFICATESHA256></input>
            """));
    }

    [Theory]
    [InlineData("Text", "SHA-1 ")]
    [InlineData("Xml", "SHA-512")]
    [InlineData("Pdf", "SHA-512")]
    [InlineData("application/pdf", "")]
    public void Unsupported_algorithms_never_select_a_different_digest(string contentType, string algorithm)
    {
        Assert.Throws<InvalidDataException>(() => Json(new { data = "AQ==", certificateSha256 = Fingerprint, contentType, algorithm }));
        Assert.Throws<InvalidDataException>(() => Xml($"""
            <input><data>AQ==</data><certificateSha256>{Fingerprint}</certificateSha256>
              <contentType>{contentType}</contentType><algorithm>{algorithm}</algorithm></input>
            """));
    }

    [Fact]
    public void The_payload_cannot_choose_local_paths_or_expand_XML_entities()
    {
        Assert.Throws<InvalidDataException>(() => Json(new { data = "AQ==", certificateSha256 = Fingerprint, filesToSign = "local" }));
        Assert.Throws<InvalidDataException>(() => Xml($"""
            <input><data>AQ==</data><certificateSha256>{Fingerprint}</certificateSha256>
              <destination>local</destination></input>
            """));
        Assert.Throws<InvalidDataException>(() => Xml($"""
            <!DOCTYPE input [<!ENTITY inputData "AQ==">]>
            <input><data>&inputData;</data><certificateSha256>{Fingerprint}</certificateSha256></input>
            """));
    }
}
