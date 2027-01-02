using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Services;

/// <summary>
/// The platform side of <see cref="ConsentProvider"/> (docs/09 §3.4): SigningService calls it on a worker
/// thread; it shows UI on the dispatcher and blocks until the user answers.
/// Stored PIN → Windows Hello only; otherwise the PIN window (docs/10 §4.3).
/// </summary>
public sealed class ConsentCoordinator(DispatcherQueue ui, IPinVault pins, AppSettings settings, TokenPinSession tokenPins) : IDisposable
{
    private readonly CancellationTokenSource _shutdown = new();
    public void CancelPending() => _shutdown.Cancel();
    public Task CancelPendingAsync() => _shutdown.CancelAsync();
    // The owner cancels and drains signing/bridge operations before releasing this source.
    public void Dispose() => _shutdown.Dispose();

    /// <summary>SHA-1 of the certificate the last PIN was given for (deleted from the vault on WrongPin).</summary>
    public string? LastCertificateSha1 { get; private set; }

    /// <summary>Remaining attempts to show in the next dialog after a wrong PIN.</summary>
    public int? LastRemainingAttempts { get; set; }

    private readonly HashSet<string> _offerToRemember = [];

    /// <summary>
    /// "Save PIN…": the token's next prompt has "Remember PIN" ticked. The PIN is saved as always, after a verified signature.
    /// </summary>
    internal void OfferToRemember(CertificateSummary certificate)
    {
        if (TokenPinIdentity.FromCertificate(certificate) is { } identity) lock (_offerToRemember) _offerToRemember.Add(identity.Account);
    }

    internal bool SaveConfirmed(CertificateSummary certificate, string pin) => tokenPins.SaveConfirmed(certificate, pin);

    internal SavedPinReplacement? BeginReplacement(TokenPinIdentity identity, Func<bool> ready) => tokenPins.BeginReplacement(identity, ready);

    private bool TakeOffer(ConsentRequest request)
    {
        if (TokenPinIdentity.FromCertificate(request.Certificate, request.UsesMpassSac) is not { } identity) return false;
        lock (_offerToRemember) return _offerToRemember.Remove(identity.Account);
    }

    public ConsentResult Request(ConsentRequest request) => Request(request, CancellationToken.None);

    public ConsentResult Request(ConsentRequest request, CancellationToken cancellationToken)
    {
        if (_shutdown.IsCancellationRequested) return ConsentResult.Cancelled;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(_shutdown.Token, cancellationToken);
        if (request.Requester != "Tu") timeout.CancelAfter(TimeSpan.FromMinutes(2));
        var nativeApproval = TokenPinIdentity.FromCertificate(request.Certificate, request.UsesMpassSac) is null
            ? null : tokenPins.BeginApproval(request.Certificate, timeout.Token, cancellationToken, _shutdown.Token, request.UsesMpassSac);
        if (!request.Certificate.IsUsbToken)
        {
            if (LastCertificateSha1 != request.Certificate.Sha1) LastRemainingAttempts = null;
            LastCertificateSha1 = request.Certificate.Sha1;
        }
        var dispatch = new ConsentDispatch(action => ui.TryEnqueue(async () => await action()));
        return dispatch.Request(token => RequestOnUiThreadAsync(request, nativeApproval, token), timeout.Token);
    }

