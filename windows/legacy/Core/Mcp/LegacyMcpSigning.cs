using System.Security.Cryptography;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Desktop.Mcp;

/// <summary>
/// The reviewed snapshots are the only source of signing bytes. The desktop picks the
/// signer and artwork. Jobs own publication, including an already signed batch prefix.
/// </summary>
public sealed class LegacyMcpSigning
{
    private readonly AppMcpJob _job;
    private readonly LegacySigningService _signing;
    private readonly IReadOnlyList<byte[]> _pdfs;
    private readonly LegacyBatchItem[] _items;
    private int _used;

    public LegacyMcpSigning(LegacySigningService signing, AppMcpJob job, IReadOnlyList<byte[]> pdfs,
        IReadOnlyList<LegacySigningOptions> approved)
    {
        if (job.Documents.Count != pdfs.Count || pdfs.Count != approved.Count || pdfs.Count == 0)
            throw new InvalidDataException();
        _signing = signing;
        _job = job;
        _pdfs = pdfs;
        _items = new LegacyBatchItem[pdfs.Count];
        for (var i = 0; i < pdfs.Count; i++)
        {
            var document = job.Documents[i];
            var option = approved[i].Freeze();
            if (option.Format != LegacySignatureFormat.PadesT ||
                option.Stamp is { } stamp && !string.Equals(stamp.DocumentSHA256, document.Hash, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException();
            _items[i] = new LegacyBatchItem(document.FileName, option, document.Hash);
            CheckSnapshot(i);
        }
    }

    private void CheckSnapshot(int index)
    {
        _job.ThrowIfRevoked();
        if (Convert.ToHexString(SHA256.HashData(_pdfs[index])) != _job.Documents[index].Hash)
            throw new InvalidDataException();
    }

    private void Begin()
    {
        if (Interlocked.Exchange(ref _used, 1) != 0 || !_job.Authorized) throw new OperationCanceledException();
        _job.Withdrawn.ThrowIfCancellationRequested();
    }

    // The reader's consent callback runs only after live device, certificate and role validation.
    public byte[]? SignReader(LegacyCertificate selected,
        Func<LegacyCertificate, IReadOnlyList<LegacyBatchItem>, string?> consent)
    {
        Begin();
        using var batch = new LegacyBatchConsent(selected, _items, consent, _signing.PinVault);
        var started = false;
        try
        {
            for (var i = 0; i < _items.Length; i++)
            {
                CheckSnapshot(i);
                _job.Withdrawn.ThrowIfCancellationRequested();
                var item = _items[i];
                var signed = _signing.SignSnapshot(item.Path, _pdfs[i], selected, current =>
                {
                    CheckSnapshot(i);
                    _job.Withdrawn.ThrowIfCancellationRequested();
                    return batch.Request(i, current) ?? throw new OperationCanceledException();
                }, item.Options, beforePin: () =>
                {
                    // Keep withdrawal effective during the live certificate re-read.
                    CheckSnapshot(i);
                    _job.Withdrawn.ThrowIfCancellationRequested();
                    if (!started && !_job.TryStartSigning(_pdfs)) throw new OperationCanceledException();
                    started = true;
                    _job.ThrowIfRevoked();
                }, cancellation: _job.Withdrawn);
                if (_items.Length == 1) return signed;
                _job.SaveSignedPdf(i, signed);
            }
            return null;
        }
        catch (CardException error) when (error.Kind == CardErrorKind.Cancelled)
        {
            throw new OperationCanceledException();
        }
        finally
        {
            // Withdrawal can race the return from the consent dialog, before the service
            // ever receives its answer. Never retain the intent to remember that PIN.
            _signing.PinVault?.ClearPending(selected);
        }
    }

    // A phone has a second, independent approval on the handset. Once approved, a client
    // cancellation cannot turn a completed signature into an apparent safe-to-repeat failure.
    public byte[]? SignPhone(LegacyPhoneSigner phone, Action<PhoneSignerStage?> stage,
        CancellationToken owner = default)
    {
        Begin();
        owner.ThrowIfCancellationRequested();
        CheckSnapshot(0);
        if (!phone.IsCurrent || phone.Details.IsExpired || phone.Details.IsNotYetValid)
            throw new OperationCanceledException();
        var certificate = phone.Certificate;
        // The owner can stop a pending operation even after approval on the handset.
        // A client's withdrawal, in contrast, can only interrupt it before that approval.
        using var stopped = owner.Register(phone.Session.CancelPending);
        if (_items.Length == 1)
        {
            using var cancel = CancellationTokenSource.CreateLinkedTokenSource(_job.Withdrawn, owner);
            var request = new PhoneAgentRequest(_signing, phone.Session, certificate);
            var item = _items[0];
            return request.SignPdf(_pdfs[0], item.Path, stage, _job.SigningStarted, item.Options.Reason,
                cancel.Token, item.Options.Stamp);
        }
        var batch = new PhoneSignerBatch(_items.Select(item => item.Path).ToArray());
        var approved = 0;
        void Approved()
        {
            if (Interlocked.Exchange(ref approved, 1) == 0) _job.SigningStarted();
        }
        using var pending = CancellationTokenSource.CreateLinkedTokenSource(owner);
        using var registration = _job.Withdrawn.Register(() =>
        {
            if (Volatile.Read(ref approved) == 0) pending.Cancel();
        });
        for (var i = 0; i < _items.Length; i++)
        {
            pending.Token.ThrowIfCancellationRequested();
            CheckSnapshot(i);
            if (!phone.IsCurrent || phone.Details.IsExpired || phone.Details.IsNotYetValid)
                throw new OperationCanceledException();
            var options = _items[i].Options;
            var place = batch.Next();
            var signed = _signing.SignPdfRemote(_pdfs[i], certificate, digest =>
            {
                CheckSnapshot(i);
                var bytes = phone.SignDigest(place.Batch, place.Index, place.Documents, digest, stage: reached =>
                {
                    stage(reached);
                    if (reached is PhoneSignerStage.WaitingForCard or PhoneSignerStage.Signing) Approved();
                }, cancellation: pending.Token);
                Approved();
                return bytes;
            }, options.Stamp, options.Reason);
            _job.SaveSignedPdf(i, signed);
        }
        return null;
    }
}
