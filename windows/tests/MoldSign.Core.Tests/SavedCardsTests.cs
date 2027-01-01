using System.Security.Cryptography;
using MoldSign.Desktop;
using static MoldSign.Core.Tests.IdentityFixtures;

namespace MoldSign.Core.Tests;

/// <summary>The cards in Settings: what an upgrade finds, what one deletion touches, what a damaged file costs.</summary>
public sealed class SavedCardsTests : IDisposable
{
    private readonly string _folder = Path.Combine(Directory.CreateTempSubdirectory("esemnbun-cards-").FullName, "Cards");
    private readonly Vault _pins = new();
    private static readonly byte[] s_ana = Issue("CN=EXEMPLU ANA, OID.2.5.4.5=0000000000001");
    private static readonly byte[] s_ion = Issue("CN=EXEMPLU ION, OID.2.5.4.5=0000000000002");
    private static string Ana => SavedCards.IdOf(s_ana);
    private static string Ion => SavedCards.IdOf(s_ion);

    private static byte[] Issue(string subject)
    {
        using var card = new TestCard(subject);
        return card.Certificate;
    }

    public void Dispose() => Directory.Delete(Path.GetDirectoryName(_folder)!, recursive: true);

    private SavedCards Cards(Func<byte[], byte[]>? unprotect = null) =>
        new(_folder, _pins, bytes => [0xEE, .. bytes.Select(value => (byte)(value ^ 0x5A))],
            unprotect ?? (bytes => [.. bytes.Skip(1).Select(value => (byte)(value ^ 0x5A))]));

    [Fact]
    public void Sign_lists_certificates_without_pins_and_ignores_orphaned_or_corrupt_entries()
    {
        _pins.Save("1111", Ion);
        var cards = Cards(_ => throw new InvalidOperationException("Opened private details"));
        Assert.True(cards.Remember(s_ana));
        File.WriteAllBytes(Path.Combine(_folder, Ion + ".cer"), s_ana);
        Assert.Equal(Ana, Assert.Single(cards.RegisteredCertificates()).Sha1);
        Assert.Equal(0, _pins.Opened);
        Assert.True(cards.Forget(Ana));
        Assert.Empty(cards.RegisteredCertificates());
    }

    [Fact]
    public void A_saved_card_keeps_the_public_signing_thumbprint_and_requires_the_exact_der()
    {
        var originalId = CertificateSummary.FromDer(s_ana).Sha1;
        Assert.Equal(originalId, Ana);
        _pins.Save("1111", originalId);
        var cards = Cards();
        Assert.True(cards.SaveDetails(s_ana, [1, 2, 3]));
        Assert.False(cards.Remember([1, 2, 3]));
        Assert.False(cards.SaveDetails([.. s_ana, 0], [4, 5, 6]));
        Assert.Equal(s_ana, cards.Certificate(originalId));
        Assert.Equal([1, 2, 3], cards.LoadDetails(originalId));
        Assert.True(Assert.Single(cards.List()).HasPin);
    }

    [Fact]
    public void A_pin_saved_by_an_earlier_version_is_a_card_until_and_after_its_certificate_is_known()
    {
        _pins.Save("1111", Ana);
        _pins.Save("2222", "an older name");
        var cards = Cards();
        Assert.Equal([Ana, "an older name"], cards.List().Select(card => card.Id).OrderByDescending(id => id == Ana));
        Assert.All(cards.List(), card => { Assert.Null(card.CertificateDer); Assert.True(card.HasPin); Assert.False(card.HasDetails); });

        Assert.True(cards.Remember(s_ana));
        var known = cards.List()[0];
        Assert.Equal((Ana, true), (known.Id, known.HasPin));
        Assert.Equal(s_ana, known.CertificateDer);
        Assert.Equal(Ana[^8..], known.Reference);
        Assert.Equal(0, _pins.Opened);
        Assert.True(cards.DeletePin("an older name"));
        Assert.Single(cards.List());
    }

    [Fact]
    public void Names_that_differ_only_in_case_are_one_card()
    {
        _pins.Save("1111", Ana.ToLowerInvariant());
        var cards = Cards();
        cards.Remember(s_ana);
        Assert.True(Assert.Single(cards.List()).HasPin);
        Assert.True(cards.DeletePin(Ana));
        Assert.False(Assert.Single(cards.List()).HasPin);
    }

