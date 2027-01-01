using System.Security.Cryptography;
using Microsoft.UI.Xaml.Media;
using MoldSign.App.Presentation;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop;
using MoldSign.Desktop.Identity;

namespace MoldSign.App.Services;

/// <summary>
/// The photo and details of a card: read from its chip, opened from a protected copy or sent by the phone, always
/// because the person asked and never as a part of signing. What is open stays in memory for the card it belongs to,
/// and is gone when the card leaves, the computer locks or sleeps, or the time to keep it open ran out.
/// </summary>
public sealed partial class AppServices
{
    private sealed record OpenDetails(string Reader, byte[] Certificate, IdentityDocument Document, bool FromSavedCopy)
    {
        public ImageSource? Portrait { get; set; }
    }

    private OpenDetails? _details;

    // The handwritten signature of a Romanian identity card, open in memory for the card it was read from: one
    // more picture a stamp of that card can show. It is closed with everything else that shows a card's details.
    private RomanianCEIImages? _ink;
    /// <summary>The reader it was read in; null when it was opened from the saved copy.</summary>
    private string? _inkReader;
    private int _inkGeneration;

    /// <summary>The open handwritten signature of exactly this card, or null.</summary>
    internal RomanianCEIImages? OpenInk(CertificateSummary card) =>
        _ink is { Handwriting: not null } open && card.IsRomanianCEI && open.Signer.Der.AsSpan().SequenceEqual(card.Der) ? open : null;

    private void KeepInk(RomanianCEIImages images, string? reader)
    {
        var generation = ++_inkGeneration;
        _ink = images;
        _inkReader = reader;
        var duration = Unlock.Minutes;
        if (duration > 0)
        {
            var timer = _ui.CreateTimer();
            timer.Interval = TimeSpan.FromMinutes(duration);
            timer.IsRepeating = false;
            timer.Tick += (_, _) => { if (generation == _inkGeneration) LockInk(); };
            timer.Start();
        }
        PublishDetails();
    }

    private void LockInk()
    {
        _inkGeneration++;
        if (_ink is null) return;
        _ink = null;
        _inkReader = null;
        PublishDetails();
    }

    /// <summary>A sealed copy of the card's handwritten signature is kept on this computer.</summary>
    internal bool HasSavedInk(string certificateSha1) => !IsDemo && Cards.HasInk(certificateSha1);

    /// <summary>
    /// The handwritten signature for a stamp of this card: what is open, else the saved copy after Windows Hello.
    /// Null when there is neither; cancelling throws.
    /// </summary>
    internal async Task<RomanianCEIImages?> UnlockInkAsync(CertificateSummary card, CancellationToken cancellation)
    {
        if (OpenInk(card) is { } open) return open;
        if (IsDemo || !card.IsRomanianCEI || !Cards.HasInk(card.Sha1)) return null;
        if (!await ConfirmAsync()) throw new OperationCanceledException();
        cancellation.ThrowIfCancellationRequested();
        if (Cards.LoadInk(card.Sha1) is not { } bytes) return null;
        RomanianCEIImages images;
        // The core checks that the copy belongs to this certificate.
        try { images = RomanianCEIImages.Restore(card, null, bytes); }
        catch (IdentityDocumentException) { return null; }
        finally { CryptographicOperations.ZeroMemory(bytes); }
        KeepInk(images, null);
        return images;
    }

    /// <summary>Saves the open handwritten signature of this card as its protected copy.</summary>
    internal bool SaveInk(CertificateSummary card)
    {
        if (IsDemo || OpenInk(card) is not { } images) return false;
        var bytes = images.Save(ink: true);
        try { return Cards.SaveInk(card.Der, bytes); }
        finally { CryptographicOperations.ZeroMemory(bytes); DetailsChanged?.Invoke(); }
    }

