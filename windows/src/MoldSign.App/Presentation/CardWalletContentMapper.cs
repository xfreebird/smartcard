using MoldSign.App.Controls;
using MoldSign.App.Services;
using MoldSign.Desktop;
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
            ? Choices(card, c => state.SelectCertificate(card, c.Sha256))
            : [],
    };

    internal static CardWalletContent ForSign(AppState state, SignCarousel carousel,
        Action<MoldSign.Core.WalletCard, MoldSign.Core.CertificateSummary> choose)
    {
        if (carousel.Cards.Count == 0) return From(state) with { Certificates = [] }; // Keep only the empty/error instructions.
        var count = carousel.Cards.Count;
        var items = carousel.Cards.Select((page, i) => page.Connected is { } slot
            ? From(state.WalletItems.First(item => item.Card == slot), i + 1, count, state.IsBusy, i == carousel.Index)
            : Saved(page.Certificate!, i + 1, count, i == carousel.Index)).ToArray();
        var menuSlot = carousel.CertificateMenuSlot(state.SelectedCard);
        return new(items, carousel.Index, state.IsBusy, Loc.Get("Wallet_Previous"), Loc.Get("Wallet_Next"),
            items[carousel.Index].StatusText)
        {
            CertificatePrompt = Loc.Get("Token_ChooseCertificate"),
            Certificates = menuSlot is null ? [] : Choices(menuSlot, certificate => choose(menuSlot, certificate)),
        };
    }

    private static CertificateChoice[] Choices(MoldSign.Core.WalletCard card, Action<MoldSign.Core.CertificateSummary> select) =>
        card.Certificates.Select(certificate => new CertificateChoice(UsbTokenPresentation.MenuLabel(certificate),
            CertificateFingerprint.TwoLines(certificate.Sha256), CertificateFingerprint.Labelled(certificate.Sha256),
            certificate.Sha256 == card.Certificate?.Sha256, () => select(certificate))).ToArray();

    private static IdentityCardContent Saved(MoldSign.Core.CertificateSummary certificate, int index, int count, bool selected)
    {
        var (surname, given) = certificate.NameParts();
        // The photo and the document's date only while the person's confirmation for exactly this card holds.
        var (portrait, documentExpiry) = App.Current.Services.OpenSavedFace(certificate);
        var expiry = CardExpiry.Of(certificate, documentExpiry);
        var status = Loc.Get("HomeCardSaved");
        return new IdentityCardContent
        {
            IsCard = true, IsSelected = selected, Surname = surname, GivenNames = given, ValidUntil = expiry.Date,
            Issuer = certificate.IssuerName, HueOffset = CardArt.HueOffset(certificate.Sha1), Labels = Labels(expiry, certificate.IsRomanianCEI),
            IsRomanian = certificate.IsRomanianCEI,
            Portrait = portrait, Tone = CardStatusTone.Saved, StatusText = status,
            AccessibilityLabel = Loc.Format("Wallet_CardName", certificate.CommonName,
                $"{Loc.Get(expiry.LabelKey)} {expiry.Date}", index, count) + ", " + status,
        };
    }

    internal static IdentityCardContent From(WalletCardItem item, int index, int count, bool busy, bool? selected = null)
    {
        var active = selected ?? item.IsSelected;
        var certificate = item.Certificate;
        var token = UsbTokenPresentation.Face(item.Card, Loc.Get);
        var tone = item.Problem is not null ? CardStatusTone.Error
            : busy && active ? CardStatusTone.Busy
            : certificate is null ? CardStatusTone.Reading : CardStatusTone.Ready;
        if (token is not null)
        {
            var status = item.Problem is { } error ? AppState.ErrorText(error)
                : Loc.Get(tone == CardStatusTone.Busy ? "Light_Busy"
                    : certificate is null ? "Token_ChooseCertificate" : "Wallet_StatusReady");
            var description = certificate is null
                ? $"{token.CountLabel} {token.CertificateCount}"
                : $"{certificate.SigningLabel}, {token.IssuerLabel} {token.Issuer}";
            return new IdentityCardContent
            {
                Token = token, IsCard = true, Reader = item.Reader, IsSelected = active,
                Tone = tone, StatusText = status,
                AccessibilityLabel = $"{token.Brand} {token.Product}, {item.Reader}, {description}, {status}",
            };
        }
        var (surname, given) = certificate?.NameParts() ?? ("", "");
        var expiry = certificate is null ? null : CardExpiry.Of(certificate, App.Current.Services?.DocumentExpiryFor(item.Reader, certificate));
        var used = active && count > 1;
        return new IdentityCardContent
        {
            IsCard = item.Kind == WalletItemKind.Card,
            IsErrorPlaceholder = item.Kind == WalletItemKind.MuteCard,
            Reader = item.Reader, Surname = certificate is null ? null : surname,
            GivenNames = certificate is null ? null : given,
            ValidUntil = expiry?.Date,
            Portrait = App.Current.Services?.PortraitFor(item.Reader, certificate),
            Issuer = certificate?.IssuerName, HueOffset = CardArt.HueOffset(certificate?.Sha1),
            Tone = tone, IsSelected = active, UsedForSigning = used,
            StatusText = item.Problem is { } problem ? AppState.ErrorText(problem)
                : Loc.Get(tone == CardStatusTone.Busy ? "Light_Busy" : tone == CardStatusTone.Reading ? "Light_Reading"
                    : used ? "Wallet_UsedForSigning" : "Wallet_StatusReady"),
            AccessibilityLabel = item.AccessibleName(index, Math.Max(1, count), expiry),
            PlaceholderGlyph = item.PlaceholderGlyph, PlaceholderTitle = item.PlaceholderTitle,
            PlaceholderMessage = item.PlaceholderMessage,
            IsRomanian = certificate?.IsRomanianCEI == true,
            Labels = Labels(expiry, certificate?.IsRomanianCEI == true),
        };
    }

    /// <summary>The card a paired phone signs with (spec/phone-signer.md): the same face, named after the phone.</summary>
    internal static IdentityCardContent FromPhone(MoldSign.Core.CertificateSummary certificate, string phone, bool connected,
        MoldSign.Core.TokenFamily? family = null)
    {
        if (family is { } known)
        {
            var token = UsbTokenPresentation.FromPhone(certificate, known, Loc.Get);
            return new IdentityCardContent
            {
                Token = token, IsCard = true, Reader = phone, IsSelected = true,
                Tone = connected ? CardStatusTone.Ready : CardStatusTone.Reading,
                StatusText = connected ? Loc.Get("Wallet_StatusReady") : phone,
                AccessibilityLabel = $"{token.Brand} {token.Product}, {certificate.SigningLabel}, {phone}",
            };
        }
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

    private static IdentityCardLabels Labels(CardExpiry? expiry, bool romanian = false) => new(
        romanian ? "ROMÂNIA" : Loc.Get("Card_CountryPrimary"), romanian ? "ROMANIA" : Loc.Get("Card_CountrySecondary"),
        romanian ? "CARTE ELECTRONICĂ" : Loc.Get("Card_TypePrimary"), romanian ? "ELECTRONIC ID" : Loc.Get("Card_TypeSecondary"),
        Loc.Get("Card_LabelSurname"),
        Loc.Get("Card_LabelGivenNames"), Loc.Get(expiry?.LabelKey ?? "identity_certificate"), Loc.Get("Card_LabelIssuer"));
}
