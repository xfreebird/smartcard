using MoldSign.App.Presentation;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.Identity;
using static MoldSign.Core.Tests.IdentityFixtures;
using Card = MoldSign.Desktop.Identity.PhoneIdentityPreview.Card;
using Origin = MoldSign.Desktop.Identity.PhoneIdentityPreview.Origin;

namespace MoldSign.Core.Tests;

/// <summary>What may be shown for the connected phone's card. Fictional cards and in-memory replies only.</summary>
public class IdentityPhonePreviewTests
{
    private const string Holder = "0000000000001";

    private static Card Selection(string? holder = Holder, bool supportsImport = true)
    {
        using var card = new TestCard(holder is null ? "CN=EXEMPLU" : $"CN=EXEMPLU, OID.2.5.4.5={holder}");
        return new Card(CertificateSummary.FromDer(card.Certificate), supportsImport);
    }

    private static byte[] Copy(Card card, string? holder = Holder, string issuer = "MDA") =>
        Parse(Dg1(Number.Replace("UTO", issuer) + Dates.Replace("UTO", "MDA") + Names),
              details: holder is null ? null : Tlv(0x6B, Tlv(0x5F10, Utf8(holder)))).SavedPreview(card.Certificate.Der);

    private static Task Load(PhoneIdentityPreview preview, Card card, Origin source, byte[] bytes) =>
        preview.LoadAsync(card, source, _ => Task.FromResult((byte[])bytes.Clone()));

    private static async Task Expect(PhoneSignerFailureCode code, Func<Task> action) =>
        Assert.Equal(code, (await Assert.ThrowsAsync<PhoneSignerException>(action)).Code);

    private static void Hidden(PhoneIdentityPreview preview)
    {
        Assert.Null(preview.Document);
        Assert.Null(preview.Source);
        Assert.False(preview.Busy);
    }

    [Fact]
    public async Task AConnectedPhoneOffersExplicitImportThenShowsThePreviewOnlyForThatCard()
    {
        var preview = new PhoneIdentityPreview();
        var card = Selection();
        var certificate = card.Certificate;
        Assert.Null(PhoneDetailsOffer.For(preview, certificate, true));
        preview.Connect(card);
        Assert.Null(PhoneDetailsOffer.For(preview, certificate with { Der = [.. certificate.Der, 0] }, true));
        var import = PhoneDetailsOffer.For(preview, certificate, false)!;
        Assert.Equal(PhoneDetailsAction.Import, import.Action);
        Assert.False(import.CanAutoUnlock(preview, foreground: true, idle: true));
        await preview.LoadAsync(card, Origin.Phone, _ =>
        {
            Assert.True(PhoneDetailsOffer.For(preview, certificate, false)!.Busy);
            return Task.FromResult(Copy(card));
        });
        Assert.Equal(PhoneDetailsAction.View, PhoneDetailsOffer.For(preview, certificate, false)!.Action);
        Assert.Equal(PhoneDetailsAction.View, PhoneDetailsOffer.For(preview, certificate, true)!.Action);
        preview.Connect(null);
        Assert.Null(PhoneDetailsOffer.For(preview, certificate, true));
    }

