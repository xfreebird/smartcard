using System.Xml.Linq;
using MoldSign.App.Controls;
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
    [InlineData(496)]
    [InlineData(430)]
    [InlineData(300)]
    public void On_Sign_the_face_keeps_its_size_for_no_card_a_card_a_token_and_any_number_of_them(double outer)
    {
        var sizes = from cards in new[] { 0, 1, 2, 5 } from token in new[] { false, true }
                    select CardWalletLayout.FaceWidth(outer, compact: false, steady: true, cards, token);
        Assert.Single(sizes.Distinct());
        // The tray and the Card page keep their own sizes.
        Assert.Equal(280, CardWalletLayout.FaceWidth(400, compact: true, steady: false, 1, token: true));
        Assert.Equal(352, CardWalletLayout.FaceWidth(560, compact: false, steady: false, 1, token: false));
        Assert.Equal(400, CardWalletLayout.FaceWidth(560, compact: false, steady: false, 1, token: true));
    }

    [Fact]
    public void Sign_menu_binds_to_the_shown_live_token_never_a_preview_or_a_stale_snapshot()
    {
        var wallet = new CardWallet();
        var slots = wallet.Apply([new("EID", SlotState.Card, 1), new("USB", SlotState.Card, 1)]);
        Assert.True(wallet.CompleteRead(slots[0], DemoIdentity.Certificate("2") with { Der = [9] }));
        Assert.True(wallet.CompleteRead(slots[1], [s_first, s_renewal]));
        SignCarousel Pages(CertificateSummary? choice = null) =>
            SignCarousel.Create(wallet.Cards, [s_first], wallet.Selected!.Reader, choice);

        Assert.Null(Pages().CertificateMenuSlot(wallet.Selected));          // global eID: nothing borrowed from the token
        Assert.True(wallet.Select("USB"));
        var pending = Pages();
        var token = pending.CertificateMenuSlot(wallet.Selected);
        Assert.Same(wallet.Selected, token);
        Assert.False(pending.Selected!.CanSignWith(wallet.Selected));       // nothing chosen yet
        Assert.Null(Pages(s_first).CertificateMenuSlot(wallet.Selected));   // saved face of the same holder: preview only

        Assert.True(wallet.SelectCertificate(token!, s_renewal.Sha256));
        Assert.Null(pending.CertificateMenuSlot(wallet.Selected));          // old snapshot lost its menu
        var chosen = Pages();
        Assert.True(chosen.Selected!.CanSignWith(wallet.Selected));
        Assert.Equal(s_renewal.Der, chosen.Selected.Certificate!.Der);
        Assert.Null(Pages(s_first).Selected!.Connected);                    // why the handler clears Choice

        Assert.True(wallet.MarkProblem("USB", CardErrorKind.UnexpectedResponse));
        Assert.Null(Pages().CertificateMenuSlot(wallet.Selected));
        wallet.Reread("USB");
        Assert.Null(chosen.CertificateMenuSlot(wallet.Selected));
        Assert.False(wallet.SelectCertificate(token!, s_first.Sha256));
    }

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
        Assert.Equal(("FEITIAN", "ePass2003", "ms-appx:///Assets/EPass2003.png"),
            (choice.Brand, choice.Product, choice.ImagePath));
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
        Assert.Equal("23 09 2031", selected.ExpiryDate);
        Assert.Equal(strings["Card_LabelIssuer"], selected.IssuerLabel);
        Assert.Equal(strings["Card_LabelValidUntil"], selected.ValidUntilLabel);
        Assert.Equal(StatusLight.Ready, wallet.Light(busy: false));
        Assert.Equal(StatusLight.Busy, wallet.Light(busy: true));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void SafeNet_face_follows_the_live_family_and_keeps_the_selected_PIN_role(bool client)
    {
        var wallet = new CardWallet();
        var user = s_first with { IsEPass2003 = false, IsIDPrime = !client, IsSafeNetClient = client };
        var signature = s_renewal with { IsEPass2003 = false, IsIDPrime = !client, IsSafeNetClient = client, UsesSignaturePin = !client };
        var card = Assert.Single(wallet.Apply([new("USB", SlotState.Card, 1)]));
        Assert.True(wallet.CompleteRead(card, [user, signature]));
        var before = UsbTokenPresentation.Face(wallet.Selected, key => key);
        Assert.NotNull(before);
        Assert.Equal(("THALES", "SafeNet eToken", "ms-appx:///Assets/SafeNet.png"),
            (before.Brand, before.Product, before.ImagePath));
        Assert.Null(before.Holder);
        Assert.Equal(2, before.CertificateCount);
        Assert.True(wallet.SelectCertificate(card, signature.Sha256));
        Assert.Equal(!client, wallet.Selected!.Certificate!.UsesSignaturePin);
        Assert.Equal(client, wallet.Selected.Certificate.IsSafeNetClient);
        var selected = UsbTokenPresentation.Face(wallet.Selected, key => key);
        Assert.NotNull(selected);
        Assert.Equal(before.Product, selected.Product);
        Assert.Equal(signature.IssuerName, selected.Issuer);
        Assert.True(wallet.SelectCertificate(card, user.Sha256));
        Assert.False(wallet.Selected!.Certificate!.UsesSignaturePin);
        Assert.Equal(user.IssuerName, UsbTokenPresentation.Face(wallet.Selected, key => key)!.Issuer);
        // Changing the client opt-in causes a new read. An old menu cannot restore a stale choice.
        var fresh = Assert.Single(wallet.Reread());
        Assert.False(wallet.SelectCertificate(card, signature.Sha256));
        Assert.Null(UsbTokenPresentation.Face(wallet.Selected, key => key));
        Assert.False(wallet.CompleteRead(card, user));
        Assert.True(wallet.CompleteRead(fresh, user));
        Assert.Equal(client, wallet.Selected!.Certificate!.IsSafeNetClient);
    }

    [Fact]
    public void CryptoMate_uses_a_neutral_USB_glyph_and_drops_its_selection_when_the_client_changes()
    {
        var wallet = new CardWallet();
        var first = s_first with { IsEPass2003 = false, IsCryptoMateClient = true };
        var second = s_renewal with { IsEPass2003 = false, IsCryptoMateClient = true };
        var card = Assert.Single(wallet.Apply([new("USB", SlotState.Card, 1)]));
        Assert.True(wallet.CompleteRead(card, [first, second]));
        var pending = UsbTokenPresentation.Face(wallet.Selected, key => key);
        Assert.NotNull(pending);
        Assert.Equal(("ACS", "CryptoMate64"), (pending.Brand, pending.Product));
        Assert.Null(pending.ImagePath);
        Assert.Equal(2, pending.CertificateCount);
        Assert.Null(pending.Holder);
        Assert.True(wallet.SelectCertificate(card, second.Sha256));
        var chosen = UsbTokenPresentation.Face(wallet.Selected, key => key);
        Assert.NotNull(chosen);
        Assert.Equal(pending.Product, chosen.Product);
        Assert.Null(chosen.ImagePath);
        Assert.Equal(second.IssuerName, chosen.Issuer);
        Assert.False(wallet.Selected!.Certificate!.UsesSignaturePin);
        var fresh = Assert.Single(wallet.Reread());
        Assert.Null(UsbTokenPresentation.Face(wallet.Selected, key => key));
        Assert.False(wallet.CompleteRead(card, first));
        Assert.True(wallet.CompleteRead(fresh, first with { IsCryptoMateClient = false, IsSafeNetClient = true }));
        Assert.False(wallet.SelectCertificate(card, first.Sha256));
        Assert.Equal("SafeNet eToken", UsbTokenPresentation.Face(wallet.Selected, key => key)!.Product);
    }

    [Fact]
    public void Menu_entries_keep_the_full_holder_and_expiry_with_a_short_fingerprint()
    {
        foreach (var certificate in new[] { s_first, s_renewal })
        {
            var menu = UsbTokenPresentation.MenuLabel(certificate);
            Assert.Contains(certificate.CommonName, menu);
            Assert.Contains(certificate == s_first ? "23 09 2030" : "23 09 2031", menu);
            Assert.Contains("SHA-256 " + certificate.Sha256[..16].ToUpperInvariant(), menu);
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

    [Fact]
    public void Token_expiry_uses_the_identity_card_formatter_and_ready_text_preserves_long_holder_names()
    {
        var wallet = new CardWallet();
        var card = Assert.Single(wallet.Apply([new("USB", SlotState.Card, 1)]));
        Assert.True(wallet.CompleteRead(card, s_first));
        var face = UsbTokenPresentation.Face(wallet.Selected, key => key)!;
        Assert.Equal(CardExpiry.Of(s_first, null).Date, face.ExpiryDate);
        Assert.StartsWith(face.ExpiryDate!, UsbTokenPresentation.MenuLabel(s_first));
        var ready = UsbTokenPresentation.ReadyLabel(s_first, key => key == "Wallet_StatusReady" ? "Ready to sign" : throw new InvalidOperationException());
        Assert.Equal("Ready to sign · " + s_first.CommonName, ready);
        Assert.DoesNotContain("card", ready, StringComparison.OrdinalIgnoreCase);
        Assert.Equal("Ready to sign", UsbTokenPresentation.ReadyLabel(s_first with { CommonName = " " }, _ => "Ready to sign"));
    }
    [Fact]
    public void Holder_and_organization_are_separate_fields_without_changing_the_shared_expiry()
    {
        var certificate = s_first with { Organization = "Fictional organization with a long name" };
        var wallet = new CardWallet();
        var card = Assert.Single(wallet.Apply([new("USB", SlotState.Card, 1)]));
        Assert.True(wallet.CompleteRead(card, certificate));
        var face = UsbTokenPresentation.Face(wallet.Selected, key => key)!;
        Assert.Equal(certificate.CommonName, face.Holder);
        Assert.Equal(certificate.OrganizationName, face.Organization);
        Assert.DoesNotContain("\n", face.Holder!);
        Assert.Equal(CardExpiry.Of(certificate, null).Date, face.ExpiryDate);
    }

}
