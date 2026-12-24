using System.Text;
using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>
/// What the Windows app remembers and decides around a stamp (spec/pdf/visible-signature.md, "Reason, pages,
/// picture"): the last choices, the reason picker, the page list and the wording of a refused PDF.
/// </summary>
public sealed class StampPreferencesTests : IDisposable
{
    private static readonly byte[] Picture = "<svg viewBox='0 0 2 2'><rect width='2' height='1' fill='#0046ae'/></svg>"u8.ToArray();

    private readonly string _folder = Directory.CreateTempSubdirectory("esemnbun-stamp-").FullName;
    private string PictureFile => Path.Combine(_folder, StampPreferences.PictureFileName);

    public void Dispose() => Directory.Delete(_folder, recursive: true);

    private sealed class AppLikePreferences : DesktopPreferences
    {
        public bool BrowserStampsEnabled { get; set; }
    }

    [Fact]
    public void A_first_stamp_is_the_standard_one()
    {
        var stamp = new StampPreferences(new DesktopPreferences(), PictureFile);
        Assert.Equal(PdfSignatureReason.Standard, stamp.Reason);
        Assert.Equal(PdfStampEmblem.CoatOfArms, stamp.Emblem);
        Assert.True(stamp.ShowsAppName);
        Assert.Null(stamp.PictureFile);
        Assert.Equal(new PdfStampPlacement(Reason: PdfSignatureReason.Standard), stamp.NewStamp());
    }

    [Fact]
    public void The_last_choices_are_saved_with_the_settings_and_offered_next_time()
    {
        var path = Path.Combine(_folder, "settings.json");
        var store = new DesktopPreferenceStore(path);
        var preferences = new AppLikePreferences { BrowserStampsEnabled = true };
        new StampPreferences(preferences, PictureFile).Remember(new PdfStampPlacement(
            Page: 3, AllPages: true, Reason: PdfSignatureReason.Custom("Verificat"), Emblem: PdfStampEmblem.Svg(Picture), ShowsAppName: false));
        store.Save(preferences);

        var loaded = store.Load<AppLikePreferences>();
        Assert.True(loaded.BrowserStampsEnabled);
        var next = new StampPreferences(loaded, PictureFile).NewStamp();
        // The look is remembered; the page and the scope belong to the document.
        Assert.Equal(new PdfStampPlacement(Reason: PdfSignatureReason.Custom("Verificat"), Emblem: PdfStampEmblem.Svg(Picture), ShowsAppName: false), next);
        // The picture is the app's own copy, not a path to the chosen file.
        Assert.Equal(Picture, File.ReadAllBytes(PictureFile));
        Assert.DoesNotContain("svg viewBox", File.ReadAllText(path), StringComparison.Ordinal);
    }

    [Theory]
    [InlineData("approved")]
    [InlineData("endorsed")]
    [InlineData("standard")]
    [InlineData("custom:Pentru conformitate")]
    public void The_reason_round_trips_as_its_stored_value(string stored)
    {
        var preferences = new DesktopPreferences();
        var stamp = new StampPreferences(preferences, PictureFile) { Reason = PdfSignatureReason.FromStoredValue(stored) };
        Assert.Equal(stored, preferences.SignatureReason);
        Assert.Equal(PdfSignatureReason.FromStoredValue(stored), stamp.Reason);
    }

    [Fact]
    public void No_picture_and_the_coat_of_arms_are_remembered_without_a_file()
    {
        var preferences = new DesktopPreferences();
        var stamp = new StampPreferences(preferences, PictureFile);
        stamp.Remember(new PdfStampPlacement(Emblem: PdfStampEmblem.None));
        Assert.Equal(PdfStampEmblem.None, stamp.Emblem);
        stamp.Remember(new PdfStampPlacement());
        Assert.Equal(PdfStampEmblem.CoatOfArms, stamp.Emblem);
        Assert.False(File.Exists(PictureFile));
    }

    [Fact]
    public void A_saved_picture_that_is_gone_or_spoiled_falls_back_to_the_coat_of_arms()
    {
        var preferences = new DesktopPreferences();
        var stamp = new StampPreferences(preferences, PictureFile);
        stamp.Remember(new PdfStampPlacement(Emblem: PdfStampEmblem.Svg(Picture)));
        Assert.Equal(PdfStampEmblem.Svg(Picture), stamp.Emblem);
        File.WriteAllText(PictureFile, "not a drawing");
        Assert.Equal(PdfStampEmblem.CoatOfArms, stamp.Emblem);
        File.Delete(PictureFile);
        Assert.Equal(PdfStampEmblem.CoatOfArms, stamp.Emblem);
        Assert.Null(stamp.PictureFile);
    }

    [Fact]
    public void A_website_stamp_starts_without_a_reason_and_leaves_the_saved_one_alone()
    {
        var preferences = new DesktopPreferences();
        var stamp = new StampPreferences(preferences, PictureFile) { Reason = PdfSignatureReason.Approved, ShowsAppName = false };
        var website = stamp.NewStamp(website: true);
        Assert.Null(website.Reason);
        Assert.False(website.ShowsAppName);
        stamp.Remember(website with { ShowsAppName = true });
        Assert.Equal(PdfSignatureReason.Approved, stamp.Reason);
        Assert.True(stamp.ShowsAppName);
        // A reason chosen in the editor is the person's last choice wherever it was made.
        stamp.Remember(website with { Reason = PdfSignatureReason.Endorsed });
        Assert.Equal(PdfSignatureReason.Endorsed, stamp.Reason);
    }