    /// <summary>Deletes the saved copy; what is open stays until it is locked.</summary>
    internal bool DeleteInk(string id)
    {
        var deleted = Cards.DeleteInk(id);
        DetailsChanged?.Invoke();
        return deleted;
    }
    private ImageSource? _phonePortrait;
    /// <summary>Demo only: the drawn portraits of the fictional cards whose details were opened.</summary>
    private readonly Dictionary<string, ImageSource> _demoPortraits = [];
    /// <summary>Saved copies unlocked without their cards, shown on those saved faces only.</summary>
    private OpenSavedCopies<ImageSource>? _openCopies;
    private SessionWatch? _sessionWatch;
    private IdentityUnlockSession? _unlock;

    /// <summary>How long a confirmation with Windows Hello covers the same card's saved copy.</summary>
    public IdentityUnlockSession Unlock => _unlock ??= CreateUnlock();

    /// <summary>The open details, their picture or the saved cards changed. UI thread.</summary>
    public event Action? DetailsChanged;

    /// <summary>The computer locked, slept or the person pressed "Lock now": close what shows a card's details.</summary>
    public event Action? DetailsLocked;

    private IdentityUnlockSession CreateUnlock()
    {
        var session = new IdentityUnlockSession(Settings.DetailsUnlockMinutes, context: SynchronizationContext.Current
            ?? new Microsoft.UI.Dispatching.DispatcherQueueSynchronizationContext(_ui));
        session.Expired += certificate =>
        {
            if (_details is { } open && open.Certificate.AsSpan().SequenceEqual(certificate)) CloseDetails();
            if (Phone.Preview.Selected is { } card && card.Certificate.Der.AsSpan().SequenceEqual(certificate)) Phone.Preview.Clear();
        };
        _openCopies = new OpenSavedCopies<ImageSource>(session);
        _openCopies.Expired += PublishDetails;
        return session;
    }

    private void StartDetails()
    {
        if (IsDemo) return;
        Signing.IdentityConnect = reader => WinSCardTransport.Connect(new WinSCardOptions { ReaderName = reader, Exclusive = true });
        Phone.Preview.Changed += OnPhonePreviewChanged;
        _sessionWatch = SessionWatch.Start(LockDetails, () => _unlock?.ExpireDue());
    }

    private void StopDetails()
    {
        Phone.Preview.Changed -= OnPhonePreviewChanged;
        _phonePortrait = null;
        _sessionWatch?.Dispose();
        LockDetails();
    }

    public void SetDetailsUnlockMinutes(int minutes)
    {
        Settings.DetailsUnlockMinutes = IdentityUnlockSession.Duration(minutes);
        Settings.Save();
        LockDetails();
        Unlock.Configure(Settings.DetailsUnlockMinutes);
    }

    public void LockDetails()
    {
        LockInk();
        _unlock?.Lock();
        var hidden = _demoPortraits.Count > 0 | _openCopies?.Clear() == true;
        _demoPortraits.Clear();
        if (hidden) PublishDetails();
        CloseDetails();
        if (Phone.Preview.Document is not null || Phone.Preview.Busy) Phone.Preview.Clear();
        DetailsLocked?.Invoke();
    }

    private void CloseDetails()
    {
        if (_details is null) return;
        _details = null;
        PublishDetails();
    }

    private void PublishDetails()
    {
        State.RefreshWalletContent();
        DetailsChanged?.Invoke();
    }

    /// <summary>The card is still the one that was read, in the same reader.</summary>
    private bool IsInserted(string reader, byte[] certificate) => State.WalletItems.Any(item =>
        item.Reader == reader && item.Certificate is { Der.Length: > 0, IsUsbToken: false } found && found.Der.AsSpan().SequenceEqual(certificate));

    /// <summary>The reader that holds this card now, or null.</summary>
    public string? ReaderHolding(string certificateSha1) => State.WalletItems.FirstOrDefault(item =>
        item.Certificate is { Der.Length: > 0, IsUsbToken: false } found && string.Equals(found.Sha1, certificateSha1, StringComparison.OrdinalIgnoreCase))?.Reader;

    /// <summary>The phone's live card, when it is this one.</summary>
    public PhoneIdentityPreview.Card? PhoneHolding(string certificateSha1) =>
        Phone.Preview.Selected is { } card && string.Equals(card.Certificate.Sha1, certificateSha1, StringComparison.OrdinalIgnoreCase) ? card : null;