    [Fact]
    public async Task AutoUnlockOnlyUsesTheLocalCopyOnceOnTheIdleForegroundScreen()
    {
        var preview = new PhoneIdentityPreview();
        var card = Selection(supportsImport: false);
        preview.Connect(card);
        Assert.Equal(PhoneDetailsAction.Unavailable, PhoneDetailsOffer.For(preview, card.Certificate, false)!.Action);
        var offer = PhoneDetailsOffer.For(preview, card.Certificate, true)!;
        Assert.Equal(PhoneDetailsAction.Unlock, offer.Action);
        Assert.False(offer.CanAutoUnlock(preview, foreground: false, idle: true));
        Assert.False(offer.CanAutoUnlock(preview, foreground: true, idle: false));
        Assert.True(offer.CanAutoUnlock(preview, foreground: true, idle: true));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            preview.LoadAsync(card, Origin.SavedCopy, _ => throw new OperationCanceledException()));
        Assert.False(offer.CanAutoUnlock(preview, foreground: true, idle: true));
        preview.Connect(new Card(card.Certificate, false));
        Assert.False(offer.CanAutoUnlock(preview, foreground: true, idle: true));
        Assert.True(PhoneDetailsOffer.For(preview, card.Certificate, true)!.CanAutoUnlock(preview, true, true));
    }

    [Fact]
    public async Task AnImportedCopyBelongsToOneConnectionAndItsBytesAreCleared()
    {
        var preview = new PhoneIdentityPreview();
        var changes = 0;
        preview.Changed += () => changes++;
        var card = Selection();
        var bytes = Copy(card);
        preview.Connect(card);
        Assert.True(preview.ShouldAutoUnlock);
        await preview.LoadAsync(card, Origin.Phone, _ => Task.FromResult(bytes));
        Assert.All(bytes, b => Assert.Equal(0, b));
        preview.Connect(card);
        Assert.Equal((Origin.Phone, Holder, false), (preview.Source, preview.Document!.PersonalNumber, preview.ShouldAutoUnlock));
        Assert.Equal(3, changes);
        preview.Connect(null);
        Hidden(preview);

        // The same card on a new connection is another selection.
        var again = new Card(card.Certificate, true);
        preview.Connect(again);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            preview.LoadAsync(card, Origin.Phone, _ => throw new InvalidOperationException("asked")));
        Assert.True(preview.ShouldAutoUnlock);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => preview.LoadAsync(again, Origin.SavedCopy, _ =>
        {
            preview.Connect(null);
            preview.Connect(card);
            return Task.FromResult(Copy(card));
        }));
        Hidden(preview);
        Assert.True(preview.ShouldAutoUnlock);
    }

    [Fact]
    public async Task ACopyOfAnotherCertificateHolderOrIssuerIsRefused()
    {
        var card = Selection();
        foreach (var source in (Origin[])[Origin.Phone, Origin.SavedCopy])
        {
            var preview = new PhoneIdentityPreview();
            preview.Connect(card);
            await Assert.ThrowsAsync<IdentityDocumentException>(() => Load(preview, card, source, Copy(Selection())));
            await Expect(PhoneSignerFailureCode.CardChanged, () => Load(preview, card, source, Copy(card, issuer: "UTO")));
            await Expect(PhoneSignerFailureCode.CardChanged, () => Load(preview, card, source, Copy(card, holder: "0000000000002")));
            Hidden(preview);
        }
        foreach (var (named, own) in ((string?, string?)[])[(null, Holder), (Holder, null), ("0000000000002", Holder), ("000000000000", "000000000000")])
        {
            var selected = Selection(own);
            var preview = new PhoneIdentityPreview();
            preview.Connect(selected);
            await Expect(PhoneSignerFailureCode.CardChanged, () => Load(preview, selected, Origin.Phone, Copy(selected, named)));
            Hidden(preview);
        }
    }

    [Fact]
    public async Task AnOlderPhoneStillAllowsTheSavedCopyWithoutDetails()
    {
        var preview = new PhoneIdentityPreview();
        var card = Selection(supportsImport: false);
        preview.Connect(card);
        await Expect(PhoneSignerFailureCode.Unsupported, () => Load(preview, card, Origin.Phone, []));
        await Load(preview, card, Origin.SavedCopy, Copy(card, holder: null));
        Assert.Equal(Origin.SavedCopy, preview.Source);
    }

    [Fact]
    public async Task ADeclinedPromptIsNotRepeatedByItself()
    {
        var preview = new PhoneIdentityPreview();
        var card = Selection();
        preview.Connect(card);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => preview.LoadAsync(card, Origin.SavedCopy, _ => throw new OperationCanceledException()));
        preview.Connect(card);
        Assert.False(preview.ShouldAutoUnlock);
        await Expect(PhoneSignerFailureCode.Declined, () =>
            preview.LoadAsync(card, Origin.Phone, _ => throw new PhoneSignerException(PhoneSignerFailureCode.Declined)));
        Hidden(preview);
        await Load(preview, card, Origin.SavedCopy, Copy(card));
        preview.Clear();
        Hidden(preview);
        Assert.False(preview.ShouldAutoUnlock);
    }

    [Fact]
    public async Task DelayedPortraitCannotReplaceANewerOneForTheSamePhoneAndCard()
    {
        var preview = new PhoneIdentityPreview();
        var card = Selection();
        preview.Connect(card);
        await Load(preview, card, Origin.SavedCopy, Copy(card));
        var first = preview.Document;
        var delayed = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var displayed = new List<string?>();
        var pending = preview.DecodePortraitAsync<string>(_ => delayed.Task, displayed.Add);
        preview.Clear();
        await Load(preview, card, Origin.Phone, Copy(card));
        Assert.NotSame(first, preview.Document);
        await preview.DecodePortraitAsync<string>(_ => Task.FromResult<string?>("new"), displayed.Add);
        delayed.SetResult("stale");
        await pending;
        Assert.Equal("new", Assert.Single(displayed));
    }

    [Fact]
    public async Task OneRequestRunsAtATimeAndClearRejectsADelayedReply()
    {
        var preview = new PhoneIdentityPreview();
        var card = Selection();
        preview.Connect(card);
        var reply = new TaskCompletionSource<byte[]>();
        CancellationToken asked = default;
        var request = preview.LoadAsync(card, Origin.Phone, token => { asked = token; return reply.Task; });
        Assert.True(preview.Busy);
        await Expect(PhoneSignerFailureCode.Busy, () => Load(preview, card, Origin.SavedCopy, []));
        preview.Clear();
        Assert.True(asked.IsCancellationRequested);
        var late = Copy(card);
        reply.SetResult(late);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => request);
        Assert.All(late, b => Assert.Equal(0, b));
        Hidden(preview);
    }
}
