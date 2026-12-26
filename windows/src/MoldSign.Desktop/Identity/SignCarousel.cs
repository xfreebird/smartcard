using MoldSign.Core;

namespace MoldSign.Desktop.Identity;

/// <summary>One Sign page. A saved face has no reader, PIN, portrait or authority to sign.</summary>
public sealed record SignCard(WalletCard? Connected, CertificateSummary? Certificate)
{
    public bool CanSignWith(WalletCard? current) => Connected is { Certificate: not null, Problem: null }
        && ReferenceEquals(Connected, current);

    internal bool Matches(CertificateSummary certificate) => Certificate is { } shown
        && string.Equals(shown.Sha1, certificate.Sha1, StringComparison.OrdinalIgnoreCase)
        && shown.Der.AsSpan().SequenceEqual(certificate.Der);
}

/// <summary>A snapshot for Sign only. Browsing saved certificates never changes the reader wallet.</summary>
public sealed record SignCarousel(IReadOnlyList<SignCard> Cards, int Index, CertificateSummary? Choice = null)
{
    public SignCard? Selected => Index >= 0 ? Cards[Index] : null;

    /// <summary>The live slot whose certificates Sign may offer: never a saved face, a failed slot or a replaced snapshot.</summary>
    public WalletCard? CertificateMenuSlot(WalletCard? current) =>
        Selected?.Connected is { Problem: null, Certificates.Count: > 1 } slot && ReferenceEquals(slot, current) ? slot : null;

    public static SignCarousel Create(IEnumerable<WalletCard> connected, IEnumerable<CertificateSummary> saved,
                                      string? selectedReader, CertificateSummary? choice)
    {
        var cards = new List<SignCard>();
        foreach (var slot in connected)
        {
            // Reading and failed slots have no certificate yet. Keep them distinct by reader.
            var index = slot.Certificate is { } certificate ? cards.FindIndex(card => card.Matches(certificate)) : -1;
            if (index < 0) cards.Add(new(slot, slot.Certificate));
            else if (slot.Reader == selectedReader) cards[index] = new(slot, slot.Certificate);
        }
        foreach (var certificate in saved)
            if (!cards.Any(card => card.Matches(certificate))) cards.Add(new(null, certificate));

        // An explicit choice survives removal and reinsertion on a different reader. Drop it only
        // when the identity is neither inserted nor registered. A default page is never a choice.
        var preferred = choice is null ? -1 : cards.FindIndex(card => card.Matches(choice));
        if (preferred >= 0) return new(cards, preferred, cards[preferred].Certificate);
        var selected = cards.FindIndex(card => card.Connected is { } slot && slot.Reader == selectedReader);
        return new(cards, selected < 0 && cards.Count > 0 ? 0 : selected);
    }
}
