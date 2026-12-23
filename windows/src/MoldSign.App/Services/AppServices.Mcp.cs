using System.Security.Cryptography;
using MoldSign.App.Views;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop;
using MoldSign.Desktop.Mcp;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Services;

/// <summary>
/// What a request of a local MCP client does in this app: the exact document is shown, the person approves it with one
/// button, then the card is asked for a PIN as for any other signature. The client learns the outcome, never what
/// happened here: no reader, card, holder or path, and no error text.
/// </summary>
public sealed partial class AppServices
{
    /// <summary>Why the last request could not be shown, for the settings page. Never sent to a client.</summary>
    public string? McpNotice { get; private set; }

    private Task<byte[]> SignForClientAsync(AppMcpJob job, byte[] pdf, CancellationToken withdrawn)
    {
        var answer = new TaskCompletionSource<byte[]>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!_ui.TryEnqueue(async () =>
        {
            var busy = false;
            try
            {
                withdrawn.ThrowIfCancellationRequested();
                if (_disposed || IsDemo) throw new OperationCanceledException();
                // One signature at a time: the client may ask again when this one has ended.
                if (IsOperationActive) throw new CardException(CardErrorKind.Cancelled, "Another operation is running");
                McpNotice = null;
                SetBusy(true); busy = true;
                Interlocked.Increment(ref _activeOperations);
                answer.TrySetResult(UsePhone ? await SignForClientWithPhoneAsync(job, pdf, withdrawn)
                    : await SignForClientWithReaderAsync(job, pdf, withdrawn));
            }
            catch (Exception error)
            {
                if (error is CardException { Kind: CardErrorKind.NoCard }) McpNotice = Loc.Get("automation_mcp_no_signer");
                if (error is not (OperationCanceledException or CardException { Kind: CardErrorKind.Cancelled })) Diagnostics.ShownError(error);
                answer.TrySetException(error is CardException { Kind: CardErrorKind.Cancelled } ? new OperationCanceledException() : error);
            }
            finally
            {
                if (busy) { Interlocked.Decrement(ref _activeOperations); SetBusy(false); }
            }
        })) answer.TrySetCanceled(CancellationToken.None);
        return answer.Task;
    }

    /// <summary>Shows the request; the stamp the person approved, or null for none. Throws when it was declined.</summary>
    private async Task<PdfStampPlacement?> ReviewAsync(AppMcpJob job, byte[] pdf, CertificateSummary certificate, string? phone, CancellationToken token)
    {
        PdfStampPlacement? stamp = null;
        if (job.Stamp is { } suggested)
        {
            // The client suggests where; what is drawn is this computer's choice.
            var look = Stamps.NewStamp(website: true);
            stamp = suggested with { Emblem = look.Emblem, ShowsAppName = look.ShowsAppName, Reason = null };
        }
        var window = App.Current.EnsureMainWindow(activate: true);
        using var presentation = WindowHelpers.PresentConsent(window, aboveBrowser: true);
        var row = new FileRow(job.FileName);
        var request = new McpReviewRequest(pdf, job.FileName, job.Client.Name, certificate.CommonName, job.Hash,
            Convert.ToHexString(SHA256.HashData(certificate.Der)), phone, stamp);
        if (!await PdfStampEditor.ShowAsync(window.Content.XamlRoot, row, cancellationToken: token, review: request) || !job.Authorized)
            throw new OperationCanceledException();
        return row.Stamp;
    }

    private async Task<byte[]> SignForClientWithReaderAsync(AppMcpJob job, byte[] pdf, CancellationToken withdrawn)
    {
        var reader = State.SelectedReader;
        if (reader is null || State.Certificate is not { } certificate || certificate.Der is not { Length: > 0 } expected)
            throw new CardException(CardErrorKind.NoCard, "No signing card selected");
        var stamp = await ReviewAsync(job, pdf, certificate, phone: null, withdrawn);
        try
        {
            var signed = await Task.Run(() => Signing.SignPdfBytes(pdf, request =>
            {
                withdrawn.ThrowIfCancellationRequested();
                // The card that was named in the review, not one inserted since.
                if (!CryptographicOperations.FixedTimeEquals(expected, request.Certificate.Der))
                    throw new CardException(CardErrorKind.CardChanged, "Signing card changed");
                var consent = Consent.Request(request with { Documents = [job.FileName] }, withdrawn);
                return !consent.IsCancelled && job.TryStartSigning(pdf) ? consent : ConsentResult.Cancelled;
            }, requester: job.Client.Name, reader: reader, reason: stamp?.Reason, placement: stamp), CancellationToken.None);
            Consent.LastRemainingAttempts = null;
            Cards.Remember(expected);
            return signed;
        }
        catch (CardException error) when (error.Kind != CardErrorKind.Cancelled)
        {
            HandleCardError(error, reader, certificate.Sha1);
            throw;
        }
    }

    /// <summary>
    /// "Phone" is chosen (PS-13): approved here as with a reader; the phone then asks its owner again and takes the PIN
    /// there. No PIN dialog opens on this computer and a PIN saved here is left alone. UI thread.
    /// </summary>
    private async Task<byte[]> SignForClientWithPhoneAsync(AppMcpJob job, byte[] pdf, CancellationToken withdrawn)
    {
        if (Phone.Certificate is not { } certificate)
            throw new CardException(CardErrorKind.NoCard, "The phone has no signing card");
        // The Sign page's Cancel while the phone is asked; the link also stays if the window is hidden meanwhile.
        using var owner = new CancellationTokenSource();
        using var review = CancellationTokenSource.CreateLinkedTokenSource(withdrawn, owner.Token);
        _phoneCancel = owner;
        Phone.SetWanted(true);
        try
        {
            var stamp = await ReviewAsync(job, pdf, certificate, PhonePanelState.From(Phone).Phone is { Length: > 0 } phone ? phone : null, review.Token);
            review.Token.ThrowIfCancellationRequested();
            // The phone may have gone, or announced another card, while the document was reviewed.
            if (Phone.LiveSession is not { } session)
                throw new CardException(CardErrorKind.NoCard, "The phone that holds the card is not connected");
            if (Phone.Certificate is not { } current || !current.Der.AsSpan().SequenceEqual(certificate.Der))
                throw new CardException(CardErrorKind.CardChanged, "The phone announced another card");
            var request = new PhoneAgentRequest(Signing, session, certificate.Der);
            // The owner may stop here at any time, as on the Sign page; the client only until the phone's owner approved.
            using var stopped = owner.Token.Register(session.CancelPending);
            return await Task.Run(() => request.SignPdf(pdf, job.FileName,
                stage => _ui.TryEnqueue(() => { if (!_disposed) Phone.Report(stage); }),
                job.SigningStarted, stamp?.Reason, withdrawn, stamp), CancellationToken.None);
        }
        finally
        {
            _phoneCancel = null;
            Phone.Report(null);
            ApplyPhoneWanted();
        }
    }
}

/// <summary>The server's settings beside the app's own: the folder, client names and token hashes, never a token.</summary>
internal sealed class AppMcpFileStore(string path) : IAppMcpStore
{
    public string? Load() => File.Exists(path) ? File.ReadAllText(path) : null;

    public void Save(string? settings)
    {
        if (settings is null) { File.Delete(path); return; }
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temporary, settings);
            File.Move(temporary, path, overwrite: true);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }
}
