using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class LegacySignCarouselTests
{
    private static LegacyCertificate Card(string reader, string fixture) =>
        new(reader, Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78"),
            File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "encryption", fixture)), null);

    [Fact]
    public void A_saved_preview_cannot_supply_an_inserted_signer_and_follows_only_its_exact_eid()
    {
        var first = Card("Reader A", "test-signing-only.der");
        var second = Card("Reader B", "test-recipient.der");
        var saved = LegacySignCarousel.Create([], [first.Details, second.Details], null, null);
        Assert.Null(saved.Selected!.Connected);
        Assert.Null(saved.Choice);
        var chosen = LegacySignCarousel.Create([first], [second.Details], first, second.Details);
        Assert.Null(chosen.Selected!.Connected);
        Assert.Equal(second.Sha256, chosen.Choice!.Sha256);
        var ready = LegacySignCarousel.Create([first, second], [second.Details], null, chosen.Choice);
        Assert.Same(second, ready.Selected!.Connected);
        var removed = LegacySignCarousel.Create([first], [second.Details], second, ready.Choice);
        Assert.Null(removed.Selected!.Connected);
        var reinserted = Card("Reader C", "test-recipient.der");
        var moved = LegacySignCarousel.Create([first, reinserted], [second.Details], null, removed.Choice);
        Assert.Same(reinserted, moved.Selected!.Connected);
        var forgotten = LegacySignCarousel.Create([first], [], null, removed.Choice);
        Assert.Null(forgotten.Choice);
        Assert.Same(first, forgotten.Selected!.Connected);
    }

    [Fact]
    public void The_first_of_two_cards_shows_at_once_and_duplicate_eids_keep_the_original_reader()
    {
        var first = Card("Reader A", "test-signing-only.der");
        var duplicate = Card("Reader B", "test-signing-only.der");
        var other = Card("Reader C", "test-recipient.der");
        var multiple = LegacySignCarousel.Create([first, other], [], null, null);
        Assert.Same(first, multiple.Selected!.Connected);
        Assert.Null(multiple.Choice);
        // The signer was unplugged: the next connected card takes its place, with its holder.
        var unplugged = LegacySignCarousel.Create([other], [], first, null);
        Assert.Same(other, unplugged.Selected!.Connected);
        // It comes back: the card on screen stays.
        Assert.Same(other, LegacySignCarousel.Create([first, other], [], unplugged.Selected.Connected, null).Selected!.Connected);
        var same = LegacySignCarousel.Create([first, duplicate], [first.Details, duplicate.Details], duplicate, null);
        Assert.Same(duplicate, Assert.Single(same.Pages).Connected);
        Assert.Same(duplicate, same.Selected!.Connected);
    }

    [Fact]
    public void A_usb_token_cannot_fill_a_saved_eid_page_even_with_the_same_certificate()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        var service = LegacySigningTests.Service(identity, pki, () => new SimulatedEPass2003(identity));
        service.ExperimentalTokens = true;
        var usb = service.Certificates(SimulatedEPass2003.Name);
        var saved = LegacyCardDetails.FromDer(usb[0].Details.ExportDer());
        var pages = LegacySignCarousel.Create(usb, [saved], null, saved);
        Assert.Equal(usb.Count + 1, pages.Pages.Count);
        Assert.Null(pages.Selected!.Connected);
        Assert.False(LegacySigningService.CanManagePin(usb[0]));
    }
}