    [Fact]
    public void A_picture_file_is_measured_before_it_is_read_and_checked_before_it_is_kept()
    {
        var good = Path.Combine(_folder, "good.svg");
        File.WriteAllBytes(good, Picture);
        Assert.Equal(Picture, StampPreferences.ReadPicture(good));

        var large = Path.Combine(_folder, "large.svg");
        File.WriteAllBytes(large, [.. "<svg viewBox='0 0 2 2'>"u8, .. Enumerable.Repeat((byte)' ', StampPreferences.MaximumPictureBytes), .. "<rect width='1' height='1'/></svg>"u8]);
        Assert.Null(StampPreferences.ReadPicture(large));

        var limit = Path.Combine(_folder, "limit.svg");
        byte[] head = [.. "<svg viewBox='0 0 2 2'>"u8], tail = [.. "<rect width='1' height='1'/></svg>"u8];
        File.WriteAllBytes(limit, [.. head, .. Enumerable.Repeat((byte)' ', StampPreferences.MaximumPictureBytes - head.Length - tail.Length), .. tail]);
        Assert.Equal(StampPreferences.MaximumPictureBytes, StampPreferences.ReadPicture(limit)?.Length);

        var text = Path.Combine(_folder, "text.svg");
        File.WriteAllText(text, "<svg viewBox='0 0 2 2'><text>Nume</text></svg>");
        Assert.Null(StampPreferences.ReadPicture(text));
        var empty = Path.Combine(_folder, "empty.svg");
        File.WriteAllBytes(empty, []);
        Assert.Null(StampPreferences.ReadPicture(empty));
        Assert.Null(StampPreferences.ReadPicture(Path.Combine(_folder, "missing.svg")));
        Assert.Null(StampPreferences.ReadPicture(_folder));
    }

    [Fact]
    public void The_reason_picker_has_three_presets_and_the_persons_own_words()
    {
        Assert.Equal(SignatureReasonChoice.Standard, SignatureReasonChoice.Index(null));
        Assert.Equal(SignatureReasonChoice.Standard, SignatureReasonChoice.Index(PdfSignatureReason.Standard));
        Assert.Equal(SignatureReasonChoice.Approved, SignatureReasonChoice.Index(PdfSignatureReason.Approved));
        Assert.Equal(SignatureReasonChoice.Endorsed, SignatureReasonChoice.Index(PdfSignatureReason.Endorsed));
        Assert.Equal(SignatureReasonChoice.Custom, SignatureReasonChoice.Index(PdfSignatureReason.Custom("")));
        foreach (var reason in (PdfSignatureReason[])[PdfSignatureReason.Standard, PdfSignatureReason.Approved, PdfSignatureReason.Endorsed, PdfSignatureReason.Custom("Văzut")])
            Assert.Equal(reason, SignatureReasonChoice.From(SignatureReasonChoice.Index(reason), reason.CustomText ?? "ignored"));
        Assert.Equal(PdfSignatureReason.Custom(""), SignatureReasonChoice.From(SignatureReasonChoice.Custom, null));
    }

    [Fact]
    public void Own_words_stop_at_eighty_characters_as_a_reader_counts_them()
    {
        Assert.Equal("scurt", SignatureReasonChoice.Limit("scurt"));
        Assert.Equal(new string('a', 80), SignatureReasonChoice.Limit(new string('a', 95)));
        // A letter with a combining accent is one character and is never cut from its accent.
        var accented = string.Concat(Enumerable.Repeat("a\u0306", 81));
        var limited = SignatureReasonChoice.Limit(accented);
        Assert.Equal(160, limited.Length);
        Assert.Equal(limited, SignatureReasonChoice.From(SignatureReasonChoice.Custom, accented).CustomText);
        Assert.Equal(limited, PdfSignatureReason.Custom(accented).Text(PdfStampLanguage.Ro));
    }

    [Fact]
    public void An_existing_stamp_opens_with_its_scope()
    {
        Assert.Equal(new StampPageSelection(), StampPageSelection.From(new PdfStampPlacement(Page: 4)));
        Assert.Equal(new StampPageSelection(StampScope.AllPages), StampPageSelection.From(new PdfStampPlacement(Page: 4, AllPages: true)));
        Assert.Equal(new StampPageSelection(StampScope.ChosenPages, "1, 3, 5-7"),
            StampPageSelection.From(new PdfStampPlacement(Page: 4, OtherPages: [0, 2, 5, 6])));
    }

    [Theory]
    [InlineData("1, 3, 5-7", 7, true)]
    [InlineData("2", 2, true)]
    [InlineData("3-1", 7, false)]
    [InlineData("8", 7, false)]
    [InlineData("0", 7, false)]
    [InlineData("", 7, false)]
    [InlineData("unu", 7, false)]
    [InlineData("1,,2", 7, true)]
    public void A_page_list_is_valid_only_for_pages_of_the_document(string text, int pageCount, bool valid)
    {
        Assert.Equal(valid, new StampPageSelection(StampScope.ChosenPages, text).IsValid(pageCount));
        // The other scopes never wait for the text.
        Assert.True(new StampPageSelection(StampScope.SelectedPage, text).IsValid(pageCount));
        Assert.True(new StampPageSelection(StampScope.AllPages, text).IsValid(pageCount));
        Assert.Equal(valid, new StampPageSelection(StampScope.ChosenPages, text).Apply(new PdfStampPlacement(), pageCount) is not null);
    }

    [Fact]
    public void Choosing_pages_starts_from_the_page_being_edited_and_keeps_a_usable_list()
    {
        var chosen = new StampPageSelection().Choosing(StampScope.ChosenPages, page: 2, pageCount: 5);
        Assert.Equal(new StampPageSelection(StampScope.ChosenPages, "3"), chosen);
        var typed = chosen with { PagesText = "1, 4" };
        Assert.Equal(typed with { Scope = StampScope.AllPages }, typed.Choosing(StampScope.AllPages, 2, 5));
        Assert.Equal(typed, typed.Choosing(StampScope.AllPages, 2, 5).Choosing(StampScope.ChosenPages, 2, 5));
        // A list that no longer fits the document is replaced.
        Assert.Equal(new StampPageSelection(StampScope.ChosenPages, "2"), (typed with { PagesText = "9" }).Choosing(StampScope.ChosenPages, 1, 5));
    }