    private async Task<ConsentResult> RequestOnUiThreadAsync(ConsentRequest request, TokenPinApproval? nativeApproval,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        bool Disabled() => (request.UsesMpassSac || request.UsesNativeMpass) && (!settings.NativeTokensEnabled || !settings.NativeSafeNetMpass) || request.Certificate.IsUsbToken &&
            (request.Certificate.UsesInstalledClient
                ? !settings.ExperimentalTokensEnabled || request.Certificate.IsSafeNetClient && !settings.SafeNetClientEnabled ||
                    request.Certificate.IsCryptoMateClient && !settings.CryptoMateClientEnabled
                : !settings.NativeTokensEnabled);
        if (Disabled()) return ConsentResult.Cancelled;
        var native = TokenPinIdentity.FromCertificate(request.Certificate, request.UsesMpassSac);
        if (nativeApproval is { IsCurrent: false }) return ConsentResult.Cancelled;
        var account = native?.Account ?? request.Certificate.Sha1;
        // A Romanian identity card's signing PIN is saved like a Moldovan card's, under the same account name.
        var canRemember = !request.Certificate.IsUsbToken || native is not null;
        if (canRemember && settings.RememberPin && (native is null || tokenPins.CanLoad(request.Certificate, request.UsesMpassSac)) && pins.Contains(account))
        {
            // Windows Hello is owned by the main window, so bring it forward (above the browser) for the prompt.
            using var presentation = WindowHelpers.PresentConsent(App.Current.EnsureMainWindow(activate: true),
                aboveBrowser: request.Requester != "Tu");
            var reason = request.Requester == "Tu"
                ? Loc.Format("Consent_HelloReason", request.Certificate.SigningLabel)
                : Loc.Format("Consent_HelloBrowser", request.Requester, request.Certificate.SigningLabel,
                    string.Join(", ", request.Documents), SignatureLabels.Human(request.Format));
            if (native is not null) reason += $" · {native.Product} · {Loc.Get(native.RoleKey)}";
            if (nativeApproval is not null)
            {
                var result = await nativeApproval.ReuseSavedAsync(reason, async token =>
                    !Disabled() && (!native!.IsProvider && request.Requester == "Tu" && request.Documents.Count <= 1 ||
                        await ApproveDocumentsAsync(request, token)) && !Disabled());
                return Disabled() ? ConsentResult.Cancelled : result;
            }
            if (request.Requester == "Tu" && request.Documents.Count > 1 &&
                !await ApproveDocumentsAsync(request, cancellationToken)) return ConsentResult.Cancelled;
            var stored = await pins.LoadAsync(account, reason);
            cancellationToken.ThrowIfCancellationRequested();
            if (Disabled() || nativeApproval is { IsCurrent: false }) return ConsentResult.Cancelled;
            // A saved PIN that is not one a Romanian card takes (6 to 12 characters) is not used: the person is asked.
            if (request.Certificate.IsRomanianCEI && !RomanianCEIProfile.AcceptsSigningPin(stored)) stored = null;
            if (stored is not null)
            {
                return nativeApproval is not null ? nativeApproval.Approve(stored, remember: true)
                    : ConsentResult.WithPin(stored);
            }
        }

        App.Current.HideFlyout(); // the always-on-top flyout must not cover the PIN window
        var (pin, remember) = await ShowPinWindowAsync(request, cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        if (pin is null || Disabled() || nativeApproval is { IsCurrent: false }) return ConsentResult.Cancelled;
        if (remember && canRemember)
        {
            // A wrong PIN deletes it again (AppServices), so only a PIN the card accepted stays stored.
            if (native is null) pins.Save(pin, account);
            settings.RememberPin = true;
            settings.Save();
        }
        return nativeApproval is not null ? nativeApproval.Approve(pin, remember) : ConsentResult.WithPin(pin);
    }

    private async Task<bool> ApproveDocumentsAsync(ConsentRequest request, CancellationToken cancellationToken)
    {
        var window = App.Current.EnsureMainWindow(activate: true);
        var root = (FrameworkElement)window.Content;
        if (!root.IsLoaded)
        {
            var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            void OnLoaded(object sender, RoutedEventArgs e) => loaded.TrySetResult();
            root.Loaded += OnLoaded;
            try { await loaded.Task.WaitAsync(cancellationToken); }
            finally { root.Loaded -= OnLoaded; }
        }
        var dialog = SavedPinReview.Create(root, request);
        using var cancellation = cancellationToken.Register(() => ui.TryEnqueue(dialog.Hide));
        var result = await dialog.ShowAsync();
        cancellationToken.ThrowIfCancellationRequested();
        return result == ContentDialogResult.Primary;
    }

    /// <summary>Manual entry with an optional, role-bound save for a supported native token.</summary>
    private Task<(string? Pin, bool Remember)> ShowPinWindowAsync(ConsentRequest request, CancellationToken cancellationToken)
    {
        var heading = request.Requester == "Tu" ? null : Loc.Format("Consent_Title", request.Requester);
        var details = request.Documents.Count > 0
            ? request.Documents.Concat(new[] { request.Format }).ToArray()
            : [];
        var attempts = request.Certificate.IsUsbToken ? request.RemainingAttempts : LastRemainingAttempts;
        var remember = TakeOffer(request) || settings.RememberPin && (!request.Certificate.IsUsbToken || tokenPins.HasSaved(request.Certificate, request.UsesMpassSac));
        var window = new PinWindow(request.Certificate, heading, details, remember, attempts,
            tokenFamily: request.Certificate.IsCryptoMateClient ? TokenFamily.CryptoMate64
                : request.Certificate.IsSafeNetClient ? TokenFamily.SafeNetJava
                : request.Certificate.IsIDPrime ? TokenFamily.IdPrime
                : request.Certificate.IsEPass2003 ? TokenFamily.EPass2003 : null,
            usesSignaturePin: request.Certificate.UsesSignaturePin, usesMpassSac: request.UsesMpassSac);
        return window.ShowAsync(cancellationToken);
    }
}
