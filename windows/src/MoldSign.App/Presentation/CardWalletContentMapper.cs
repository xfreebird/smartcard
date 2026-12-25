using MoldSign.App.Controls;
using MoldSign.App.Services;
using MoldSign.Desktop.Identity;

namespace MoldSign.App.Presentation;

internal static class CardWalletContentMapper
{
    internal static CardWalletContent From(AppState state) => new(
        state.WalletItems.Select((item, index) => From(item, index + 1, state.CardCount, state.IsBusy)).ToArray(),
        state.SelectedIndex, state.IsBusy, Loc.Get("Wallet_Previous"), Loc.Get("Wallet_Next"), Loc.Get("Wallet_UsedForSigning"))
    {
        CertificatePrompt = Loc.Get("Token_ChooseCertificate"),
        Certificates = state.SelectedItem?.Card is { Certificates.Count: > 1, Problem: null } card
            ? card.Certificates.Select(certificate =>
            {
                var hash = certificate.Sha256;
                var label = $"SHA-256 {hash[..16]} · {certificate.NotBefore:yyyy-MM-dd} – {certificate.NotAfter:yyyy-MM-dd} · {certificate.CommonName}";
                return new CertificateChoice(label, hash, hash == card.Certificate?.Sha256,
                    () => state.SelectCertificate(card, hash));
            }).ToArray()
            : [],
    };

    internal static IdentityCardContent From(WalletCardItem item, int index, int count, bool busy)
    {
        var certificate = item.Certificate;
        var needsSelection = item.Card?.NeedsSelection == true;
        var (surname, given) = certificate?.NameParts() ?? ("", "");
        var expiry = certificate is null ? null : CardExpiry.Of(certificate, App.Current.Services?.DocumentExpiryFor(item.Reader, certificate));
        var tone = item.Problem is not null ? CardStatusTone.Error
            : busy && item.IsSelected ? CardStatusTone.Busy
            : certificate is null ? CardStatusTone.Reading : CardStatusTone.Ready;
        var used = item.IsSelected && count > 1 && !needsSelection;
        return new IdentityCardContent
        {
            IsCard = item.Kind == WalletItemKind.Card,
            IsErrorPlaceholder = item.Kind == WalletItemKind.MuteCard,
            Reader = item.Reader, Surname = needsSelection ? "ePass2003" : certificate is null ? null : surname,
            GivenNames = certificate is null ? null : given,
            ValidUntil = expiry?.Date,
            Portrait = App.Current.Services?.PortraitFor(item.Reader, certificate),
            Issuer = certificate?.IssuerName, HueOffset = CardArt.HueOffset(certificate?.Sha1),
            Tone = tone, IsSelected = item.IsSelected, UsedForSigning = used,
            StatusText = item.Problem is { } problem ? AppState.ErrorText(problem)
                : needsSelection ? Loc.Get("Token_ChooseCertificate")
                : Loc.Get(tone == CardStatusTone.Busy ? "Light_Busy" : tone == CardStatusTone.Reading ? "Light_Reading"
                    : used ? "Wallet_UsedForSigning" : "Wallet_StatusReady"),
            AccessibilityLabel = item.AccessibleName(index, Math.Max(1, count), expiry),
            PlaceholderGlyph = item.PlaceholderGlyph, PlaceholderTitle = item.PlaceholderTitle,
            PlaceholderMessage = item.PlaceholderMessage,
            Labels = Labels(expiry),
        };
    }

    /// <summary>The card a paired phone signs with (spec/phone-signer.md): the same face, named after the phone.</summary>
    internal static IdentityCardContent FromPhone(MoldSign.Core.CertificateSummary certificate, string phone, bool connected)
    {
        var (surname, given) = certificate.NameParts();
        var expiry = CardExpiry.Of(certificate, App.Current.Services.DocumentExpiryFor(null, certificate));
        return new IdentityCardContent
        {
            IsCard = true, Surname = surname, GivenNames = given,
            ValidUntil = expiry.Date,
            Portrait = App.Current.Services.PortraitFor(null, certificate),
            Issuer = certificate.IssuerName, HueOffset = CardArt.HueOffset(certificate.Sha1),
            Tone = connected ? CardStatusTone.Ready : CardStatusTone.Reading, IsSelected = true, StatusText = phone,
            AccessibilityLabel = $"{certificate.CommonName}, {phone}", Labels = Labels(expiry),
        };
    }

    private static IdentityCardLabels Labels(CardExpiry? expiry) => new(Loc.Get("Card_CountryPrimary"), Loc.Get("Card_CountrySecondary"),
        Loc.Get("Card_TypePrimary"), Loc.Get("Card_TypeSecondary"), Loc.Get("Card_LabelSurname"),
        Loc.Get("Card_LabelGivenNames"), Loc.Get(expiry?.LabelKey ?? "identity_certificate"), Loc.Get("Card_LabelIssuer"));
}
