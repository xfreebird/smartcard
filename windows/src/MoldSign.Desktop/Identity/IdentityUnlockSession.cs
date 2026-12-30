using System.Security.Cryptography;

namespace MoldSign.Desktop.Identity;

/// <summary>
/// How long the owner's confirmation (Windows Hello) covers saved card photos and details. Every presentation still reads
/// the protected copy again; nothing here holds document data. A Settings grant for a disconnected copy never authorizes
/// a live card. Every member is used on one thread, the one that owns <c>context</c> (the UI thread); the expiry events
/// are raised there.
/// </summary>
public sealed class IdentityUnlockSession
{
    /// <summary>
    /// Reads the protected copy. <c>confirmed</c> false: ask the owner first, once; true: an earlier confirmation still
    /// holds, so read without asking. <c>revoked</c> fires when the grant ends (lock, expiry, forgotten card). Null:
    /// there is nothing to show, or the owner declined.
    /// </summary>
    public delegate Task<byte[]?> Reader(bool confirmed, CancellationToken revoked);

    /// <summary>A live card's certificate digest, or the account of a copy opened in Settings without its card.</summary>
    private readonly record struct Scope(string Id, bool Local);

    /// <summary><c>certificate</c> is null for a copy opened in Settings.</summary>
    private sealed class Grant(string account, byte[]? certificate)
    {
        public string Account { get; } = account;
        public byte[]? Certificate { get; } = certificate;
        public CancellationTokenSource Revocation { get; } = new();
        /// <summary>From <see cref="Clock"/>; null = until locked.</summary>
        public TimeSpan? Deadline { get; set; }
    }

    private readonly TimeProvider _time;
    private readonly long _started;
    private readonly SynchronizationContext _context;
    private readonly Dictionary<Scope, Grant> _grants = [];
    private Grant? _pending;
    private ITimer? _timer;

    public IdentityUnlockSession(int minutes = 15, TimeProvider? time = null, SynchronizationContext? context = null)
    {
        Minutes = Duration(minutes);
        _time = time ?? TimeProvider.System;
        _started = _time.GetTimestamp();
        _context = context ?? SynchronizationContext.Current
            ?? throw new InvalidOperationException("The unlock session needs the UI thread's synchronization context.");
    }

    /// <summary>The choices offered in Settings: until locked (-1), every time (0), or minutes.</summary>
    public static IReadOnlyList<int> Durations { get; } = [-1, 0, 1, 5, 15, 30, 60];

    /// <summary><paramref name="minutes"/> when it is one of the choices, otherwise the default of 15.</summary>
    public static int Duration(int minutes) => Durations.Contains(minutes) ? minutes : 15;

    public int Minutes { get; private set; }

    /// <summary>The time for this certificate ran out, or its copy could no longer be read: hide its details.</summary>
    public event Action<byte[]>? Expired;

    /// <summary>The same for a copy opened in Settings; the argument is its account.</summary>
    public event Action<string>? LocalCopyExpired;

    /// <summary>A changed duration ends every grant.</summary>
    public void Configure(int minutes)
    {
        var duration = Duration(minutes);
        if (duration == Minutes) return;
        Lock();
        Minutes = duration;
    }

    public bool IsUnlocked => _grants.Values.Any(Active);

    public bool Contains(ReadOnlySpan<byte> certificateDer) =>
        _grants.TryGetValue(CertificateScope(certificateDer), out var grant) && Active(grant);

    /// <summary>A copy opened without its card is still covered by its own confirmation.</summary>
    public bool ContainsLocalCopy(string account) => _grants.TryGetValue(new Scope(account, true), out var grant) && Active(grant);

    private static Scope CertificateScope(ReadOnlySpan<byte> der) => new(Convert.ToHexString(SHA256.HashData(der)), false);

    private TimeSpan Clock => _time.GetElapsedTime(_started);

    private bool Active(Grant grant) => grant.Deadline is not { } deadline || deadline > Clock;

    /// <summary>An explicit action in Settings only; there is no silent form.</summary>
    /// <exception cref="OperationCanceledException">See <see cref="LoadAsync"/>.</exception>
    public Task<byte[]?> LoadLocalCopyAsync(string account, Reader read, CancellationToken cancellation = default) =>
        LoadAsync(new Scope(account, true), account, null, silent: false, read, cancellation);

