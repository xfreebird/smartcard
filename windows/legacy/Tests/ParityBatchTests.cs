using System.Security.Cryptography;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class LegacySigningTests
{
    private static LegacyBatchItem[] Batch() =>
        [new("first.pdf", new(), Convert.ToHexString(SHA256.HashData(MinimalPdf()))),
         new("second.txt", new(LegacySignatureFormat.XadesBes), Convert.ToHexString(SHA256.HashData("example"u8)))];

    [Fact]
    public void Batch_freezes_the_order_formats_and_stamp_editor_state()
    {
        using var signer = new TestIdentity();
        var selected = new LegacyCertificate(EidReader, Hex.Decode(EidAtr), signer.Certificate, null);
        var pages = new List<int> { 2 };
        var places = new Dictionary<int, PdfStampRect> { [2] = new(.2, .2, .3, .1) };
        var items = Batch();
        items[0] = items[0] with { Options = new(Stamp: new PdfStampPlacement(OtherPages: pages, PagePlaces: places)) };
        var approvals = 0;
        using var batch = new LegacyBatchConsent(selected, items, (_, shown) =>
        {
            approvals++;
            Assert.True(Assert.IsAssignableFrom<IList<LegacyBatchItem>>(shown).IsReadOnly);
            Assert.Equal(["first.pdf", "second.txt"], shown.Select(item => item.Path));
            Assert.Equal(LegacySignatureFormat.XadesBes, shown[1].Options.Format);
            var stamp = Assert.IsType<PdfStampPlacement>(shown[0].Options.Stamp);
            Assert.Equal(2, Assert.Single(stamp.OtherPages!));
            Assert.Equal(new PdfStampRect(.2, .2, .3, .1), stamp.PlaceOn(2));
            return new string('0', 4);
        });
        Array.Reverse(items);
        pages.Clear();
        places.Clear();
        Assert.Equal("first.pdf", batch.Items[0].Path);
        Assert.False(batch.IsEnded);
        Assert.NotNull(batch.Request(0, selected));
        Assert.NotNull(batch.Request(1, selected));
        Assert.True(batch.IsEnded);
        Assert.Null(batch.Request(1, selected));
        Assert.Equal(1, approvals);
    }

    [Fact]
    public void Unbound_files_require_fresh_approval_and_partial_hashes_are_rejected()
    {
        using var signer = new TestIdentity();
        var selected = new LegacyCertificate(EidReader, Hex.Decode(EidAtr), signer.Certificate, null);
        var items = Batch();
        items[1] = items[1] with { InputSha256 = null };
        var approvals = 0;
        using var batch = new LegacyBatchConsent(selected, items, (_, shown) =>
        {
            Assert.Equal(items[approvals++], Assert.Single(shown));
            return new string('0', 4);
        });
        Assert.NotNull(batch.Request(0, selected));
        Assert.NotNull(batch.Request(1, selected));
        Assert.Equal(2, approvals);
        foreach (var invalid in new[] { "", items[0].InputSha256![..16], new string('x', 64) })
        {
            var malformed = items[1] with { InputSha256 = invalid };
            Assert.Throws<ArgumentException>(() => new LegacyBatchConsent(selected, [malformed], (_, _) => null));
        }
    }

    [Fact]
    public void A_file_skipped_before_first_consent_is_excluded_from_approval()
    {
        using var signer = new TestIdentity();
        var selected = new LegacyCertificate(EidReader, Hex.Decode(EidAtr), signer.Certificate, null);
        var items = Batch();
        var approvals = 0;
        using var batch = new LegacyBatchConsent(selected, [new("skipped.pdf", new()), .. items], (_, shown) =>
        {
            Assert.Equal(items, shown);
            approvals++;
            return new string('0', 4);
        });
        batch.Skip(0);
        Assert.NotNull(batch.Request(1, selected));
        Assert.NotNull(batch.Request(2, selected));
        Assert.Equal(1, approvals);
        Assert.True(batch.IsEnded);
    }

    [Theory]
    [InlineData(LegacySignatureFormat.PadesT, XadesPackaging.Detached)]
    [InlineData(LegacySignatureFormat.XadesBes, XadesPackaging.Detached)]
    [InlineData(LegacySignatureFormat.XadesT, XadesPackaging.Enveloping)]
    [InlineData(LegacySignatureFormat.XadesC, XadesPackaging.Detached)]
    public void Replaced_later_file_stops_before_connecting_or_requesting_the_cached_PIN(
        LegacySignatureFormat format, XadesPackaging packaging)
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var cards = new List<Eid>();
        var service = Service(signer, pki, () =>
        {
            var card = new Eid(signer);
            cards.Add(card);
            return card;
        });
        var selected = Assert.Single(service.Certificates(EidReader));
        var first = files.Write("first.pdf", MinimalPdf());
        var pdf = format == LegacySignatureFormat.PadesT;
        var original = pdf ? MinimalPdf() : "alpha"u8.ToArray();
        var second = files.Write(pdf ? "second.pdf" : "second.txt", original);
        var output = Path.Combine(files.DirectoryPath, pdf ? "signed.pdf" : "signed.xml");
        LegacyBatchItem[] items =
        [
            new(first, new(), LegacySigningService.InputSha256(first).ToLowerInvariant()),
            new(second, new(format, packaging), LegacySigningService.InputSha256(second))
        ];
        Assert.Equal(Convert.ToHexString(SHA256.HashData(original)), items[1].InputSha256);
        var approvals = 0;
        using var batch = new LegacyBatchConsent(selected, items, (_, shown) =>
        {
            Assert.Equal(items, shown);
            approvals++;
            return new string('0', 4);
        });
        service.SignFile(first, Path.Combine(files.DirectoryPath, "approved.pdf"), selected,
            current => batch.Request(0, current), items[0].Options, items[0].InputSha256);
        Assert.Equal(1, approvals);
        var count = cards.Count;
        // Replace the data while keeping the path, length and last-write time unchanged.
        var modified = File.GetLastWriteTimeUtc(second);
        if (pdf) original[original.AsSpan().IndexOf("Hello"u8)] ^= 1;
        else original[0] ^= 1;
        File.WriteAllBytes(second, original);
        File.SetLastWriteTimeUtc(second, modified);
        var item = batch.Items[1];
        var steps = new List<SigningStep>();
        service.Progress = steps.Add;
        var error = Assert.Throws<CardException>(() => service.SignFile(item.Path, output, selected,
            current => batch.Request(1, current), item.Options, expectedInputSha256: item.InputSha256));
        Assert.Equal(CardErrorKind.Format, error.Kind);
        Assert.False(batch.IsEnded);
        batch.Skip(1);
        Assert.True(batch.IsEnded);
        Assert.Empty(steps);
        Assert.Equal(count, cards.Count);
        Assert.Equal(1, cards.Sum(card => card.PinAttempts));
        Assert.Equal(1, approvals);
        Assert.Equal(1, signer.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
        Assert.False(File.Exists(output));
    }

    [Fact]
    public void Renewals_changed_readers_roles_and_families_cannot_receive_the_batch_PIN()
    {
        using var signer = new TestIdentity(withSecond: true);
        using var pki = new FakePki(signer);
        var service = Service(signer, pki, () => new SimulatedIDPrime(signer));
        service.ExperimentalTokens = true;
        var choices = service.Certificates(SimulatedIDPrime.Name);
        var selected = Assert.Single(choices, c => !c.UsesSignaturePin);
        var roleService = Service(signer, pki, () =>
        {
            var token = new SimulatedIDPrime(signer);
            token.Files[5][15] = 3;
            return token;
        });
        roleService.ExperimentalTokens = true;
        var changedRole = Assert.Single(roleService.Certificates(SimulatedIDPrime.Name), c => c.Sha256 == selected.Sha256);
        Assert.True(changedRole.UsesSignaturePin);
        var eid = new LegacyCertificate(SimulatedIDPrime.Name, Hex.Decode(EidAtr), selected.CopyDer(), null);
        var moved = new LegacyCertificate(SimulatedIDPrime.Name.ToUpperInvariant(), Hex.Decode(EidAtr), selected.CopyDer(), null);
        var renewal = new LegacyCertificate(SimulatedIDPrime.Name, Hex.Decode(EidAtr), signer.Second!.Certificate, null);
        foreach (var (first, second) in new[] { (selected, changedRole), (selected, eid), (eid, moved), (eid, renewal) })
        {
            using var batch = new LegacyBatchConsent(first, Batch(), (_, _) => SimulatedIDPrime.UserPin);
            Assert.NotNull(batch.Request(0, first));
            var failure = Assert.Throws<CardException>(() => batch.Request(1, second));
            Assert.Equal(CardErrorKind.CardChanged, failure.Kind);
            Assert.Null(batch.Request(1, first));
        }
        Assert.Equal(0, signer.SignCalls + pki.TimestampRequests);
    }

    [Fact]
    public void Cancel_reorder_invalid_PIN_or_disposal_ends_the_batch_and_skip_is_ordered()
    {
        using var signer = new TestIdentity();
        var selected = new LegacyCertificate(EidReader, Hex.Decode(EidAtr), signer.Certificate, null);
        LegacyBatchConsent Create(Func<string?> approve) => new(selected, Batch(), (_, _) => approve());
        using var cancelled = Create(() => null);
        Assert.Null(cancelled.Request(0, selected));
        Assert.Null(cancelled.Request(1, selected));
        using var invalid = Create(() => "invalid");
        Assert.Equal(CardErrorKind.InvalidPinFormat,
            Assert.Throws<CardException>(() => invalid.Request(0, selected)).Kind);
        Assert.Null(invalid.Request(1, selected));
        using var reordered = Create(() => throw new InvalidOperationException("Unexpected consent"));
        Assert.Null(reordered.Request(1, selected));
        Assert.Null(reordered.Request(0, selected));
        using var replay = Create(() => new string('0', 4));
        Assert.NotNull(replay.Request(0, selected));
        Assert.Null(replay.Request(0, selected));
        Assert.Null(replay.Request(1, selected));
        using var skipped = Create(() => new string('0', 4));
        skipped.Skip(0);
        Assert.NotNull(skipped.Request(1, selected));
        using var afterConsent = Create(() => new string('0', 4));
        Assert.NotNull(afterConsent.Request(0, selected));
        afterConsent.Skip(0);
        Assert.False(afterConsent.IsEnded);
        Assert.NotNull(afterConsent.Request(1, selected));
        using var wrongSkip = Create(() => throw new InvalidOperationException("Unexpected consent"));
        wrongSkip.Skip(1);
        Assert.Null(wrongSkip.Request(0, selected));
        using var oldSkip = new LegacyBatchConsent(selected, [.. Batch(), new("third.pdf", new())], (_, _) => null);
        oldSkip.Skip(0);
        oldSkip.Skip(1);
        oldSkip.Skip(0);
        Assert.True(oldSkip.IsEnded);
        LegacyBatchConsent? session = null;
        using var closed = session = Create(() => { session!.Dispose(); return new string('0', 4); });
        Assert.Null(closed.Request(0, selected));
        Assert.Null(closed.Request(1, selected));
    }

    [Theory]
    [InlineData("user", 1)]
    [InlineData("signature", 2)]
    [InlineData("java", 2)]
    [InlineData("acs", 2)]
    public void Mixed_batch_checks_each_live_card_and_prompts_per_device_role(string mode, int expectedApprovals)
    {
        using var signer = new TestIdentity(withSecond: true);
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var client = mode is "java" or "acs";
        var reader = mode switch { "java" => "SafeNet Token JC 0", "acs" => "ACS CryptoMate64 0", _ => SimulatedIDPrime.Name };
        var atr = mode == "acs" ? "3BBE18000041052000A1B2C3D4E5F600009000" : "3BD518008131FE7D8073C82110F4";
        var provider = new Provider(signer, reader);
        var tokens = new List<SimulatedIDPrime>();
        var service = Service(signer, pki, () =>
        {
            if (client) return new ReadOnlyTransport(reader, atr);
            var token = new SimulatedIDPrime(signer);
            tokens.Add(token);
            return token;
        }, _ => provider);
        service.ExperimentalTokens = service.SafeNetClientEnabled = service.CryptoMateClientEnabled = true;
        var actual = mode == "signature" ? signer.Second! : signer;
        var selected = Assert.Single(service.Certificates(reader), c => c.Sha256 == Fingerprint(actual));
        var items = Batch();
        items[0] = items[0] with { Path = files.Write("first.pdf", MinimalPdf()) };
        items[1] = items[1] with { Path = files.Write("second.txt", "example"u8.ToArray()) };
        var approvals = 0;
        using var batch = new LegacyBatchConsent(selected, items, (live, shown) =>
        {
            Assert.Equal(selected.Sha256, live.Sha256);
            if (expectedApprovals == 1) Assert.Equal(items, shown);
            else Assert.Equal(items[approvals], Assert.Single(shown));
            approvals++;
            return client ? FixturePin : live.UsesSignaturePin ? SimulatedIDPrime.SignaturePin : SimulatedIDPrime.UserPin;
        });
        for (var i = 0; i < batch.Items.Count; i++)
        {
            var item = batch.Items[i];
            var output = Path.Combine(files.DirectoryPath, i == 0 ? "first-signed.pdf" : "second-signed.xml");
            service.SignFile(item.Path, output, selected, current => batch.Request(i, current), item.Options, item.InputSha256);
            var report = Assert.Single(LegacyVerification.VerifyFile(output, i == 0 ? null : [item.Path]));
            Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        }
        Assert.Equal(expectedApprovals, approvals);
        Assert.Equal(2, actual.SignCalls);
        Assert.Equal(2, tokens.Sum(t => t.PinAttempts) + provider.LoginCount);
        Assert.Equal(1, pki.TimestampRequests);
        Assert.Null(batch.Request(0, selected));
    }
}