    [Fact]
    public void Working_on_a_page_outside_the_list_adds_it()
    {
        var list = new StampPageSelection(StampScope.ChosenPages, "1, 4");
        Assert.Equal("1, 3-4", list.Focusing(2, 5).PagesText);
        Assert.Equal(list, list.Focusing(3, 5));
        Assert.Equal(list, list.Focusing(7, 5));
        // Nothing is added to a text that is not a list yet, or in the other scopes.
        var broken = list with { PagesText = "1, x" };
        Assert.Equal(broken, broken.Focusing(2, 5));
        Assert.Equal(new StampPageSelection(), new StampPageSelection().Focusing(2, 5));
    }

    [Fact]
    public void The_scope_decides_which_pages_show_the_stamp()
    {
        var single = new StampPageSelection();
        Assert.True(single.Shows(index: 2, page: 2, pageCount: 5));
        Assert.False(single.Shows(index: 1, page: 2, pageCount: 5));
        Assert.True(new StampPageSelection(StampScope.AllPages).Shows(4, 0, 5));
        var list = new StampPageSelection(StampScope.ChosenPages, "1, 4-5");
        Assert.Equal([true, false, false, true, true], Enumerable.Range(0, 5).Select(index => list.Shows(index, page: 1, pageCount: 5)));
        Assert.False((list with { PagesText = "1, 9" }).Shows(0, 0, 5));
    }

    [Fact]
    public void Applying_puts_the_field_on_the_edited_page_when_the_list_names_it()
    {
        var edited = new PdfStampPlacement(Page: 3, AllPages: true, OtherPages: [9], Reason: PdfSignatureReason.Approved, ShowsAppName: false);
        var list = new StampPageSelection(StampScope.ChosenPages, "1, 4-5").Apply(edited, 5)!;
        Assert.Equal((3, false), (list.Page, list.AllPages));
        Assert.Equal([0, 4], list.OtherPages);
        Assert.Equal([3, 0, 4], list.StampedPages(5));
        // The look travels with the placement.
        Assert.Equal((PdfSignatureReason.Approved, false), (list.Reason, list.ShowsAppName));

        var elsewhere = new StampPageSelection(StampScope.ChosenPages, "2, 5").Apply(edited, 5)!;
        Assert.Equal(1, elsewhere.Page);
        Assert.Equal([4], elsewhere.OtherPages);

        var single = new StampPageSelection().Apply(edited, 5)!;
        Assert.Equal((3, false), (single.Page, single.AllPages));
        Assert.Empty(single.OtherPages ?? []);
        var all = new StampPageSelection(StampScope.AllPages, "1, 2").Apply(edited, 5)!;
        Assert.True(all.AllPages);
        Assert.Empty(all.OtherPages ?? []);
        Assert.Equal([3, 0, 1, 2, 4], all.StampedPages(5));
    }

    private static readonly PdfStampRect TopLeft = SigningCoreTests.TopLeft, BottomRight = SigningCoreTests.BottomRight;

    private static StampEditorModel Editor(PdfStampPlacement placement, int pages) => new(placement) { PageCount = pages };

    // A place the editor computed from a click or a drag, against the one meant: the same to the last digits a file keeps.
    private static void Near(PdfStampRect expected, PdfStampRect actual)
    {
        Assert.Equal(expected.X, actual.X, 9);
        Assert.Equal(expected.Y, actual.Y, 9);
        Assert.Equal(expected.Width, actual.Width, 9);
        Assert.Equal(expected.Height, actual.Height, 9);
    }

