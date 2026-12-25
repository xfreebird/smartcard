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
        static bool IsSafeNet(CertificateSummary c) => c.IsIDPrime || c.IsSafeNetClient;
        var safeNet = selected is null ? card.Certificates.Any(IsSafeNet) : IsSafeNet(selected);
        if (!safeNet && selected?.IsEPass2003 != true && !card.Certificates.Any(c => c.IsEPass2003)) return null;
        return new UsbTokenContent(Math.Max(1, card.Certificates.Count), text("Token_SigningCertificates"),
            selected?.CommonName, selected?.IssuerName, selected is null ? null : Expiry(selected),
            text("Card_LabelIssuer"), text("Card_LabelValidUntil"),
            safeNet ? "THALES" : "FEITIAN", safeNet ? "SafeNet eToken" : "ePass2003",
            safeNet ? "ms-appx:///Assets/SafeNet.png" : "ms-appx:///Assets/EPass2003.png");
    }

    internal static string Fingerprint(string sha256) => $"SHA-256 {sha256[..16]}";

    internal static string MenuLabel(CertificateSummary certificate) =>
        $"{Expiry(certificate)} · {Fingerprint(certificate.Sha256)} · {certificate.CommonName}";

    private static string Expiry(CertificateSummary certificate) =>
        certificate.NotAfter.ToLocalTime().ToString("dd.MM.yyyy", CultureInfo.InvariantCulture);
}