    [Fact]
    public void Each_deletion_touches_one_card_and_one_thing()
    {
        var cards = Cards();
        foreach (var der in new[] { s_ana, s_ion })
        {
            _pins.Save("1111", SavedCards.IdOf(der));
            Assert.True(cards.SaveDetails(der, [1, 2, 3]));
        }
        Assert.True(cards.DeleteDetails(Ana));
        Assert.Equal((true, false), (cards.List().Single(card => card.Id == Ana).HasPin, cards.HasDetails(Ana)));
        Assert.True(cards.DeletePin(Ana));
        Assert.Equal(s_ana, cards.Certificate(Ana));
        Assert.True(cards.Forget(Ana));
        Assert.True(cards.Forget(Ana));   // already gone
        var left = Assert.Single(cards.List());
        Assert.Equal((Ion, true, true), (left.Id, left.HasPin, left.HasDetails));
        Assert.Equal([1, 2, 3], cards.LoadDetails(Ion));
    }

    [Fact]
    public void A_card_whose_pin_cannot_be_deleted_stays_in_the_list()
    {
        var cards = Cards();
        cards.Remember(s_ana);
        Assert.True(cards.SaveDetails(s_ana, [1, 2, 3]));
        _pins.Save("1111", Ana);
        _pins.Refuses = true;
        Assert.False(cards.DeletePin(Ana));
        Assert.False(cards.Forget(Ana));
        Assert.Null(cards.LoadDetails(Ana));
        Assert.Equal(s_ana, Assert.Single(cards.List()).CertificateDer);
        _pins.Refuses = false;
        Assert.True(cards.Forget(Ana));
        Assert.Empty(cards.List());
    }

    [Fact]
    public void Details_are_sealed_and_a_copy_that_does_not_open_is_no_copy()
    {
        var cards = Cards();
        Assert.True(cards.SaveDetails(s_ana, "Ana Fictivă"u8.ToArray()));
        var file = Assert.Single(Directory.GetFiles(_folder, "*.details"));
        Assert.Equal(-1, File.ReadAllBytes(file).AsSpan().IndexOf("Ana"u8));
        Assert.Equal("Ana Fictivă"u8.ToArray(), cards.LoadDetails(Ana));
        Assert.Null(Cards(_ => throw new CryptographicException()).LoadDetails(Ana));
        Assert.Null(cards.LoadDetails(Ion));
        Assert.False(cards.SaveDetails(s_ana, new byte[SavedCards.MaximumDetails + 1]));
        Assert.False(cards.SaveDetails(s_ana, []));
        Assert.Equal("Ana Fictivă"u8.ToArray(), cards.LoadDetails(Ana));
    }

    [Fact]
    public void A_damaged_or_foreign_file_costs_only_its_own_entry()
    {
        var cards = Cards();
        cards.Remember(s_ana);
        cards.Remember(s_ion);
        File.WriteAllBytes(Path.Combine(_folder, Ion + ".cer"), [1, 2, 3]);   // not the certificate its name says
        File.WriteAllBytes(Path.Combine(_folder, "notes.cer"), s_ana);
        File.WriteAllBytes(Path.Combine(_folder, new string('0', 40) + ".cer"), []);
        Assert.Equal(Ana, Assert.Single(cards.List()).Id);
        Assert.True(cards.Remember(s_ion));   // read again: whole again
        Assert.Equal(2, cards.List().Count);
        Assert.False(cards.Remember([]));
        // A name is never a path.
        Assert.Null(cards.LoadDetails("../" + Ana));
        Assert.True(cards.DeleteDetails("../../" + Ana));
        Assert.Equal(2, cards.List().Count);
    }

    [Theory]
    [InlineData("MDA", "0000000000001", true)]
    [InlineData("MDA", null, true)]
    [InlineData("MDA", "0000000000002", false)]
    [InlineData("UTO", "0000000000001", false)]
    [InlineData("UTO", null, false)]
    public void Local_copies_check_the_issuer_and_optional_holder_without_changing_the_archive(
        string issuer, string? holder, bool accepted)
    {
        var certificate = s_ana;
        var document = Parse(Dg1(Number.Replace("UTO", issuer) + Dates.Replace("UTO", "MDA") + Names),
            details: holder is null ? null : Tlv(0x6B, Tlv(0x5F10, Utf8(holder))));
        var original = document.SavedPreview(certificate);
        var cards = Cards();
        Assert.True(cards.SaveDetails(certificate, original));
        var stored = Assert.Single(cards.List());
        var bytes = cards.LoadDetails(stored.Id)!;
        var restored = SavedCards.DecodeDetails(bytes, stored.CertificateDer!);
        Assert.All(bytes, b => Assert.Equal(0, b));
        if (accepted)
        {
            Assert.NotNull(restored);
            Assert.Equal(original, restored.SavedPreview(certificate));
        }
        else Assert.Null(restored);
        Assert.Equal(original, cards.LoadDetails(stored.Id));
    }