    /// <summary>
    /// The editor with "Same place on every page" turned off (spec/pdf/visible-signature.md, "A place of its own on
    /// each page"): a click, a drag or a key changes the page it is made on and no other, and both places are still
    /// there after other pages were worked on.
    /// </summary>
    [Fact]
    public void With_the_switch_off_a_page_is_moved_alone_and_every_page_keeps_its_place()
    {
        var model = Editor(new PdfStampPlacement(Language: PdfStampLanguage.Ro) { Place = TopLeft }, pages: 3);
        // One page shows the stamp: there is nothing to decide, so no switch and no hint.
        Assert.True(model.SamePlace);
        Assert.False(model.OffersSamePlace || model.ShowsOwnPlaceHint);
        model.Choose(StampScope.ChosenPages);
        Assert.Equal("1", model.Selection.PagesText);
        Assert.False(model.OffersSamePlace);
        model.TypePages("1, 3");
        Assert.True(model.OffersSamePlace);
        Assert.False(model.ShowsOwnPlaceHint);
        Assert.Equal([true, false, true], Enumerable.Range(0, 3).Select(model.Shows));

        // Turning the switch off moves nothing.
        model.SetSamePlace(false);
        Assert.False(model.SamePlace);
        Assert.True(model.OffersSamePlace && model.ShowsOwnPlaceHint);
        Assert.Equal([TopLeft, TopLeft, TopLeft], Enumerable.Range(0, 3).Select(model.PlaceOn));
        Assert.Null(model.Placement.PagePlaces);

        // A click on page 3 puts the middle of that page's stamp there. Page 1 stays, page 2 shows nothing.
        model.MoveTo(2, .8, .9);
        Assert.Equal(TopLeft, model.PlaceOn(0));
        Near(BottomRight, model.PlaceOn(2));
        Assert.Equal(2, model.Placement.Page);
        Assert.Equal("1, 3", model.Selection.PagesText);
        Assert.Equal([true, false, true], Enumerable.Range(0, 3).Select(model.Shows));
        var third = model.PlaceOn(2);

        // Back on page 1: a drag there, then a corner handle and an arrow key, all on page 1. Page 3 is where it was.
        model.MoveTo(0, .5, .5);
        Near(new(.35, .45, .3, .1), model.PlaceOn(0));
        Assert.Equal(third, model.PlaceOn(2));
        Assert.Equal(0, model.Placement.Page);
        model.Resize(0, model.PlaceOn(0), corner: 3, dx: .1, dy: 0);
        Near(new(.35, .45, .4, .4 / 3), model.PlaceOn(0));
        Assert.Equal(third, model.PlaceOn(2));
        model.ResizeByKey(0, corner: 3, larger: false);
        Near(new(.35, .45, .38, .38 / 3), model.PlaceOn(0));
        Assert.Equal(third, model.PlaceOn(2));
        var first = model.PlaceOn(0);

        // A key on a handle of page 3 resizes page 3 from its own place, and that page is the one worked on.
        model.ResizeByKey(2, corner: 0, larger: true);
        Assert.Equal(first, model.PlaceOn(0));
        Near(new(.63, .95 - .32 / 3, .32, .32 / 3), model.PlaceOn(2));
        Assert.Equal(2, model.Placement.Page);
        // A handle drag on page 3 starts from the place that page has, wherever the work was before.
        model.WorkOn(0);
        Assert.Equal((first, 0), (model.PlaceOn(0), model.Placement.Page));
        var held = model.PlaceOn(2);
        model.Resize(2, held, corner: 3, dx: -.02, dy: 0);
        Near(new(.63, held.Y, .3, .1), model.PlaceOn(2));
        Assert.Equal(first, model.PlaceOn(0));
        Assert.Equal(2, model.Placement.Page);
        third = model.PlaceOn(2);

        // The look is the stamp's, not a page's: it changes and the places stay.
        model.SetReason(PdfSignatureReason.Approved);
        model.SetEmblem(PdfStampEmblem.None);
        model.SetShowsAppName(false);
        model.BindTo([1, 2, 3]);
        Assert.Equal((first, third), (model.PlaceOn(0), model.PlaceOn(2)));

        // Apply hands over both places, with the field on the page worked on last.
        var applied = model.Apply()!;
        Assert.Equal([2, 0], applied.StampedPages(3));
        Assert.Equal((first, third), (applied.PlaceOn(0), applied.PlaceOn(2)));
        Assert.Equal([0, 2], applied.PagePlaces!.Keys.Order());
        Assert.Equal((PdfSignatureReason.Approved, PdfStampEmblem.None, false), (applied.Reason, applied.Emblem, applied.ShowsAppName));
        Assert.Equal(new PdfStampPlacement().BoundTo([1, 2, 3]).DocumentSHA256, applied.DocumentSHA256);
        Assert.Equal(TopLeft, applied.Place);   // the shared place, for a page added later

        // Opening what was saved shows the same places, with the switch off.
        var reopened = Editor(applied, pages: 3);
        Assert.False(reopened.SamePlace);
        Assert.True(reopened.OffersSamePlace && reopened.ShowsOwnPlaceHint);
        Assert.Equal(new StampPageSelection(StampScope.ChosenPages, "1, 3"), reopened.Selection);
        Assert.Equal((first, third), (reopened.PlaceOn(0), reopened.PlaceOn(2)));
        Assert.Equal(applied, reopened.Apply());
    }

    [Fact]
    public void Turning_the_switch_on_gives_every_page_the_place_of_the_page_worked_on()
    {
        var saved = new PdfStampPlacement(Page: 0, AllPages: true, Language: PdfStampLanguage.Ro).Placing(TopLeft, 0).Placing(BottomRight, 2);
        var model = Editor(saved, pages: 4);
        Assert.False(model.SamePlace);   // a stamp whose pages have places of their own opens with the switch off
        Assert.True(model.OffersSamePlace && model.ShowsOwnPlaceHint);
        Assert.Equal([TopLeft, saved.Place, BottomRight, saved.Place], Enumerable.Range(0, 4).Select(model.PlaceOn));
        Assert.Equal(saved, model.Apply());   // opened and applied untouched, the stamp is what it was

        // Page 3 is the page worked on: the editor names it under the switch, and its place becomes every page's.
        Assert.Equal(0, model.SharedPlaceSource);
        model.WorkOn(2);
        Assert.Equal(2, model.SharedPlaceSource);
        model.SetSamePlace(true);
        Assert.True(model.SamePlace);
        Assert.False(model.ShowsOwnPlaceHint);
        Assert.Null(model.Placement.PagePlaces);
        Assert.All(Enumerable.Range(0, 4), page => Assert.Equal(BottomRight, model.PlaceOn(page)));
        // From here a move is every page's again.
        model.MoveTo(1, .5, .5);
        Assert.Null(model.Placement.PagePlaces);
        Assert.All(Enumerable.Range(0, 4), page => Near(new(.35, .45, .3, .1), model.PlaceOn(page)));
        var applied = model.Apply()!;
        Assert.Null(applied.PagePlaces);
        Assert.Equal((true, 1), (applied.AllPages, applied.Page));

        // Off, one page moved, on while that page is worked on: the others follow it.
        model.SetSamePlace(false);
        model.MoveTo(3, .2, .1);
        Near(TopLeft, model.PlaceOn(3));
        Near(new(.35, .45, .3, .1), model.PlaceOn(0));
        model.SetSamePlace(true);
        Assert.All(Enumerable.Range(0, 4), page => Near(TopLeft, model.PlaceOn(page)));

        // A list that no longer names the page worked on: the first page it names gives the place.
        var listed = Editor(new PdfStampPlacement(Page: 1, Language: PdfStampLanguage.Ro).Selecting([0, 1, 2], preferred: 1)
            .Placing(TopLeft, 0).Placing(BottomRight, 1), pages: 4);
        listed.TypePages("1, 3");
        Assert.False(listed.Shows(1));
        Assert.Equal(0, listed.SharedPlaceSource);
        listed.SetSamePlace(true);
        Assert.Equal((TopLeft, TopLeft), (listed.PlaceOn(0), listed.PlaceOn(2)));
        Assert.Null(listed.Placement.PagePlaces);
    }