    /// <summary>
    /// The saved copy of the card <paramref name="certificateDer"/>. The caller clears the bytes after decoding them. A
    /// <paramref name="silent"/> load never turns into a prompt, also when its confirmation has just run out. A failed
    /// read ends the grant.
    /// </summary>
    /// <exception cref="OperationCanceledException">Locked, expired or cancelled meanwhile, another load is running, or a silent load has no confirmation to use.</exception>
    public Task<byte[]?> LoadAsync(byte[] certificateDer, string account, Reader read, bool silent = false,
                                   CancellationToken cancellation = default) =>
        certificateDer.Length == 0
            ? throw new OperationCanceledException()
            : LoadAsync(CertificateScope(certificateDer), account, certificateDer, silent, read, cancellation);

    private async Task<byte[]?> LoadAsync(Scope scope, string account, byte[]? certificate, bool silent, Reader read,
                                          CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        ExpireDue();
        var prior = _grants.GetValueOrDefault(scope);
        var authorization = prior ?? _grants.Values.FirstOrDefault(Active);
        if (account.Length == 0 || _pending is not null || (prior is not null && prior.Account != account) || (silent && prior is null))
            throw new OperationCanceledException();
        var grant = prior ?? new Grant(account, certificate);
        _pending = grant;
        var keep = false;
        byte[]? value = null;
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(cancellation, grant.Revocation.Token);
            value = await read(authorization is not null, linked.Token);
            cancellation.ThrowIfCancellationRequested();
            if (!ReferenceEquals(_pending, grant)) throw new OperationCanceledException();
            if (value is null) return null;
            if (prior is not null)
            {
                if (!ReferenceEquals(_grants.GetValueOrDefault(scope), grant) || !Active(grant)) throw new OperationCanceledException();
            }
            else if (Minutes != 0)
            {
                if (authorization is not null && (!_grants.ContainsValue(authorization) || !Active(authorization)))
                    throw new OperationCanceledException();
                // A reconnect or a background refresh must never extend the original deadline.
                grant.Deadline = authorization?.Deadline ?? (Minutes > 0 ? Clock + TimeSpan.FromMinutes(Minutes) : null);
                _grants[scope] = grant;
                ScheduleExpiration();
            }
            keep = true;
            return value;
        }
        finally
        {
            if (ReferenceEquals(_pending, grant)) _pending = null;
            if (!keep)
            {
                CryptographicOperations.ZeroMemory(value);
                var revocation = grant.Revocation.CancelAsync();
                // Invalidate the grant before yielding so a silent refresh cannot reuse a failed read.
                if (ReferenceEquals(_grants.GetValueOrDefault(scope), grant))
                {
                    _grants.Remove(scope);
                    ScheduleExpiration();
                    Announce(grant);
                }
                await revocation;
            }
        }
    }

    private void Announce(Grant grant)
    {
        if (grant.Certificate is { } certificate) Expired?.Invoke(certificate);
        else LocalCopyExpired?.Invoke(grant.Account);
    }

    /// <summary>Ends every grant and rejects a confirmation still on its way. The caller hides the details; no event is raised.</summary>
    public void Lock()
    {
        _timer?.Dispose();
        _timer = null;
        var pending = _pending;
        _pending = null;
        var grants = _grants.Values.ToArray();
        _grants.Clear();
        pending?.Revocation.Cancel();
        foreach (var grant in grants) grant.Revocation.Cancel();
    }

    /// <summary>The account's saved copy was deleted: its grants end, for the live card and for Settings.</summary>
    public void Forget(string account)
    {
        var pending = _pending?.Account == account ? _pending : null;
        if (pending is not null) _pending = null;
        var ended = _grants.Where(entry => entry.Value.Account == account).ToArray();
        foreach (var (scope, _) in ended) _grants.Remove(scope);
        ScheduleExpiration();
        pending?.Revocation.Cancel();
        foreach (var (_, grant) in ended) grant.Revocation.Cancel();
    }

    /// <summary>Ends the grants whose time ran out. Runs by itself; call it too when the computer wakes up.</summary>
    public void ExpireDue()
    {
        var ended = _grants.Where(entry => !Active(entry.Value)).ToArray();
        foreach (var (scope, grant) in ended)
        {
            if (ReferenceEquals(_pending, grant)) _pending = null;
            _grants.Remove(scope);
        }
        ScheduleExpiration();
        foreach (var (_, grant) in ended)
        {
            grant.Revocation.Cancel();
            Announce(grant);
        }
    }

    private void ScheduleExpiration()
    {
        _timer?.Dispose();
        _timer = null;
        if (_grants.Values.Min(grant => grant.Deadline) is not { } earliest) return;
        var delay = earliest - Clock;
        _timer = _time.CreateTimer(_ => _context.Post(_ => ExpireDue(), null), null,
                                   delay > TimeSpan.Zero ? delay : TimeSpan.Zero, Timeout.InfiniteTimeSpan);
    }
}
