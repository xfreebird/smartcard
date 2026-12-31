using MoldSign.App.Controls;
using MoldSign.Core;
using MoldSign.Desktop;
using MoldSign.Desktop.Identity;

namespace MoldSign.App.Presentation;

/// <summary>One token face for the tray and the main window. The token has no eID document details.</summary>
internal static partial class UsbTokenPresentation
{
    internal static UsbTokenContent? Face(WalletCard? card, Func<string, string> text)
    {
        if (card is null) return null;
        var selected = card.Certificate;
        // Before selection all choices have the same physical source. Never infer it from the issuer or reader text.
        var source = selected ?? card.Certificates.FirstOrDefault();
        if (source is not { IsUsbToken: true }) return null;
        var face = Family(source);
        return new UsbTokenContent(Math.Max(1, card.Certificates.Count), text("Token_SigningCertificates"),
            selected?.CommonName, selected?.IssuerName, selected is null ? null : Expiry(selected),
            text("Card_LabelIssuer"), text("Card_LabelValidUntil"), face.Brand, face.Product, face.Image, selected?.OrganizationName);
    }

    /// <summary>A token in a paired phone. Its certificate carries no driver of this computer, so the phone names the family.</summary>
    internal static UsbTokenContent FromPhone(CertificateSummary certificate, TokenFamily family, Func<string, string> text)
    {
        var (brand, product, image) = Family(family);
        return new UsbTokenContent(1, text("Token_SigningCertificates"), certificate.CommonName, certificate.IssuerName, Expiry(certificate),
            text("Card_LabelIssuer"), text("Card_LabelValidUntil"), brand, product, image, certificate.OrganizationName);
    }

    private static (string Brand, string Product, string? Image) Family(TokenFamily family) => family switch
    {
        TokenFamily.CryptoMate64 => ("ACS", "CryptoMate64", null),
        TokenFamily.IdPrime or TokenFamily.SafeNetJava => ("THALES", "SafeNet eToken", "ms-appx:///Assets/SafeNet.png"),
        TokenFamily.EPass2003 => ("FEITIAN", "ePass2003", "ms-appx:///Assets/EPass2003.png"),
        _ => throw new InvalidOperationException("Unknown USB token family."),
    };

    private static (string Brand, string Product, string? Image) Family(CertificateSummary source) => source switch
    {
        { IsCryptoMateClient: true } => Family(TokenFamily.CryptoMate64),
        { IsIDPrime: true } or { IsSafeNetClient: true } => Family(TokenFamily.IdPrime),
        { IsEPass2003: true } => Family(TokenFamily.EPass2003),
        _ => throw new InvalidOperationException("Unknown USB token family."),
    };

    internal static string MenuLabel(CertificateSummary certificate) =>
        $"{Expiry(certificate)} · {CertificateFingerprint.Short(certificate.Sha256)} · {certificate.CommonName}" + (certificate.OrganizationName is { } company ? $" · {company}" : "");

    internal static string ReadyLabel(CertificateSummary certificate, Func<string, string> text) =>
        string.IsNullOrWhiteSpace(certificate.CommonName) ? text("Wallet_StatusReady")
            : $"{text("Wallet_StatusReady")} · {certificate.CommonName}";

    internal static string Expiry(CertificateSummary certificate) => CardExpiry.Of(certificate, null).Date;
}
