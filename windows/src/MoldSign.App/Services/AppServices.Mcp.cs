using System.Security.Cryptography;
using MoldSign.App.Views;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop;
using MoldSign.Desktop.Mcp;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Services;

/// <summary>
/// What a request of a local MCP client does in this app: the exact documents are shown, the person approves it with one
/// button, then the card is asked for a PIN as for any other signature. The client learns the outcome, never what
/// happened here: no reader, card, holder or path, and no error text.
/// </summary>
public sealed partial class AppServices
{
    /// <summary>Why the last request could not be shown, for the settings page. Never sent to a client.</summary>
    public string? McpNotice { get; private set; }

    private async Task<byte[]> SignForClientAsync(AppMcpJob job, byte[] pdf, CancellationToken withdrawn) =>
        await RunForClientAsync(job, [pdf], withdrawn) ?? throw new InvalidOperationException();

    private Task SignBatchForClientAsync(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CancellationToken withdrawn) =>
        RunForClientAsync(job, pdfs, withdrawn);

    // Called on the worker with private snapshots from AppMcpJobs. A single PDF is returned to the service as
    // before. For a batch each output goes directly to the job, so a later failure never loses a signature.
    private Task<byte[]?> RunForClientAsync(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CancellationToken withdrawn)
    {
        if (pdfs.Count != job.Documents.Count) throw new InvalidDataException();
        for (var index = 0; index < pdfs.Count; index++)
        {
            withdrawn.ThrowIfCancellationRequested();
            if (Convert.ToHexString(SHA256.HashData(pdfs[index])) != job.Documents[index].Hash)
                throw new InvalidDataException();
        }
        var answer = new TaskCompletionSource<byte[]?>(TaskCreationOptions.RunContinuationsAsynchronously);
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
                answer.TrySetResult(UsePhone ? await SignForClientWithPhoneAsync(job, pdfs, withdrawn)
                    : await SignForClientWithReaderAsync(job, pdfs, withdrawn));
            }
            catch (Exception error)
            {
                if (error is CardException { Kind: CardErrorKind.NoCard })
                    McpNotice = Loc.Get(!UsePhone && State.SelectedItem?.Card?.NeedsSelection == true
                        ? "Token_ChooseCertificate" : "automation_mcp_no_signer");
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

    /// <summary>Review the ordered snapshots together. Each result is the approved stamp or null for none.</summary>
    private async Task<PdfStampPlacement?[]> ReviewAsync(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CertificateSummary certificate,
        string? phone, CancellationToken token)
    {
        var certificateHash = certificate.Sha256;
        var requests = job.Documents.Select((document, index) =>
        {
            var stamp = document.Stamp;
            if (stamp is not null)
            {
                // The client suggests where; what is drawn is this computer's choice.
                var look = Stamps.NewStamp(website: true);
                stamp = stamp with { Emblem = look.Emblem, ShowsAppName = look.ShowsAppName, Reason = null };
            }
            // The review draws the stamp as the card that signs will: a Romanian identity card has its own look.
            return new McpReviewRequest(pdfs[index], document.FileName, job.Client.Name, certificate.SigningLabel,
                document.Hash, certificateHash, phone, stamp, Romanian: phone is null && certificate.IsRomanianCEI);
        }).ToArray();
        var window = App.Current.EnsureMainWindow(activate: true);
        using var presentation = WindowHelpers.PresentConsent(window, aboveBrowser: true);
        var stamps = await PdfStampEditor.ReviewAsync(window.Content.XamlRoot, requests, token);
        if (stamps is null || !job.Authorized) throw new OperationCanceledException();
        return stamps;
    }

    private async Task<byte[]?> SignForClientWithReaderAsync(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CancellationToken withdrawn)
    {
        var reader = State.SelectedReader;
        if (reader is null || State.SelectedItem?.Problem is not null || State.Certificate is not { } certificate ||
            certificate.Der is not { Length: > 0 } expected)
            throw new CardException(CardErrorKind.NoCard, "No signing card selected");
        var stamps = await ReviewAsync(job, pdfs, certificate, phone: null, withdrawn);
        try
        {
            var signed = await Task.Run(() =>
            {
                // Installed clients and dedicated signature PINs require fresh approval per document. The job
                // transitions to signing only once, after the first accepted prompt.
                var started = false;
                ConsentResult Authorize(ConsentRequest request)
                {
                    var consent = Consent.Request(request, withdrawn);
                    if (consent.IsCancelled) return ConsentResult.Cancelled;
                    withdrawn.ThrowIfCancellationRequested();
                    job.ThrowIfRevoked();
                    if (!started) started = job.TryStartSigning(pdfs);
                    return started ? consent : ConsentResult.Cancelled;
                }
                var requester = pdfs.Count == 1 ? job.Client.Name : $"MCP · {job.Client.Name}";
                // The name of what this card makes of a PDF: a Romanian identity card's signature has no timestamp.
                var format = SignatureFormats.Label(SignatureFormat.PadesT, certificate.IsRomanianCEI);
                using var batch = pdfs.Count == 1 ? null : new BatchConsentSession(certificate.Sha1, requester,
                    job.Documents.Select(d => new BatchConsentDocument(d.FileName, format)).ToArray(), Authorize);
                for (var index = 0; index < pdfs.Count; index++)
                {
                    withdrawn.ThrowIfCancellationRequested();
                    job.ThrowIfRevoked();
                    if (_disposed) throw new OperationCanceledException();
                    var stamp = stamps[index];
                    var name = job.Documents[index].FileName;
                    var result = Signing.SignPdfBytes(pdfs[index], request =>
                    {
                        withdrawn.ThrowIfCancellationRequested();
                        if (_disposed) throw new OperationCanceledException();
                        // Bind every VERIFY, including PIN reuse, to the certificate shown in the review.
                        certificate.EnsureSameCard(request.Certificate);
                        job.ThrowIfRevoked();
                        var named = request with { Documents = [name] };
                        return batch is null ? Authorize(named) : batch.Request(named);
                    }, requester: requester, reader: reader, reason: stamp?.Reason, placement: stamp,
                        expectedCertificateSha256: certificate.Sha256);
                    if (batch is null) return result;
                    job.SaveSignedPdf(index, result);
                }
                return null;
            }, CancellationToken.None);
            if (!certificate.IsUsbToken)
            {
                Consent.LastRemainingAttempts = null;
                Cards.Remember(expected);
            }
            return signed;
        }
        catch (CardException error) when (error.Kind != CardErrorKind.Cancelled)
        {
            HandleCardError(error, reader, certificate);
            throw;
        }
    }

    /// <summary>
    /// "Phone" is chosen (PS-13): approved here as with a reader; the phone then asks its owner again and takes the PIN
    /// there. No PIN dialog opens on this computer and a PIN saved here is left alone. UI thread.
    /// </summary>
    private async Task<byte[]?> SignForClientWithPhoneAsync(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CancellationToken withdrawn)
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
            var stamps = await ReviewAsync(job, pdfs, certificate, PhonePanelState.From(Phone).Phone is { Length: > 0 } phone ? phone : null, review.Token);
            review.Token.ThrowIfCancellationRequested();
            // The phone may have gone, or announced another card, while the document was reviewed.
            if (Phone.LiveSession is not { } session)
                throw new CardException(CardErrorKind.NoCard, "The phone that holds the card is not connected");
            if (Phone.Certificate is not { } current || !current.Der.AsSpan().SequenceEqual(certificate.Der))
                throw new CardException(CardErrorKind.CardChanged, "The phone announced another card");
            void Report(PhoneSignerStage? stage) => _ui.TryEnqueue(() => { if (!_disposed) Phone.Report(stage); });
            // The owner may stop here at any time, as on the Sign page; the client only until the phone's owner approved.
            using var stopped = owner.Token.Register(session.CancelPending);
            if (pdfs.Count == 1)
            {
                var request = new PhoneAgentRequest(Signing, session, certificate.Der);
                return await Task.Run(() => request.SignPdf(pdfs[0], job.FileName, Report,
                    job.SigningStarted, stamps[0]?.Reason, withdrawn, stamps[0]), CancellationToken.None);
            }

            await Task.Run(() =>
            {
                var batch = new PhoneSignerBatch(job.Documents.Select(d => d.FileName).ToArray());
                var certificateHash = Convert.ToHexStringLower(SHA256.HashData(certificate.Der));
                // As in PhoneAgentRequest, an approval racing with a withdrawal must keep its true outcome.
                var approved = 0;
                void Approved()
                {
                    if (Interlocked.Exchange(ref approved, 1) == 0) job.SigningStarted();
                }
                using var pending = CancellationTokenSource.CreateLinkedTokenSource(owner.Token);
                using var stop = withdrawn.Register(() =>
                {
                    if (Volatile.Read(ref approved) == 0) pending.Cancel();
                });
                for (var index = 0; index < pdfs.Count; index++)
                {
                    pending.Token.ThrowIfCancellationRequested();
                    job.ThrowIfRevoked();
                    if (_disposed) throw new OperationCanceledException();
                    var stamp = stamps[index];
                    var place = batch.Next();
                    var result = Signing.SignPdfRemote(pdfs[index], certificate.Der, digestInfo =>
                    {
                        var request = new PhoneSignerSignRequest(place.Batch, place.Index, place.Documents, certificateHash, digestInfo);
                        job.ThrowIfRevoked();
                        var signature = session.SignAndWait(request, certificate.Der, reached =>
                        {
                            Report(reached);
                            if (reached is PhoneSignerStage.WaitingForCard or PhoneSignerStage.Signing) Approved();
                        }, pending.Token);
                        Approved();
                        return signature;
                    }, stamp, stamp?.Reason);
                    job.SaveSignedPdf(index, result);
                }
            }, CancellationToken.None);
            return null;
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