    /// <summary>With one place for every page, which is how the editor opens, nothing changed: the same placements as before.</summary>
    [Fact]
    public void With_the_switch_on_the_editor_moves_and_resizes_one_shared_place()
    {
        var opened = new PdfStampPlacement(Page: 1, AllPages: true, Reason: PdfSignatureReason.Approved);
        var model = Editor(opened, pages: 4);
        Assert.True(model.SamePlace && model.OffersSamePlace);
        Assert.False(model.ShowsOwnPlaceHint);

        // A click: the page clicked carries the field, and the stamp's middle goes to the point on every page.
        model.MoveTo(3, .5, .25);
        var moved = opened with { Page = 3, X = Math.Clamp(.5 - opened.Width / 2, 0, 1 - opened.Width), Y = Math.Clamp(.25 - opened.Height / 2, 0, 1 - opened.Height) };
        Assert.Equal(moved, model.Placement);
        Assert.All(Enumerable.Range(0, 4), page => Assert.Equal(moved.Place, model.PlaceOn(page)));
        // Near an edge the stamp stays inside the page.
        model.MoveTo(0, .99, .01);
        Assert.Equal(moved with { Page = 0, X = 1 - opened.Width, Y = 0 }, model.Placement);

        // A corner handle: the shared place resized from where the drag began.
        var start = model.Placement;
        model.Resize(2, start.Place, corner: 0, dx: .1, dy: 0);
        Assert.Equal((start with { Page = 2 }).Resized(0, .1, 0), model.Placement);
        // An arrow key on a handle resizes the stamp and leaves the field on its page.
        var before = model.Placement;
        model.ResizeByKey(0, corner: 1, larger: true);
        Assert.Equal(before.Resized(1, StampEditorModel.KeyStep, 0), model.Placement);
        model.ResizeByKey(3, corner: 2, larger: false);
        Assert.Equal(before.Resized(1, StampEditorModel.KeyStep, 0).Resized(2, StampEditorModel.KeyStep, 0), model.Placement);
        Assert.Equal(2, model.Placement.Page);
        Assert.Null(model.Placement.PagePlaces);
        Assert.Equal(model.Placement, model.Apply());

        // One page only: a click on another page takes the one stamp there, as it is.
        var single = Editor(new PdfStampPlacement(Page: 0) { Place = BottomRight }, pages: 3);
        single.MoveTo(2, .2, .1);
        Assert.Equal([false, false, true], Enumerable.Range(0, 3).Select(single.Shows));
        Near(TopLeft, single.PlaceOn(2));
        Assert.Equal((2, false), (single.Apply()!.Page, single.Apply()!.AllPages));
        Assert.Null(single.Apply()!.PagePlaces);
    }

    [Fact]
    public void Pages_that_stop_showing_the_stamp_lose_their_places_when_it_is_applied()
    {
        var saved = new PdfStampPlacement(Page: 0, Language: PdfStampLanguage.Ro).Selecting([0, 2, 3], preferred: 0)
            .Placing(TopLeft, 0).Placing(BottomRight, 2);
        var model = Editor(saved, pages: 4);
        Assert.Equal("1, 3-4", model.Selection.PagesText);

        // The list shortened to pages 3 and 4: page 1's place is not handed over, page 4 stands at the shared place.
        model.TypePages("3-4");
        var two = model.Apply()!;
        Assert.Equal([2, 3], two.StampedPages(4));
        Assert.Equal(KeyValuePair.Create(2, BottomRight), Assert.Single(two.PagePlaces!));
        Assert.Equal(saved.Place, two.PlaceOn(3));

        // A list that cannot be used hides the switch and applies nothing.
        model.TypePages("3-1");
        Assert.False(model.IsValid || model.OffersSamePlace || model.ShowsOwnPlaceHint);
        Assert.Null(model.Apply());

        // One page left: one place, that page's, and nothing to switch.
        model.TypePages("3");
        Assert.False(model.OffersSamePlace);
        var one = model.Apply()!;
        Assert.Equal(new PdfStampPlacement(Page: 2, Language: PdfStampLanguage.Ro) { Place = BottomRight }, one);

        // "Selected page only" hands over the page worked on at its own place.
        model.TypePages("1, 3");
        model.WorkOn(2);
        model.Choose(StampScope.SelectedPage);
        Assert.False(model.OffersSamePlace);
        Assert.Equal(new PdfStampPlacement(Page: 2, Language: PdfStampLanguage.Ro) { Place = BottomRight }, model.Apply());
        // The stamp was put on one page: it has one place there, with its size, and the switch is on again. More
        // pages chosen afterwards, all of them or a list, share that place and show no hint.
        Assert.True(model.SamePlace);
        model.Choose(StampScope.AllPages);
        Assert.True(model.OffersSamePlace && model.SamePlace);
        Assert.False(model.ShowsOwnPlaceHint);
        var all = model.Apply()!;
        Assert.True(all.AllPages);
        Assert.Null(all.PagePlaces);
        Assert.Equal((BottomRight, BottomRight, BottomRight), (all.PlaceOn(0), all.PlaceOn(1), all.PlaceOn(2)));
        model.Choose(StampScope.ChosenPages);
        model.TypePages("1, 3");
        Assert.True(model.OffersSamePlace && model.SamePlace);
        Assert.False(model.ShowsOwnPlaceHint);
        Assert.Equal(new PdfStampPlacement(Page: 2, Language: PdfStampLanguage.Ro, OtherPages: [0]) { Place = BottomRight }, model.Apply());

        // From all pages with places of their own to one page and back: the same, with the size that page had.
        var wide = new PdfStampRect(.1, .2, .5, .25);
        var every = Editor(new PdfStampPlacement(AllPages: true, Language: PdfStampLanguage.Ro).Placing(TopLeft, 0).Placing(wide, 2), pages: 4);
        Assert.True(every.ShowsOwnPlaceHint);
        every.WorkOn(2);
        every.Choose(StampScope.SelectedPage);
        every.Choose(StampScope.AllPages);
        Assert.True(every.SamePlace && every.OffersSamePlace);
        Assert.False(every.ShowsOwnPlaceHint);
        Assert.Equal(new PdfStampPlacement(Page: 2, AllPages: true, Language: PdfStampLanguage.Ro) { Place = wide }, every.Apply());
        // Typing a list down to one page is not that choice: the places stay until Apply.
        var typed = Editor(saved, pages: 4);
        typed.TypePages("3");
        typed.TypePages("1, 3");
        Assert.True(typed.ShowsOwnPlaceHint);
        Assert.Equal((TopLeft, BottomRight), (typed.PlaceOn(0), typed.PlaceOn(2)));
        // A document with one page has nothing to switch, whatever the scope.
        Assert.False(Editor(new PdfStampPlacement(AllPages: true), pages: 1).OffersSamePlace);
        Assert.False(Editor(saved, pages: 0).OffersSamePlace);   // the document is not read yet
    }