    private void OnWalletForDetails(object? sender, EventArgs args)
    {
        if (_details is { } open && !IsInserted(open.Reader, open.Certificate)) CloseDetails();
        if (_inkReader is { } reader && _ink is { } images && !IsInserted(reader, images.Signer.Der)) LockInk();
    }

    public (IdentityDocument Document, bool FromSavedCopy)? DetailsOf(string reader, byte[] certificate) =>
        _details is { } open && open.Reader == reader && open.Certificate.AsSpan().SequenceEqual(certificate)
            ? (open.Document, open.FromSavedCopy) : null;

    // Cached certificates remain visible between connections. Neither a preview nor a
    // sharing request may use them until the exact certificate is live on the paired session.
    internal bool IsLivePhoneCard(PhoneIdentityPreview.Card card) =>
        !_disposed && !IsDemo && UsePhone && Phone.SessionFor(card) is not null;

    internal bool CanOpenPhoneDetails => _mainWindowVisible && !IsOperationActive && _phoneCancel is null
        && Volatile.Read(ref _bridgePhoneRequests) == 0 && Phone.Stage is null && Phone.Pairing is null;

    internal PhoneDetailsOffer? PhoneOffer(CertificateSummary? displayed)
    {
        if (displayed is null || Phone.Preview.Selected is not { } card || !IsLivePhoneCard(card)) return null;
        return PhoneDetailsOffer.For(Phone.Preview, displayed, Cards.HasDetails(card.Certificate.Sha1));
    }

    private bool ShowsPhoneDocument(CertificateSummary certificate) =>
        Phone.Preview.Selected is { } card && IsLivePhoneCard(card)
            && card.Certificate.Der.AsSpan().SequenceEqual(certificate.Der) && Phone.Preview.Document is not null;

    /// <summary>The photo for the card on screen, while its details are open.</summary>
    public ImageSource? PortraitFor(string? reader, CertificateSummary? certificate)
    {
        if (certificate is null) return null;
        if (IsDemo) return _demoPortraits.GetValueOrDefault(certificate.Sha1);
        if (reader is null) return ShowsPhoneDocument(certificate) ? _phonePortrait : null;
        return DetailsOf(reader, certificate.Der) is not null ? _details?.Portrait : null;
    }

    /// <summary>The document's last day for the card on screen (YYMMDD), while its details are open.</summary>
    public string? DocumentExpiryFor(string? reader, CertificateSummary certificate)
    {
        if (IsDemo) return DemoIdentity.ExpiryOf(certificate);
        if (reader is not null) return DetailsOf(reader, certificate.Der)?.Document.ExpiryDate;
        return ShowsPhoneDocument(certificate) ? Phone.Preview.Document?.ExpiryDate : null;
    }

    private async Task OpenAsync(OpenDetails details)
    {
        if (_disposed || !IsInserted(details.Reader, details.Certificate)) throw new OperationCanceledException();
        _details = details;
        PublishDetails();
        var portrait = await CardPortrait.SourceAsync(details.Document);
        if (!ReferenceEquals(_details, details)) return;
        details.Portrait = portrait;
        PublishDetails();
    }

    private async void OnPhonePreviewChanged()
    {
        try
        {
            _phonePortrait = null;
            DetailsChanged?.Invoke();
            if (Phone.Preview.Document is null) return;
            await Phone.Preview.DecodePortraitAsync<ImageSource>(CardPortrait.SourceAsync, portrait =>
            {
                _phonePortrait = portrait;
                DetailsChanged?.Invoke();
            });
        }
        catch (Exception error) { AppLog.Error(error); }
    }

    /// <summary>The made-up details of a fictional card. No reader, vault or saved copy is involved.</summary>
    public async Task<IdentityDocument?> OpenDemoDetailsAsync(CertificateSummary certificate)
    {
        if (!IsDemo || DemoIdentity.Person(certificate) is not { } person) return null;
        var drawn = await File.ReadAllBytesAsync(Path.Combine(AppContext.BaseDirectory, "Assets", "Demo", $"portrait-{person}.jpg"));
        if (DemoIdentity.Document(certificate, drawn) is not { } document) return null;
        if (await CardPortrait.SourceAsync(document) is { } portrait && !_disposed)
        {
            _demoPortraits[certificate.Sha1] = portrait;
            PublishDetails();
        }
        return document;
    }

