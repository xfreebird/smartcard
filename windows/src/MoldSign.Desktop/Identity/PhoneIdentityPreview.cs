using System.Security.Cryptography;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Desktop.Identity;

/// <summary>
/// The portrait and details shown for the card of the connected phone. The phone's last certificate can stay known
/// between connections; a portrait is scoped more narrowly, to one live connection and one card selection.
/// Every member is used on the UI thread; <see cref="Changed"/> is raised there.
/// </summary>
public sealed class PhoneIdentityPreview
{
    /// <summary>One card on one live connection. A reconnection with the same card is another selection.</summary>
    public sealed class Card(CertificateSummary certificate, bool supportsImport)
    {
        public CertificateSummary Certificate { get; } = certificate;
        /// <summary>The phone can be asked for the preview it saved.</summary>
        public bool SupportsImport { get; } = supportsImport;
    }

    public enum Origin
    {
        /// <summary>The copy saved on this computer.</summary>
        SavedCopy,
        /// <summary>The phone, after its owner approved there.</summary>
        Phone,
    }

    private CancellationTokenSource? _request;

    public event Action? Changed;

    public Card? Selected { get; private set; }
#if !LEGACY
    public RomanianCEIImages? Romanian { get; private set; }
#endif
    public IdentityDocument? Document { get; private set; }
    /// <summary>Where <see cref="Document"/> came from.</summary>
    public Origin? Source { get; private set; }
    /// <summary>A saved copy may be opened without a click, once per connection. A declined prompt is not repeated.</summary>
    public bool ShouldAutoUnlock { get; private set; }
    public bool Busy => _request is not null;

    /// <summary>The card now live, or null. Another card or connection hides the details and withdraws a request.</summary>
    public void Connect(Card? next)
    {
        if (ReferenceEquals(next, Selected)) return;
        Reset();
        Selected = next;
        ShouldAutoUnlock = next is not null;
        Changed?.Invoke();
    }

    /// <summary>Hides the details and withdraws a request, for this selection.</summary>
    public void Clear()
    {
        Reset();
        Changed?.Invoke();
    }

    private void Reset()
    {
#if !LEGACY
        Romanian = null;
#endif
        Document = null;
        Source = null;
        ShouldAutoUnlock = false;
        _request?.Cancel();
    }

    /// <summary>Publish only while the exact document being decoded is still open, even on the same connection.</summary>
    public async Task DecodePortraitAsync<T>(Func<IdentityDocument, Task<T?>> decode, Action<T?> publish) where T : class
    {
        if (Selected is not { } card || Document is not { } document) return;
        var portrait = await decode(document);
        if (ReferenceEquals(card, Selected) && ReferenceEquals(document, Document)) publish(portrait);
    }

    /// <summary>
    /// Shows the preview <paramref name="acquire"/> returns, after checking it against <paramref name="selected"/>; the
    /// bytes are cleared. For the phone use <see cref="PhoneSigner.PhoneSignerComputer.ImportPreviewAsync"/>.
    /// </summary>
    /// <exception cref="PhoneSignerException">Busy, Unsupported, CardChanged (another holder or issuer), or what the phone answered.</exception>
    /// <exception cref="IdentityDocumentException">The copy is damaged or was made for another certificate.</exception>
    /// <exception cref="OperationCanceledException">Cancelled, or the selection is no longer the live one.</exception>
    public async Task LoadAsync(Card selected, Origin source, Func<CancellationToken, Task<byte[]>> acquire,
                                CancellationToken cancellation = default)
    {
        cancellation.ThrowIfCancellationRequested();
        if (!ReferenceEquals(selected, Selected)) throw new OperationCanceledException();
        if (Busy || Document is not null) throw new PhoneSignerException(PhoneSignerFailureCode.Busy);
        if (source == Origin.Phone && !selected.SupportsImport) throw new PhoneSignerException(PhoneSignerFailureCode.Unsupported);
        using var request = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        _request = request;
        ShouldAutoUnlock = false;
        byte[]? bytes = null;
        try
        {
            Changed?.Invoke();
            request.Token.ThrowIfCancellationRequested();
            bytes = await acquire(request.Token);
            request.Token.ThrowIfCancellationRequested();
            if (!ReferenceEquals(selected, Selected)) throw new OperationCanceledException();
            var der = selected.Certificate.Der;
#if !LEGACY
            if (selected.Certificate.IsRomanianCEI && source == Origin.Phone)
            {
                var images = RomanianCEIImages.FromPhone(bytes, selected.Certificate);
                request.Token.ThrowIfCancellationRequested();
                if (!ReferenceEquals(selected, Selected)) throw new OperationCanceledException();
                Romanian = images;
                Document = images.Document;
                Source = source;
                return;
            }
#endif
            var copy = IdentityDocument.FromSavedPreview(bytes, der);
            // The certificate digest inside a peer's copy cannot by itself establish that it belongs to the holder.
            if (source == Origin.SavedCopy ? !SavedCards.MatchesLocalHolder(copy, der) : !copy.MatchesSigningCertificate(der))
                throw new PhoneSignerException(PhoneSignerFailureCode.CardChanged);
            Document = copy;
            Source = source;
        }
        finally
        {
            CryptographicOperations.ZeroMemory(bytes);
            _request = null;
            Changed?.Invoke();
        }
    }
}
