namespace MoldSign.Core;

/// <summary>Public Sign pages. Only a connected face supplies a signing credential.</summary>
public sealed class LegacySignCarousel
{
    public sealed class Face(LegacyCardDetails details, LegacyCertificate? connected)
    {
        public LegacyCardDetails Details { get; } = details;
        public LegacyCertificate? Connected { get; } = connected;
        internal bool MatchesEid(LegacyCardDetails other) =>
            Connected?.Family == null && SameCertificate(Details, other);

        internal static bool SameCertificate(LegacyCardDetails first, LegacyCardDetails second) =>
            first.Sha256 == second.Sha256 && first.ExportDer().SequenceEqual(second.ExportDer());
    }

    public IReadOnlyList<Face> Pages { get; }
    public Face? Selected { get; }
    public LegacyCardDetails? Choice { get; }

    private LegacySignCarousel(List<Face> pages, Face? selected, LegacyCardDetails? choice)
    {
        Pages = pages.AsReadOnly();
        Selected = selected;
        Choice = choice;
    }

    public static LegacySignCarousel Create(IReadOnlyList<LegacyCertificate> choices,
        IReadOnlyList<LegacyCardDetails>? saved, LegacyCertificate? previous, LegacyCardDetails? choice)
    {
        // Keep the selected reader when two report the same eID. USB choices
        // always remain distinct by reader and PIN role, even with identical DER.
        var pages = new List<Face>();
        foreach (var live in choices)
        {
            var duplicate = live.Family == null ? pages.FindIndex(page => page.MatchesEid(live.Details)) : -1;
            if (duplicate < 0) pages.Add(new Face(live.Details, live));
            else if (live.Reader == previous?.Reader) pages[duplicate] = new Face(live.Details, live);
        }
        var connectedCount = pages.Count;
        if (saved != null)
            foreach (var registration in saved)
                if (!pages.Any(page => page.MatchesEid(registration))) pages.Add(new Face(registration, null));
        Face? current = null;

        // Follow only an explicit eID choice to a different reader. Never keep
        // a stale saved record when it is neither registered nor connected.
        if (choice is { } preferred)
        {
            current = pages.Find(page => page.MatchesEid(preferred));
            choice = current?.Details;
        }
        else if (previous != null)
        {
            var matches = pages.FindAll(page => page.Connected is { } live &&
                live.Reader == previous.Reader && live.Family == previous.Family &&
                live.UsesSignaturePin == previous.UsesSignaturePin && Face.SameCertificate(page.Details, previous.Details));
            if (matches.Count == 1) current = matches[0];
            if (current == null && previous.Family == null)
                current = pages.Find(page => page.Connected == null && page.MatchesEid(previous.Details));
        }
        // Show the first connected card at once, as the other apps do, also after the one before it was
        // unplugged: what is on screen is what signs, never a device without a holder. Only a token with
        // several certificates still needs a deliberate choice.
        current ??= connectedCount == 0 ? pages.FirstOrDefault()
            : pages.Take(connectedCount).FirstOrDefault(page =>
                pages.Count(other => other.Connected?.Reader == page.Connected!.Reader) == 1);
        return new(pages, current, choice);
    }
}
