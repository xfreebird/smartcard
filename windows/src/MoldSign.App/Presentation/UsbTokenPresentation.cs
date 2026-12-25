using System.Globalization;
using MoldSign.App.Controls;
using MoldSign.Core;

namespace MoldSign.App.Presentation;

/// <summary>One token face for the tray and the main window. The token has no eID document details.</summary>
internal static class UsbTokenPresentation
{
    internal static UsbTokenContent? Face(WalletCard? card, Func<string, string> text)
    {
        if (card is null || !(card.Certificate?.IsEPass2003 == true || card.Certificates.Any(c => c.IsEPass2003)))
            return null;
        var selected = card.Certificate;
        return new UsbTokenContent(Math.Max(1, card.Certificates.Count), text("Token_SigningCertificates"),
            selected?.CommonName, selected?.IssuerName, selected is null ? null : Expiry(selected),
            text("Card_LabelIssuer"), text("Card_LabelValidUntil"));
    }

    internal static string Fingerprint(string sha256) => $"SHA-256 {sha256[..16]}";

    internal static string MenuLabel(CertificateSummary certificate) =>
        $"{Expiry(certificate)} · {Fingerprint(certificate.Sha256)} · {certificate.CommonName}";

    private static string Expiry(CertificateSummary certificate) =>
        certificate.NotAfter.ToLocalTime().ToString("dd.MM.yyyy", CultureInfo.InvariantCulture);
}
