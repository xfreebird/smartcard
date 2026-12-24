using MoldSign.Core;
using MoldSign.Desktop.Identity;

namespace MoldSign.App.Presentation;

internal enum PhoneDetailsAction { Unavailable, View, Unlock, Import }

/// <summary>The disclosure belongs to a specific card on one live phone connection.</summary>
internal sealed record PhoneDetailsOffer(PhoneIdentityPreview.Card Card, PhoneDetailsAction Action, bool Busy)
{
    internal static PhoneDetailsOffer? For(PhoneIdentityPreview preview, CertificateSummary displayed, bool hasSavedCopy)
    {
        if (preview.Selected is not { } selected || displayed.Der.Length == 0 ||
            !selected.Certificate.Der.AsSpan().SequenceEqual(displayed.Der)) return null;
        var action = preview.Document is not null ? PhoneDetailsAction.View
            : hasSavedCopy ? PhoneDetailsAction.Unlock
            : selected.SupportsImport ? PhoneDetailsAction.Import : PhoneDetailsAction.Unavailable;
        return new(selected, action, preview.Busy);
    }

    // Never send a request to a phone automatically. A declined local unlock is retried only by the user.
    internal bool CanAutoUnlock(PhoneIdentityPreview preview, bool foreground, bool idle) =>
        foreground && idle && !Busy && Action == PhoneDetailsAction.Unlock &&
        ReferenceEquals(preview.Selected, Card) && preview.ShouldAutoUnlock && !preview.Busy && preview.Document is null;
}
