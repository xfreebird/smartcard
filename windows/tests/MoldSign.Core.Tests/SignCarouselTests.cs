using MoldSign.Desktop.Identity;

namespace MoldSign.Core.Tests;

public sealed class SignCarouselTests
{
    private static CertificateSummary First => DemoIdentity.Certificate() with { Der = [1, 2] };
    private static CertificateSummary Second => DemoIdentity.Certificate("2") with { Der = [3, 4] };

    [Fact]
    public void No_cards_preserves_the_empty_reader_instructions()
    {
        var pages = SignCarousel.Create([], [], null, null);
        Assert.Empty(pages.Cards);
        Assert.Null(pages.Selected);
    }

    [Fact]
    public void Without_a_reader_the_first_registered_certificate_is_only_a_preview()
    {
        var pages = SignCarousel.Create([], [First, Second], null, null);
        Assert.Equal(2, pages.Cards.Count);
        Assert.Equal(0, pages.Index);
        Assert.Null(pages.Selected!.Connected);
        Assert.False(pages.Selected.CanSignWith(null));
    }

    [Fact]
    public void One_face_per_certificate_keeps_the_selected_reader_when_two_report_the_same_card()
    {
        var original = new WalletCard("A", 1, 1, First);
        var selected = new WalletCard("B", 3, 7, First);
        var pages = SignCarousel.Create([original, selected], [First, Second, First], "B", null);
        Assert.Equal(2, pages.Cards.Count);
        Assert.Same(selected, pages.Selected!.Connected);
        Assert.True(pages.Selected.CanSignWith(selected));
        Assert.False(pages.Selected.CanSignWith(original));
    }

    [Fact]
    public void A_preview_cannot_sign_with_the_selected_reader_or_a_replacement_with_the_same_account_name()
    {
        var original = new WalletCard("A", 1, 1, First);
        var other = new WalletCard("B", 1, 2, Second with { Der = [5] });
        var page = SignCarousel.Create([original, other], [First, Second], "A", Second).Selected!;
        Assert.Null(page.Connected);
        Assert.False(page.CanSignWith(original));
        Assert.False(page.CanSignWith(other));
    }

    [Fact]
    public void Only_an_exact_reinsertion_can_replace_a_preview_and_a_swap_invalidates_the_snapshot()
    {
        var current = new WalletCard("A", 1, 1, First);
        var reading = new WalletCard("B", 3, 2);
        var pages = SignCarousel.Create([current, reading], [Second], "A", Second);
        Assert.Equal(2, pages.Index);
        Assert.False(pages.Selected!.CanSignWith(current));
        var inserted = reading with { Certificate = Second };
        pages = SignCarousel.Create([current, inserted], [Second], "A", Second);
        Assert.Equal(1, pages.Index);
        Assert.True(pages.Selected!.CanSignWith(inserted));
        Assert.False(pages.Selected.CanSignWith(current));
        Assert.False(pages.Selected.CanSignWith(inserted with { Generation = 4, Certificate = First }));
    }

    [Fact]
    public void A_saved_choice_survives_insertion_then_removal_while_another_reader_is_ready()
    {
        var a = new WalletCard("A", 1, 1, First);
        var b = new WalletCard("B", 1, 2, Second);
        var saved = SignCarousel.Create([a], [Second], "A", Second);
        var inserted = SignCarousel.Create([a, b], [Second], "A", saved.Choice);
        Assert.True(inserted.Selected!.CanSignWith(b));
        var removed = SignCarousel.Create([a], [Second], "A", inserted.Choice);
        Assert.Equal(Second.Sha1, removed.Selected!.Certificate!.Sha1);
        Assert.Null(removed.Selected.Connected);
        Assert.False(removed.Selected.CanSignWith(a));
        var switched = SignCarousel.Create([a, b], [Second], "A", First);
        Assert.True(switched.Selected!.CanSignWith(a));
        Assert.Null(SignCarousel.Create([a], [], "A", removed.Choice).Choice);
    }

    [Fact]
    public void A_forgotten_preview_never_reuses_cached_details_and_each_pending_reader_stays_visible()
    {
        var slots = new[] { new WalletCard("A", 1, 1), new WalletCard("B", 1, 2) };
        var pages = SignCarousel.Create(slots, [], "B", Second);
        Assert.Equal(2, pages.Cards.Count);
        Assert.Same(slots[1], pages.Selected!.Connected);
        Assert.Null(pages.Selected.Certificate);
        Assert.False(pages.Selected.CanSignWith(slots[1]));
    }
}