    /// <summary>Whether the details can be opened without the card: a saved copy, or a fictional card.</summary>
    public bool HasSavedDetails(string certificateSha1) => IsDemo || Cards.HasDetails(certificateSha1);

    /// <summary>
    /// The photo, details and handwritten signature of a Romanian identity card, read with the number printed on
    /// the card (CAN). No PIN is asked. One attempt, never repeated by itself. A card that does not give them
    /// through the reader says so (<see cref="CardErrorKind.ContactlessOnly"/>): nothing open or saved changes then.
    /// </summary>
    internal async Task ReadRomanianDetailsAsync(string reader, byte[] certificate, string can, CancellationToken cancellation)
    {
        if (IsDemo || IsOperationActive || !IsInserted(reader, certificate)) throw new TravelDocumentException(TravelDocumentFailure.ReaderBusy);
        SetBusy(true);
        Interlocked.Increment(ref _activeOperations);
        RomanianCEIImages images;
        try
        {
            images = await Task.Run(() => Signing.ReadRomanianImages(reader, certificate, can, cancellation), CancellationToken.None);
        }
        finally { Interlocked.Decrement(ref _activeOperations); SetBusy(false); }
        cancellation.ThrowIfCancellationRequested();
        if (images.Document is not { } document) throw new IdentityDocumentException();
        await OpenAsync(new OpenDetails(reader, certificate, document, FromSavedCopy: false));
        if (images.Handwriting is not null) KeepInk(images, reader);
    }

    /// <summary>Reads the chip with what is printed on the card. One attempt, never repeated by itself.</summary>
    public async Task ReadDetailsAsync(string reader, byte[] certificate, IdentityDocumentFields fields, CancellationToken cancellation)
    {
        if (IsDemo || IsOperationActive || !IsInserted(reader, certificate)) throw new TravelDocumentException(TravelDocumentFailure.ReaderBusy);
        SetBusy(true);
        Interlocked.Increment(ref _activeOperations);
        IdentityDocument document;
        try
        {
            document = await Task.Run(() => Signing.ReadIdentityDocument(reader, certificate, fields.DocumentNumber, fields.BirthDate,
                fields.ExpiryDate, cancellation), CancellationToken.None);
        }
        finally { Interlocked.Decrement(ref _activeOperations); SetBusy(false); }
        cancellation.ThrowIfCancellationRequested();
        await OpenAsync(new OpenDetails(reader, certificate, document, FromSavedCopy: false));
    }

    /// <summary>Opens the saved copy for the card in a reader; Windows Hello first, unless an earlier confirmation still holds.</summary>
    /// <returns>False when the copy could not be opened. Cancelling throws.</returns>
    public async Task<bool> OpenSavedDetailsAsync(string reader, byte[] certificate, bool silent, CancellationToken cancellation)
    {
        var id = SavedCards.IdOf(certificate);
        var bytes = await Unlock.LoadAsync(certificate, id, Reader(id), silent, cancellation);
        if (SavedCards.DecodeDetails(bytes, certificate) is not { } document) return false;
        await OpenAsync(new OpenDetails(reader, certificate, document, FromSavedCopy: true));
        return true;
    }

    /// <summary>The same for the card on the phone.</summary>
    public Task OpenSavedPhoneDetailsAsync(PhoneIdentityPreview.Card card, CancellationToken cancellation)
    {
        if (!CanOpenPhoneDetails || !IsLivePhoneCard(card)) throw new OperationCanceledException();
        var id = card.Certificate.Sha1;
        return Phone.Preview.LoadAsync(card, PhoneIdentityPreview.Origin.SavedCopy, async cancelled =>
            await Unlock.LoadAsync(card.Certificate.Der, id, Reader(id), silent: false, cancelled)
                ?? throw new PhoneSignerException(PhoneSignerFailureCode.NoCard), cancellation);
    }