    [Fact]
    public void The_switch_and_its_hint_exist_in_every_language_of_the_app()
    {
        foreach (var language in (string[])["ro-RO", "en-US", "ru-RU"])
        {
            var resources = File.ReadAllText(Path.Combine(VectorFile.RepoRoot, "windows", "src", "MoldSign.App", "Strings", language, "Resources.resw"), Encoding.UTF8);
            Assert.All((string[])["Stamp_SamePlace", "Stamp_OwnPlaceHint", "Stamp_SamePlaceSource"], key => Assert.Contains($"<data name=\"{key}\"", resources, StringComparison.Ordinal));
            // The hint names a page: the number has its place in every language.
            Assert.Matches("<data name=\"Stamp_SamePlaceSource\"[^>]*>\\s*<value>[^<]*\\{0\\}[^<]*</value>", resources);
        }
    }

    [Theory]
    [InlineData(PdfSigningFailure.Encrypted, "Error_PdfEncrypted", "Error_PdfEncryptedRecovery")]
    [InlineData(PdfSigningFailure.Damaged, "Error_PdfDamaged", "Error_PdfDamagedRecovery")]
    [InlineData(PdfSigningFailure.Emblem, "Error_StampPicture", "Error_StampPictureRecovery")]
    public void A_refused_pdf_gets_the_apps_own_wording(string message, string title, string recovery)
    {
        var error = new CardException(CardErrorKind.Format, message);
        Assert.Equal(new PdfFailureKeys(title, recovery), PdfFailureMessages.For(error));
        Assert.Equal($"<{title}>. <{recovery}>", PdfFailureMessages.Text(error, key => $"<{key}>"));
    }

    [Fact]
    public void Every_other_error_keeps_its_wording()
    {
        Assert.Null(PdfFailureMessages.For(new CardException(CardErrorKind.Format, "The signature stamp must fit inside the page")));
        Assert.Null(PdfFailureMessages.For(new CardException(CardErrorKind.Network, PdfSigningFailure.Damaged)));
        Assert.Null(PdfFailureMessages.For(new IOException(PdfSigningFailure.Encrypted)));
        Assert.Null(PdfFailureMessages.For(null));
        Assert.Null(PdfFailureMessages.Text(new CardException(CardErrorKind.WrongPin, "wrong"), key => key));
    }

    [Fact]
    public void The_wording_keys_exist_in_every_language_of_the_app()
    {
        string[] keys = ["Error_PdfEncrypted", "Error_PdfEncryptedRecovery", "Error_PdfDamaged", "Error_PdfDamagedRecovery",
                         "Error_StampPicture", "Error_StampPictureRecovery"];
        foreach (var language in (string[])["ro-RO", "en-US", "ru-RU"])
        {
            var resources = File.ReadAllText(Path.Combine(VectorFile.RepoRoot, "windows", "src", "MoldSign.App", "Strings", language, "Resources.resw"), Encoding.UTF8);
            Assert.All(keys, key => Assert.Contains($"<data name=\"{key}\"", resources, StringComparison.Ordinal));
        }
    }
}

/// <summary>
/// "Apply to all queued PDFs" in the Windows app: one document's stamp for every PDF of the queue, each fitted to
/// its own pages, so a file shorter than the one the stamp was made on is still signed and stamped.
/// </summary>
public sealed class QueuedStampTests : IClassFixture<PdfStructureTests.Signer>, IDisposable
{
    private readonly PdfStructureTests.Signer _signer;
    private readonly string _folder = Directory.CreateTempSubdirectory("esemnbun-queue-").FullName;

    public QueuedStampTests(PdfStructureTests.Signer signer) => _signer = signer;

    public void Dispose() => Directory.Delete(_folder, recursive: true);

    /// <summary>A file with <paramref name="pages"/> pages: page n is object 10 + n.</summary>
    private static byte[] Document(int pages) => TestPdf.Build(
    [
        (1, $"<< /Type /Pages /Kids [{string.Join(" ", Enumerable.Range(11, pages).Select(number => $"{number} 0 R"))}] /Count {pages} /MediaBox [0 0 600 800] >>"),
        .. Enumerable.Range(11, pages).Select(number => (number, "<< /Type /Page /Parent 1 0 R >>")),
        (40, "<< /Type /Catalog /Pages 1 0 R >>"),
    ], root: 40);

    private string Queued(string name, byte[] content)
    {
        var path = Path.Combine(_folder, name);
        File.WriteAllBytes(path, content);
        return path;
    }

    private byte[] Sign(byte[] pdf, PdfStampPlacement stamp) =>
        new PadesSigner(_signer.Pki.Trust).Sign(pdf, _signer.Identity.Certificate, _signer.Identity.Sign, stamp);

