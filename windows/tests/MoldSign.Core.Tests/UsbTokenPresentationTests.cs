using System.Xml.Linq;
using MoldSign.App.Presentation;
using MoldSign.Desktop.Identity;

namespace MoldSign.Core.Tests;

/// <summary>The compact wallet and the Card page share the same presentation data.</summary>
public sealed class UsbTokenPresentationTests
{
    private static readonly CertificateSummary s_first = DemoIdentity.Certificate() with
    {
        IsEPass2003 = true, Der = [1], CommonName = "DEMO ȘTEFANIA-MARIA FAMILIE CU NUME LUNG",
        NotAfter = new DateTimeOffset(new DateTime(2030, 9, 23, 12, 0, 0, DateTimeKind.Local)),
    };
    private static readonly CertificateSummary s_renewal = s_first with
    {
        Der = [2], SerialNumber = "02", Sha1 = new string('2', 40), IssuerName = "SECOND DEMO CA",
        NotAfter = s_first.NotAfter.AddYears(1),
    };

    [Theory]
    [InlineData("en-US")]
    [InlineData("ro-RO")]
    [InlineData("ru-RU")]
    public void A_token_shows_the_count_then_the_chosen_certificate_in_each_language(string language)
    {
        var path = Path.Combine(VectorFile.RepoRoot, "windows", "src", "MoldSign.App", "Strings", language, "Resources.resw");
        var strings = XDocument.Load(path).Root!.Elements("data")
            .ToDictionary(entry => (string)entry.Attribute("name")!, entry => entry.Element("value")!.Value);
        var wallet = new CardWallet();
        var token = Assert.Single(wallet.Apply([new("USB", SlotState.Card, 1)]));
        Assert.True(wallet.CompleteRead(token, [s_first, s_renewal]));
        Assert.Single(wallet.Cards);
        var choice = UsbTokenPresentation.Face(wallet.Selected, key => strings[key]);
        Assert.NotNull(choice);
        Assert.Equal(2, choice.CertificateCount);
        Assert.Equal(strings["Token_SigningCertificates"], choice.CountLabel);
        Assert.False(string.IsNullOrWhiteSpace(choice.CountLabel));
        Assert.Null(choice.Holder);
        Assert.Null(choice.Issuer);
        Assert.Null(choice.ExpiryDate);
        Assert.False(wallet.SelectCertificate(token, s_renewal.Sha256[..16]));
        Assert.True(wallet.SelectCertificate(token, s_renewal.Sha256));
        var selected = UsbTokenPresentation.Face(wallet.Selected, key => strings[key]);
        Assert.NotNull(selected);
        Assert.Equal(s_renewal.CommonName, selected.Holder);
        Assert.Equal(s_renewal.IssuerName, selected.Issuer);
        Assert.Equal("23.09.2031", selected.ExpiryDate);
        Assert.Equal(strings["Card_LabelIssuer"], selected.IssuerLabel);
        Assert.Equal(strings["Card_LabelValidUntil"], selected.ValidUntilLabel);
        Assert.Equal(StatusLight.Ready, wallet.Light(busy: false));
        Assert.Equal(StatusLight.Busy, wallet.Light(busy: true));
    }

    [Fact]
    public void Compact_selector_uses_only_the_fingerprint_while_menu_entries_keep_the_full_holder_and_expiry()
    {
        foreach (var certificate in new[] { s_first, s_renewal })
        {
            var compact = UsbTokenPresentation.Fingerprint(certificate.Sha256);
            Assert.Equal($"SHA-256 {certificate.Sha256[..16]}", compact);
            var menu = UsbTokenPresentation.MenuLabel(certificate);
            Assert.Contains(certificate.CommonName, menu);
            Assert.Contains(certificate == s_first ? "23.09.2030" : "23.09.2031", menu);
            Assert.Contains(compact, menu);
        }
    }

    [Fact]
    public void A_single_token_is_ready_immediately_and_switching_to_an_eid_restores_the_identity_face()
    {
        var wallet = new CardWallet();
        Assert.Null(UsbTokenPresentation.Face(wallet.Selected, key => key));
        var cards = wallet.Apply([new("USB", SlotState.Card, 1), new("eID", SlotState.Card, 1)]);
        Assert.Null(UsbTokenPresentation.Face(wallet.Selected, key => key));
        Assert.True(wallet.CompleteRead(cards[0], s_first));
        Assert.True(wallet.CompleteRead(cards[1], DemoIdentity.Certificate()));
        var token = UsbTokenPresentation.Face(wallet.Selected, key => key);
        Assert.NotNull(token);
        Assert.Equal(1, token.CertificateCount);
        Assert.Equal(s_first.CommonName, token.Holder);
        Assert.False(wallet.Selected!.NeedsSelection);
        Assert.True(wallet.Select("eID"));
        Assert.Null(UsbTokenPresentation.Face(wallet.Selected, key => key));
        Assert.True(wallet.Select("USB"));
        Assert.Equal(token, UsbTokenPresentation.Face(wallet.Selected, key => key));
    }
}
