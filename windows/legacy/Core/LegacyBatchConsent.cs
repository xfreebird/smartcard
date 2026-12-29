namespace MoldSign.Core;

/// <summary>Pass InputSha256 to SignFile so the service checks the bytes this approval covers.</summary>
public sealed record LegacyBatchItem(string Path, LegacySigningOptions Options, string? InputSha256 = null);

/// <summary>
/// Consent for one fixed, ordered queue. The caller must dispose the session on any card error.
/// Only a regular device PIN may be shared between items. Drop all references when finished.
/// </summary>
public sealed class LegacyBatchConsent : IDisposable
{
    private readonly object _gate = new();
    private readonly LegacyCertificate _selected;
    private Func<LegacyCertificate, IReadOnlyList<LegacyBatchItem>, string?>? _approve;
    private string? _pin;
    private readonly LegacyPinVault? _vault;
    private Guid? _batchEpoch;
    private int _next;
    private bool _asking;

    public LegacyBatchConsent(LegacyCertificate selected, IReadOnlyList<LegacyBatchItem> items,
        Func<LegacyCertificate, IReadOnlyList<LegacyBatchItem>, string?> approve, LegacyPinVault? vault = null)
    {
        ArgumentNullException.ThrowIfNull(selected);
        ArgumentNullException.ThrowIfNull(items);
        ArgumentNullException.ThrowIfNull(approve);
        var snapshot = items.ToArray();
        if (snapshot.Length == 0 || snapshot.Any(item => item is null ||
            string.IsNullOrWhiteSpace(item.Path) || item.Options is null))
            throw new ArgumentException("A batch requires documents and signing options.", nameof(items));
        if (snapshot.Any(item => item.InputSha256 is { } hash && (hash.Length != 64 || !hash.All(Uri.IsHexDigit))))
            throw new ArgumentException("Each document fingerprint must be a full SHA-256 digest.", nameof(items));
        _selected = selected;
        _vault = LegacyPinVault.IsEligible(selected) && snapshot.Length > 1 ? vault : null;
        Items = Array.AsReadOnly(snapshot.Select(item => item with { Options = item.Options.Freeze() }).ToArray());
        _approve = approve;
    }

    /// <summary>Sign these precise paths, options and input fingerprints in order, using each index once.</summary>
    public IReadOnlyList<LegacyBatchItem> Items { get; }
    public bool IsEnded { get { lock (_gate) return _approve is null; } }

    public string? Request(int index, LegacyCertificate current)
    {
        Func<LegacyCertificate, IReadOnlyList<LegacyBatchItem>, string?> approve;
        lock (_gate)
        {
            if (_approve is null) return null;
            if (_asking || index != _next) { End(); return null; }
            if (current is null || current.Reader != _selected.Reader || current.Family != _selected.Family ||
                current.UsesSignaturePin != _selected.UsesSignaturePin || !current.MatchesDer(_selected.CopyDer()))
            {
                End();
                throw new CardException(CardErrorKind.CardChanged, "The selected signing identity changed.");
            }
            if (_pin is { } cached)
            {
                // Each document holds a fresh reader connection. A CLI PIN change can
                // run in the gap between documents, even while this batch is open.
                if (_vault != null && (_batchEpoch == null || _vault.BatchEpoch(current, create: false) != _batchEpoch))
                { End(); return null; }
                Advance();
                return cached;
            }
            approve = _approve;
            _asking = true;
        }

        // Release the lock for a modal dialog. Disposal or a second request invalidates its answer.
        try
        {
            // Earlier items may have failed before the first consent. Only authorize a shared
            // PIN when the entire remaining selection has immutable content fingerprints.
            var remaining = Items.Skip(index);
            var single = current.UsesSignaturePin || current.Family is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64 ||
                remaining.Any(item => item.InputSha256 is null);
            if (!single && _vault != null && index + 1 < Items.Count)
            {
                _batchEpoch = _vault.BatchEpoch(current, create: true);
                // Without a shared revocation marker, ask only for this document.
                if (_batchEpoch == null) single = true;
            }
            var answer = approve(current, Array.AsReadOnly(single ? new[] { Items[index] } : remaining.ToArray()));
            lock (_gate)
            {
                _asking = false;
                if (_approve is null || answer is null) { End(); return null; }
                if (!current.IsValidPin(answer))
                    throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid PIN format for this device.");
                if (!single) _pin = answer;
                Advance();
                return answer;
            }
        }
        catch { Dispose(); throw; }
    }

    /// <summary>A file may fail before or after consent. Never skip past its successor or retry a PIN.</summary>
    public void Skip(int index)
    {
        lock (_gate)
        {
            if (_approve is null) return;
            if (_asking || index < 0 || index > _next || index < _next - 1) { End(); return; }
            if (index == _next) Advance();
        }
    }

    public void Dispose() { lock (_gate) End(); }

    private void Advance()
    {
        if (++_next == Items.Count) End();
    }

    private void End()
    {
        _pin = null;
        _approve = null;
    }
}
