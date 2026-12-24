using MoldSign.Core;
using MoldSign.Desktop.Identity;
using Xunit;

namespace MoldSign.Core.Tests;

public sealed class DemoIdentityTests
{
    private static CertificateSummary Certificate(char digit, byte[]? der = null) => new()
    {
        CommonName = "POPESCU ION", Surname = "POPESCU", GivenName = "ION", Subject = "CN=Demo", Issuer = "CN=Demo CA", IssuerName = "DEMO CA",
        SerialNumber = "01", Sha1 = new string(digit, 40), Der = der ?? [], NotBefore = DateTimeOffset.UnixEpoch, NotAfter = DateTimeOffset.UnixEpoch,
    };

    private static byte[] Portrait(int person) => File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "windows", "src", "MoldSign.App", "Assets", "Demo", $"portrait-{person}.jpg"));

    [Theory]
    [InlineData('1', 1)]
    [InlineData('2', 2)]
    public void Each_fictional_card_has_details_with_a_drawn_portrait(char digit, int person)
    {
        var certificate = DemoIdentity.Certificate($"Demo reader {digit}");
        var document = DemoIdentity.Document(certificate, Portrait(person));

        Assert.NotNull(document);
        Assert.Equal(person == 1 ? "POPESCU ION" : "RUSU ANA", document.FullName);
        Assert.Equal($"EA00000{person}", document.DocumentNumber);
        Assert.Equal("19900915", document.FullBirthDate);
        Assert.Equal("350513", document.ExpiryDate);
        Assert.Equal(2030, certificate.NotAfter.Year);
        Assert.Equal((480, 600), document.PortraitSize);
        Assert.False(document.PortraitIsJpeg2000);
        // The card's face and its details name the same day.
        Assert.Equal(document.ExpiryDate, DemoIdentity.ExpiryOf(Certificate(digit)));
        Assert.Equal("DEMO CA", certificate.IssuerName);
        Assert.Equal($"TEST-0{person}", document.PersonalNumber);
        Assert.Equal($"Strada Exemplu {person}, Chișinău", document.Address);
    }

    [Fact]
    public void The_face_names_the_date_it_shows()
    {
        var certificate = Certificate('a') with { NotAfter = new DateTimeOffset(2030, 1, 1, 12, 0, 0, TimeSpan.Zero) };

        Assert.Equal(new CardExpiry("identity_certificate", "01 01 2030"), CardExpiry.Of(certificate, null));
        Assert.Equal(new CardExpiry("identity_expiry", "31 12 2035"), CardExpiry.Of(certificate, "351231"));
    }

    [Fact]
    public void A_real_certificate_never_gets_fictional_details()
    {
        Assert.Null(DemoIdentity.Document(Certificate('1', [0x30]), Portrait(1)));
        Assert.Null(DemoIdentity.Document(Certificate('a'), Portrait(1)));
    }
}
