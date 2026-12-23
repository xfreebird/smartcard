using System.Globalization;
using MoldSign.Core;

namespace MoldSign.Desktop.Identity;

/// <summary>
/// The one date on a card's face. The document and its signing certificate expire on different days, so the date always
/// says which one it is: the document's while the card's details are known, otherwise the certificate's.
/// </summary>
/// <param name="LabelKey">Localization key of the label.</param>
public sealed record CardExpiry(string LabelKey, string Date)
{
    /// <param name="documentExpiry">YYMMDD from the open details; null when they are not known.</param>
    public static CardExpiry Of(CertificateSummary certificate, string? documentExpiry) => documentExpiry is { Length: > 0 }
        ? new("identity_expiry", IdentityDates.Printed(documentExpiry, expiry: true, separator: " "))
        : new("identity_certificate", certificate.NotAfter.ToLocalTime().ToString("dd MM yyyy", CultureInfo.InvariantCulture));
}
