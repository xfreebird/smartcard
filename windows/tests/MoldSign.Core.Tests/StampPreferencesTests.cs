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