    /// <summary>The pages (1-based) whose objects the signing update wrote again.</summary>
    private static int[] PagesChanged(byte[] signed, byte[] original, int pages)
    {
        var update = TestPdf.Update(signed, original);
        return [.. Enumerable.Range(1, pages).Where(page => update.Contains($"\n{10 + page} 0 obj", StringComparison.Ordinal))];
    }

    [Fact]
    public void A_stamp_on_pages_5_to_7_still_signs_and_stamps_a_two_page_file_of_the_queue()
    {
        byte[] eight = Document(8), two = Document(2);
        var first = Queued("eight.pdf", eight);
        var shorter = Queued("two.pdf", two);
        var stamp = new PdfStampPlacement(Page: 4).Selecting([4, 5, 6], preferred: 4).BoundTo(eight);
        Assert.NotNull(stamp.DocumentSHA256);

        var stamps = QueuedStamp.ForQueue(stamp, first, [first, shorter]);

        // The document the stamp was made on keeps it, still bound to its bytes.
        Assert.Same(stamp, stamps[first]);
        var signedFirst = Sign(eight, stamps[first]!);
        Assert.Equal([5, 6, 7], PagesChanged(signedFirst, eight, 8));

        // The two-page file has none of those pages: its last page takes the stamp.
        var fitted = stamps[shorter]!;
        Assert.Equal(1, fitted.Page);
        Assert.False(fitted.AllPages);
        Assert.Empty(fitted.OtherPages ?? []);
        Assert.Null(fitted.DocumentSHA256);
        Assert.Equal([1], fitted.StampedPages(2));
        // The look is the same stamp.
        Assert.Equal((stamp.X, stamp.Y, stamp.Width, stamp.Height, stamp.Reason, stamp.Emblem, stamp.ShowsAppName),
            (fitted.X, fitted.Y, fitted.Width, fitted.Height, fitted.Reason, fitted.Emblem, fitted.ShowsAppName));

        var signed = Sign(two, fitted);
        var report = Assert.Single(Validator.ValidatePdf(signed));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        var update = TestPdf.Update(signed, two);
        Assert.Equal([2], PagesChanged(signed, two, 2));
        Assert.Equal(1, TestPdf.Count(update, "/Subtype /Widget"));
        Assert.Equal(0, TestPdf.Count(update, "/Subtype /Stamp"));
        Assert.Contains("TEST SIGNER", TestPdf.StampText(update), StringComparison.Ordinal);

        // Without the fitting the same file is refused: this is what the queue did before.
        var copied = stamp with { DocumentSHA256 = null };
        Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() => Sign(two, copied)).Kind);
    }

    [Fact]
    public void Pages_the_other_document_has_are_kept_and_all_pages_stays_all_pages()
    {
        byte[] eight = Document(8), six = Document(6), three = Document(3);
        var first = Queued("eight.pdf", eight);
        var some = Queued("six.pdf", six);
        var few = Queued("three.pdf", three);
        var stamp = new PdfStampPlacement(Page: 5).Selecting([4, 5, 6], preferred: 5).BoundTo(eight);

        var stamps = QueuedStamp.ForQueue(stamp, first, [first, some, few]);
        Assert.Equal([5, 4], stamps[some]!.StampedPages(6));
        Assert.Equal([5, 6], PagesChanged(Sign(six, stamps[some]!), six, 6));
        Assert.Equal([2], stamps[few]!.StampedPages(3));

        var everywhere = new PdfStampPlacement(Page: 7, AllPages: true).BoundTo(eight);
        var all = QueuedStamp.ForQueue(everywhere, first, [first, few])[few]!;
        Assert.True(all.AllPages);
        Assert.Equal(2, all.Page);
        Assert.Null(all.DocumentSHA256);
        Assert.Equal([1, 2, 3], PagesChanged(Sign(three, all), three, 3));
    }

    /// <summary>
    /// A place of its own on each page through the whole of local signing: made in the editor on one document, given
    /// to the queue, signed with the card under one consent. A document that has the pages keeps both places; a
    /// shorter one shows the stamp on the pages it has, each where it stood.
    /// </summary>
    [Fact]
    public void Places_of_their_own_follow_the_stamp_to_every_queued_pdf_that_has_the_pages()
    {
        byte[] three = Document(3), four = Document(4), two = Document(2);
        var first = Queued("three.pdf", three);
        var longer = Queued("four.pdf", four);
        var shorter = Queued("two.pdf", two);
        PdfStampRect topLeft = SigningCoreTests.TopLeft, bottomRight = SigningCoreTests.BottomRight;
        string topLeftRect = SigningCoreTests.TopLeftRect, bottomRightRect = SigningCoreTests.BottomRightRect;
        var copy = $"/Stamp {bottomRightRect}; /Link {bottomRightRect}";

        // In the editor: pages 1 and 3, the switch off, page 3 to the bottom right and page 1 to the top left.
        var model = new StampEditorModel(new PdfStampPlacement(Language: PdfStampLanguage.Ro) { Place = new(.3, .4, .3, .1) }) { PageCount = 3 };
        model.BindTo(three);
        model.Choose(StampScope.ChosenPages);
        model.TypePages("1, 3");
        model.SetSamePlace(false);
        model.MoveTo(2, .8, .9);
        model.MoveTo(0, .2, .1);
        var stamp = model.Apply()!;
        Assert.Equal([0, 2], stamp.StampedPages(3));
        Assert.Equal([0, 2], stamp.PagePlaces!.Keys.Order());

        var stamps = QueuedStamp.ForQueue(stamp, first, [first, longer, shorter]);
        // The document the stamp was made on keeps it, still bound to its bytes.
        Assert.Same(stamp, stamps[first]);
        // Four pages: both pages are there, so both places are.
        Assert.Equal(stamp with { DocumentSHA256 = null }, stamps[longer]);
        // Two pages: page 3 is gone. Page 1 keeps its place, and a stamp on one page has one place.
        var fitted = stamps[shorter]!;
        Assert.Equal([0], fitted.StampedPages(2));
        Assert.Null(fitted.PagePlaces);
        Assert.Equal(stamp.PlaceOn(0), fitted.Place);
        Assert.Null(fitted.DocumentSHA256);

        // Signed as one queue with the card: one consent, one PIN entry by the person, one signature in each file.
        var cards = new List<CosmoXCardTests.SimulatedSmCard>();
        var service = new SigningService(reader =>
        {
            var sim = IdentityGuardTests.Simulator(_signer.Identity.Certificate, CosmoXCardTests.SessionAfterAuthentication());
            sim.InternalAuthenticate = _signer.Identity.Sign;
            cards.Add(sim);
            return new IdentityGuardTests.AuthenticatingTransport(sim, reader ?? "fixture reader");
        }, _signer.Pki.Trust);
        var consents = 0;
        string[] queue = [first, longer, shorter];
        var result = new DocumentBatchSigner(service).Sign(
            [.. queue.Select(path => new SigningDocumentJob(path, SignatureFormat.PadesT, stamps[path]))],
            "fixture reader", CertificateSummary.FromDer(_signer.Identity.Certificate).Sha1, XadesPackaging.Detached,
            _ => { consents++; return ConsentResult.WithPin("0000"); }); // simulator only
        Assert.Null(result.Error);
        Assert.Equal(3, result.Completed.Count);
        Assert.Equal(1, consents);
        Assert.Equal(3, cards.Count);
        Assert.All(cards, card => Assert.Single(card.Commands, command => command[1] == 0x20));
        byte[][] signed = [.. result.Completed.Select(done => File.ReadAllBytes(Assert.Single(done.OutputFiles)))];
        Assert.All(signed, file =>
        {
            var report = Assert.Single(Validator.ValidatePdf(file));
            Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        });
        Assert.Equal([$"/Widget {topLeftRect}", "", copy], TestPdf.Annotations(signed[0]));
        Assert.Equal([1, 3], PagesChanged(signed[0], three, 3));   // page 2 is not written again
        Assert.Equal([$"/Widget {topLeftRect}", "", copy, ""], TestPdf.Annotations(signed[1]));
        Assert.Equal([1, 3], PagesChanged(signed[1], four, 4));
        Assert.Equal([$"/Widget {topLeftRect}", ""], TestPdf.Annotations(signed[2]));
        Assert.Equal([1], PagesChanged(signed[2], two, 2));

        // None of the stamp's pages: the last page takes the stamp, at the place of the page its field was on.
        var late = new PdfStampPlacement(Page: 3, Language: PdfStampLanguage.Ro).Selecting([2, 3], preferred: 3)
            .Placing(topLeft, 2).Placing(bottomRight, 3).BoundTo(four);
        var last = QueuedStamp.ForQueue(late, longer, [longer, shorter])[shorter]!;
        Assert.Equal(new PdfStampPlacement(Page: 1, Language: PdfStampLanguage.Ro) { Place = bottomRight }, last);
        Assert.Equal(["", $"/Widget {bottomRightRect}"], TestPdf.Annotations(Sign(two, last)));
        // The page of the field is gone and another chosen page is there: the field moves to it, at that page's place.
        Assert.Equal(new PdfStampPlacement(Page: 2, Language: PdfStampLanguage.Ro) { Place = topLeft }, QueuedStamp.For(late, three));

        // All pages: the places of the pages the other document has, every other page at the shared place.
        var every = new PdfStampPlacement(Page: 3, AllPages: true, Language: PdfStampLanguage.Ro).Placing(topLeft, 0).Placing(bottomRight, 3).BoundTo(four);
        var all = QueuedStamp.For(every, two);
        Assert.True(all.AllPages);
        Assert.Equal(1, all.Page);
        Assert.Equal(KeyValuePair.Create(0, topLeft), Assert.Single(all.PagePlaces!));
        Assert.Equal([$"/Stamp {topLeftRect}; /Link {topLeftRect}", "/Widget 36.00000 133.60000 276.00000 224.00000"], TestPdf.Annotations(Sign(two, all)));
        // A file whose pages cannot be counted keeps the stamp with its places, no longer bound.
        Assert.Equal(stamp with { DocumentSHA256 = null }, QueuedStamp.For(stamp, null));
    }

    [Fact]
    public void A_file_whose_pages_cannot_be_counted_keeps_the_stamp_unbound()
    {
        var eight = Document(8);
        var first = Queued("eight.pdf", eight);
        var text = Queued("not-a-pdf.pdf", Encoding.ASCII.GetBytes("plain text"));
        var missing = Path.Combine(_folder, "gone.pdf");
        var stamp = new PdfStampPlacement(Page: 4).Selecting([4, 5, 6], preferred: 4).BoundTo(eight);
        var unbound = stamp with { DocumentSHA256 = null };

        var stamps = QueuedStamp.ForQueue(stamp, first, [first, text, missing]);
        // Signing then says what is wrong with the file; the stamp is not changed by a guess.
        Assert.Equal(unbound, stamps[text]);
        Assert.Equal(unbound, stamps[missing]);
        Assert.Equal(unbound, QueuedStamp.For(stamp, null));
        Assert.Equal(unbound, QueuedStamp.For(stamp, []));
        Assert.Equal(unbound, QueuedStamp.ForFile(stamp, _folder));
    }

    [Fact]
    public void A_stamp_turned_off_for_the_queue_is_off_for_every_document()
    {
        var first = Queued("eight.pdf", Document(8));
        var other = Queued("two.pdf", Document(2));
        var stamps = QueuedStamp.ForQueue(null, first, [first, other]);
        Assert.Equal(2, stamps.Count);
        Assert.All(stamps.Values, Assert.Null);
    }
}
