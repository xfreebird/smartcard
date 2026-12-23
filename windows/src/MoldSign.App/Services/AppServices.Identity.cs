using System.Security.Cryptography;
using Microsoft.UI.Xaml.Media;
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
    private (PhoneIdentityPreview.Card Card, ImageSource? Portrait)? _phonePortrait;
    /// <summary>Demo only: the drawn portraits of the fictional cards whose details were opened.</summary>
    private readonly Dictionary<string, ImageSource> _demoPortraits = [];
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
        _unlock?.Lock();
        if (_demoPortraits.Count > 0) { _demoPortraits.Clear(); PublishDetails(); }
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
        item.Reader == reader && item.Certificate is { Der.Length: > 0 } found && found.Der.AsSpan().SequenceEqual(certificate));

    /// <summary>The reader that holds this card now, or null.</summary>
    public string? ReaderHolding(string certificateSha1) => State.WalletItems.FirstOrDefault(item =>
        item.Certificate is { Der.Length: > 0 } found && string.Equals(found.Sha1, certificateSha1, StringComparison.OrdinalIgnoreCase))?.Reader;

    /// <summary>The phone's live card, when it is this one.</summary>
    public PhoneIdentityPreview.Card? PhoneHolding(string certificateSha1) =>
        Phone.Preview.Selected is { } card && string.Equals(card.Certificate.Sha1, certificateSha1, StringComparison.OrdinalIgnoreCase) ? card : null;

    private void OnWalletForDetails(object? sender, EventArgs args)
    {
        if (_details is { } open && !IsInserted(open.Reader, open.Certificate)) CloseDetails();
    }

    public (IdentityDocument Document, bool FromSavedCopy)? DetailsOf(string reader, byte[] certificate) =>
        _details is { } open && open.Reader == reader && open.Certificate.AsSpan().SequenceEqual(certificate)
            ? (open.Document, open.FromSavedCopy) : null;

    /// <summary>The photo for the card on screen, while its details are open.</summary>
    public ImageSource? PortraitFor(string? reader, string? certificateSha1)
    {
        if (certificateSha1 is null) return null;
        if (IsDemo) return _demoPortraits.GetValueOrDefault(certificateSha1);
        if (reader is null)
            return _phonePortrait is { } phone && ReferenceEquals(phone.Card, Phone.Preview.Selected) && Phone.Preview.Document is not null
                && phone.Card.Certificate.Sha1 == certificateSha1 ? phone.Portrait : null;
        return _details is { } open && open.Reader == reader && Convert.ToHexString(SHA1.HashData(open.Certificate))
            .Equals(certificateSha1, StringComparison.OrdinalIgnoreCase) ? open.Portrait : null;
    }

    /// <summary>The document's last day for the card on screen (YYMMDD), while its details are open; null when not known.</summary>
    public string? DocumentExpiryFor(string? reader, CertificateSummary certificate)
    {
        if (IsDemo) return DemoIdentity.ExpiryOf(certificate);
        if (reader is not null) return DetailsOf(reader, certificate.Der)?.Document.ExpiryDate;
        return Phone.Preview.Selected?.Certificate.Sha1 == certificate.Sha1 ? Phone.Preview.Document?.ExpiryDate : null;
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
            if (Phone.Preview is { Document: { } document, Selected: { } card })
            {
                if (_phonePortrait?.Card == card) return;
                _phonePortrait = (card, null);
                var portrait = await CardPortrait.SourceAsync(document);
                if (_phonePortrait?.Card != card || Phone.Preview.Document is null) return;
                _phonePortrait = (card, portrait);
            }
            else _phonePortrait = null;
            DetailsChanged?.Invoke();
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
        if (Decode(bytes, certificate) is not { } document) return false;
        await OpenAsync(new OpenDetails(reader, certificate, document, FromSavedCopy: true));
        return true;
    }

    /// <summary>The same for the card on the phone.</summary>
    public Task OpenSavedPhoneDetailsAsync(PhoneIdentityPreview.Card card, CancellationToken cancellation)
    {
        var id = card.Certificate.Sha1;
        return Phone.Preview.LoadAsync(card, PhoneIdentityPreview.Origin.SavedCopy, async cancelled =>
            await Unlock.LoadAsync(card.Certificate.Der, id, Reader(id), silent: false, cancelled)
                ?? throw new PhoneSignerException(PhoneSignerFailureCode.NoCard), cancellation);
    }

    /// <summary>From Settings, without the card: for one window only, nothing stays open here.</summary>
    public async Task<IdentityDocument?> OpenLocalCopyAsync(SavedCard card, CancellationToken cancellation) =>
        card.CertificateDer is not { } certificate ? null
            : Decode(await Unlock.LoadLocalCopyAsync(card.Id, Reader(card.Id), cancellation), certificate);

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

    private static IdentityDocument? Decode(byte[]? bytes, byte[] certificate)
    {
        if (bytes is null) return null;
        try { return IdentityDocument.FromSavedPreview(bytes, certificate); }
        catch (IdentityDocumentException) { return null; }
        finally { CryptographicOperations.ZeroMemory(bytes); }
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
        DetailsChanged?.Invoke();
    }

    /// <summary>Deletes everything kept here for one card. Signed documents and the pairing with a phone stay.</summary>
    public bool ForgetCard(string id)
    {
        var forgotten = Cards.Forget(id) & Phone.ForgetCard(id);
        HideDetails(id);
        return forgotten;
    }
}
