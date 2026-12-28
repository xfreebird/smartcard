using System.Globalization;
using MoldSign.App.Controls;
using MoldSign.Core;

namespace MoldSign.App.Presentation;

/// <summary>One token face for the tray and the main window. The token has no eID document details.</summary>
internal static class UsbTokenPresentation
{
    internal static UsbTokenContent? Face(WalletCard? card, Func<string, string> text)
    {
        if (card is null) return null;
        var selected = card.Certificate;
        // Before selection all choices have the same physical source. Never infer it from the issuer or reader text.
        var source = selected ?? card.Certificates.FirstOrDefault();
        if (source is not { IsUsbToken: true }) return null;
        (string Brand, string Product, string? Image) face = source switch
        {
            { IsCryptoMateClient: true } => ("ACS", "CryptoMate64", null),
            { IsIDPrime: true } or { IsSafeNetClient: true } => ("THALES", "SafeNet eToken", "ms-appx:///Assets/SafeNet.png"),
            { IsEPass2003: true } => ("FEITIAN", "ePass2003", "ms-appx:///Assets/EPass2003.png"),
            _ => throw new InvalidOperationException("Unknown USB token family."),
        };
        return new UsbTokenContent(Math.Max(1, card.Certificates.Count), text("Token_SigningCertificates"),
            selected is null ? null : string.Join("\n", new[] { selected.CommonName, selected.OrganizationName }.Where(x => !string.IsNullOrEmpty(x))), selected?.IssuerName, selected is null ? null : Expiry(selected),
            text("Card_LabelIssuer"), text("Card_LabelValidUntil"), face.Brand, face.Product, face.Image);
    }

    internal static string Fingerprint(string sha256) => $"SHA-256 {sha256[..16]}";

    internal static string MenuLabel(CertificateSummary certificate) =>
        $"{Expiry(certificate)} · {Fingerprint(certificate.Sha256)} · {certificate.CommonName}" + (certificate.OrganizationName is { } company ? $" · {company}" : "");

    private static string Expiry(CertificateSummary certificate) =>
        certificate.NotAfter.ToLocalTime().ToString("dd.MM.yyyy", CultureInfo.InvariantCulture);
}
