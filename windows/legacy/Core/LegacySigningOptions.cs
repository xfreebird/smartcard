using System.Collections.ObjectModel;

namespace MoldSign.Core;

public enum LegacySignatureFormat { PadesT, XadesBes, XadesT, XadesC }

public sealed record LegacySigningOptions(
    LegacySignatureFormat Format = LegacySignatureFormat.PadesT,
    XadesPackaging Packaging = XadesPackaging.Detached,
    PdfStampPlacement? Stamp = null,
    PdfSignatureReason? Reason = null)
{
    internal bool UsesMpassSac { get; init; }
    // A placement can refer to mutable editor collections even though it is a record.
    internal LegacySigningOptions Freeze()
    {
        if (Format is not (LegacySignatureFormat.PadesT or LegacySignatureFormat.XadesBes
            or LegacySignatureFormat.XadesT or LegacySignatureFormat.XadesC))
            throw new ArgumentOutOfRangeException(nameof(Format));
        if (Packaging is not (XadesPackaging.Detached or XadesPackaging.Enveloping))
            throw new ArgumentOutOfRangeException(nameof(Packaging));
        if (Stamp is null) return this;
        if (Format != LegacySignatureFormat.PadesT)
            throw new ArgumentException("A visible PDF stamp requires a PDF signature.", nameof(Stamp));
        return this with
        {
            Stamp = Stamp with
            {
                OtherPages = Stamp.OtherPages is { } pages ? Array.AsReadOnly(pages.ToArray()) : null,
                PagePlaces = Stamp.PagePlaces is { } places
                    ? new ReadOnlyDictionary<int, PdfStampRect>(places.ToDictionary(p => p.Key, p => p.Value)) : null
            }
        };
    }
}
