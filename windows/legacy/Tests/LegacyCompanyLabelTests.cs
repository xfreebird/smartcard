using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using MoldSign.Core;

namespace MoldSign.Legacy.Tests;

public sealed class LegacyCompanyLabelTests
{
    [Fact]
    public void Disconnected_certificate_details_keep_company_in_the_signing_label()
    {
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=TEST PERSON, O=EXEMPLU 1234567890123", key,
            HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        var details = LegacyCardDetails.FromDer(certificate.Export(X509ContentType.Cert));
        Assert.Equal("EXEMPLU 1234567890123", details.Organization);
        Assert.Equal("TEST PERSON · EXEMPLU", details.SigningHolder);
    }
}