    [Fact]
    public void A_Romanian_card_is_a_saved_card_like_any_other_with_copies_of_its_own()
    {
        using var vectors = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec/vectors/cei-images.json")));
        byte[] Bytes(string key) => Convert.FromHexString(vectors.RootElement.GetProperty(key).GetString()!);
        var certificate = Bytes("certificate");
        var summary = CertificateSummary.FromDer(certificate);
        Assert.True(summary.IsRomanianCEI);
        var romanian = new IdentityDocument(Bytes("dg1"), Bytes("dg2"), null);
        var images = new RomanianCEIImages(romanian, Bytes("jpeg"), summary);
        var cards = Cards();

        // The same list, the same account name for its PIN: the SHA-1 of the signing certificate.
        _pins.Save("000000", summary.Sha1); // synthetic
        Assert.True(cards.RememberCard(summary));
        Assert.Equal("ro.cei.2025", File.ReadAllText(Path.Combine(_folder, summary.Sha1 + ".profile")));
        var listed = Assert.Single(cards.List());
        Assert.Equal((summary.Sha1, true, false), (listed.Id, listed.HasPin, listed.HasDetails));
        Assert.True(Assert.Single(cards.RegisteredCertificates()).IsRomanianCEI);

        // The photo and details, and the handwritten signature, are two copies: each is saved and deleted alone.
        Assert.False(cards.HasDetails(summary.Sha1) || cards.HasInk(summary.Sha1));
        Assert.True(cards.SaveDetails(certificate, images.Save(false)));
        Assert.True(cards.SaveInk(certificate, images.Save(true)));
        Assert.True(File.Exists(Path.Combine(_folder, summary.Sha1 + ".cei-details")));
        Assert.False(File.Exists(Path.Combine(_folder, summary.Sha1 + ".details")));
        Assert.True(Assert.Single(cards.List()).HasDetails);
        var restored = SavedCards.DecodeDetails(cards.LoadDetails(summary.Sha1), certificate);
        Assert.Equal("ROU", restored!.IssuingState);
        var ink = RomanianCEIImages.Restore(summary, null, cards.LoadInk(summary.Sha1));
        Assert.Equal(Bytes("jpeg"), ink.Handwriting);
        Assert.True(cards.DeleteDetails(summary.Sha1));
        Assert.True(cards.HasInk(summary.Sha1) && !cards.HasDetails(summary.Sha1));
        Assert.True(cards.DeleteInk(summary.Sha1));
        Assert.Single(cards.List());

        // A Moldovan card keeps no handwritten signature, and neither country's copy opens for the other's card.
        Assert.False(cards.SaveInk(s_ana, images.Save(true)));
        Assert.False(cards.HasInk(Ana));
        Assert.Null(SavedCards.DecodeDetails(romanian.SavedPreview(s_ana), s_ana));
        var moldovan = Parse(Dg1(Number.Replace("UTO", "MDA") + Dates.Replace("UTO", "MDA") + Names));
        Assert.Equal("MDA", moldovan.IssuingState);
        Assert.NotNull(SavedCards.DecodeDetails(moldovan.SavedPreview(s_ana), s_ana));
        Assert.Null(SavedCards.DecodeDetails(moldovan.SavedPreview(certificate), certificate));

        // Forgetting the card removes everything kept for it.
        Assert.True(cards.SaveDetails(certificate, images.Save(false)) && cards.SaveInk(certificate, images.Save(true)));
        Assert.True(cards.Forget(summary.Sha1));
        Assert.Empty(cards.List());
        Assert.Empty(Directory.GetFiles(_folder));
        Assert.False(_pins.Contains(summary.Sha1));
    }

    private sealed class Vault : IPinVault
    {
        private readonly Dictionary<string, string> _saved = new(StringComparer.Ordinal);
        public int Opened { get; private set; }
        public bool Refuses { get; set; }
        public void Save(string pin, string certificateSha1) => _saved[certificateSha1] = pin;
        public bool Contains(string certificateSha1) => _saved.ContainsKey(certificateSha1);
        public Task<string?> LoadAsync(string certificateSha1, string reason) { Opened++; return Task.FromResult<string?>(null); }
        public void Delete(string certificateSha1) { if (Refuses) throw new InvalidOperationException(); _saved.Remove(certificateSha1); }
        public void DeleteAll() => _saved.Clear();
        public IReadOnlyList<string> SavedCards() => [.. _saved.Keys];
    }
}