    /// <summary>
    /// Without the card. The saved face of exactly this certificate shows the photo as long as the confirmation holds;
    /// with "every time" only the window that asked does.
    /// </summary>
    public async Task<(IdentityDocument Document, ImageSource? Portrait)?> OpenLocalCopyAsync(SavedCard card, CancellationToken cancellation)
    {
        if (card.CertificateDer is not { } certificate ||
            SavedCards.DecodeDetails(await Unlock.LoadLocalCopyAsync(card.Id, Reader(card.Id), cancellation), certificate) is not { } document) return null;
        var portrait = await CardPortrait.SourceAsync(document);
        cancellation.ThrowIfCancellationRequested();
        if (!_disposed && _openCopies?.Keep(card.Id, certificate, document, portrait) == true) PublishDetails();
        return (document, portrait);
    }

    /// <summary>What an unlocked saved face shows; nothing for any other certificate, and nothing once locked.</summary>
    internal (ImageSource? Portrait, string? Expiry) OpenSavedFace(CertificateSummary certificate)
    {
        if (IsDemo) return _demoPortraits.TryGetValue(certificate.Sha1, out var drawn) ? (drawn, DemoIdentity.ExpiryOf(certificate)) : default;
        return _openCopies?.Find(certificate.Der) is { } open ? (open.Portrait, open.Document.ExpiryDate) : default;
    }

    internal bool IsSavedFaceOpen(CertificateSummary certificate) =>
        IsDemo ? _demoPortraits.ContainsKey(certificate.Sha1) : _openCopies?.Find(certificate.Der) is not null;

    private IdentityUnlockSession.Reader Reader(string id) => async (confirmed, revoked) =>
    {
        if (IsDemo || !Cards.HasDetails(id)) return null;
        if (!confirmed && !await ConfirmAsync()) return null;
        revoked.ThrowIfCancellationRequested();
        return Cards.LoadDetails(id);
    };

    private Task<bool> ConfirmAsync()
    {
#if DEBUG
        // Isolated tests with a fictional card on a computer without Windows Hello.
        if (AppSettings.IsolatedTestPreferences && Environment.GetEnvironmentVariable("MSIGN_TEST_HELLO") is { } answer)
            return Task.FromResult(answer == "1");
#endif
        return WindowsHello.ConfirmAsync(App.Current.MainWindowHandle, Loc.Get("identity_unlock_reason"));
    }

    /// <summary>Saves the open details of a card as its protected copy.</summary>
    public bool SaveDetails(IdentityDocument document, byte[] certificate)
    {
        if (IsDemo) return false;
        var bytes = document.SavedPreview(certificate);
        try { return Cards.SaveDetails(certificate, bytes); }
        finally { CryptographicOperations.ZeroMemory(bytes); DetailsChanged?.Invoke(); }
    }

    /// <summary>Deletes a card's saved copy, ends its confirmation and hides the open details.</summary>
    public bool DeleteDetails(string id)
    {
        var deleted = Cards.DeleteDetails(id);
        HideDetails(id);
        return deleted;
    }

    /// <summary>Hides a card's open details; a saved copy stays.</summary>
    public void HideDetails(string id)
    {
        _unlock?.Forget(id);
        if (_details is { } open && string.Equals(SavedCards.IdOf(open.Certificate), id, StringComparison.OrdinalIgnoreCase)) CloseDetails();
        if (PhoneHolding(id) is not null) Phone.Preview.Clear();
        if (_ink is { } ink && string.Equals(ink.Signer.Sha1, id, StringComparison.OrdinalIgnoreCase)) LockInk();
        _openCopies?.Remove(id);
        _demoPortraits.Remove(id);
        PublishDetails();
    }

    /// <summary>Deletes everything kept here for one card. Signed documents and the pairing with a phone stay.</summary>
    public bool ForgetCard(string id)
    {
        var forgotten = Cards.Forget(id) & Phone.ForgetCard(id);
        HideDetails(id);
        return forgotten;
    }
}
