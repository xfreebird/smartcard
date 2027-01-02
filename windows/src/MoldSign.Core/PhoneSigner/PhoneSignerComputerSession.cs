using System.Security.Cryptography;
using System.Threading.Channels;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// Sends messages one at a time in the order they were queued, so record counters stay in step when a
/// request and its cancellation are produced on different threads.
/// </summary>
internal sealed class PhoneSignerOutbox
{
    private readonly Channel<PhoneSignerMessage> _queue =
        Channel.CreateUnbounded<PhoneSignerMessage>(new UnboundedChannelOptions { SingleReader = true });

    public PhoneSignerOutbox(IPhoneSignerLink link, PhoneSignerChannel channel)
    {
        _ = Task.Run(async () =>
        {
#if NETFRAMEWORK
            while (await _queue.Reader.WaitToReadAsync().ConfigureAwait(false))
            while (_queue.Reader.TryRead(out var message))
#else
            await foreach (var message in _queue.Reader.ReadAllAsync().ConfigureAwait(false))
#endif
            {
                try
                {
                    await link.SendAsync(channel.Seal(message)).ConfigureAwait(false);
                }
                catch (Exception)
                {
                    link.Close();
                    return;
                }
            }
        });
    }

    public void Send(PhoneSignerMessage message) => _queue.Writer.TryWrite(message);

    public void Finish() => _queue.Writer.TryComplete();
}

/// <summary>The computer's end of one authenticated link to a paired phone.</summary>
public sealed class PhoneSignerComputerSession
{
    private sealed record Pending(string Id, TaskCompletionSource<(byte[] Signature, byte[] Certificate)> Completion,
                                  Action<PhoneSignerStage>? Progress);

    /// <summary>A preview being received. The bytes are cleared when it ends without a result.</summary>
    private sealed class PendingPreview(string hash)
    {
        public string Id { get; } = Guid.NewGuid().ToString("D").ToUpperInvariant();
        public string Hash { get; } = hash;
        public TaskCompletionSource<byte[]> Completion { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public byte[]? Bytes { get; set; }
        public int Received { get; set; }
    }

    private readonly IPhoneSignerLink _link;
    private readonly PhoneSignerChannel _channel;
    private readonly PhoneSignerOutbox _outbox;
    private readonly PhoneSignerTimeouts _timeouts;
    private readonly Lock _lock = new();
    private string _name;
    private byte[]? _announced;
    private TokenFamily? _token;
#if LEGACY
    private long _selectionVersion;
    internal long SelectionVersion { get { lock (_lock) return _selectionVersion; } }
#endif
    private bool _previewSupported;
    private Pending? _pending;
    private PendingPreview? _preview;
    private sealed record HubRequest(string Id, TaskCompletionSource<Uri> Result);
    private HubRequest? _hub;
    private bool _supportsHub;
    public bool SupportsHub { get { lock (_lock) return !_closed && _supportsHub; } }
    private bool _closed;
    private Action<byte[]?>? _identityChanged;
    private Action? _ended;

    public byte[] PhoneKey { get; }

    /// <summary>The phone's name as it last announced it.</summary>
    public string PhoneName
    {
        get { lock (_lock) return _name; }
    }

    /// <summary>The certificate of the card the phone signs with, as last announced (null: none chosen there).</summary>
    public byte[]? Certificate
    {
        get { lock (_lock) return _announced; }
    }

    /// <summary>The certificate and the USB token that holds it (null: an identity card, or a phone too old to say).</summary>
    public (byte[]? Certificate, TokenFamily? Token) Announcement
    {
        get { lock (_lock) return (_announced, _token); }
    }

    /// <summary>From the phone's latest announcement. Older phones never receive preview messages.</summary>
    public bool SupportsPreview
    {
        get { lock (_lock) return !_closed && _previewSupported; }
    }

    public bool IsOpen
    {
        get { lock (_lock) return !_closed; }
    }

    private PhoneSignerComputerSession(IPhoneSignerLink link, PhoneSignerChannel channel, byte[] phoneKey,
                                       PhoneSignerMessage.Identity identity, PhoneSignerTimeouts timeouts)
    {
        _link = link;
        _channel = channel;
        PhoneKey = phoneKey;
        _name = identity.Name;
        _announced = identity.Certificate;
        _token = identity.Token;
        _supportsHub = identity.SupportsHUB;
        _previewSupported = identity.SupportsPreview && identity.Token is null;   // a token has no document
        _timeouts = timeouts;
        _outbox = new PhoneSignerOutbox(link, channel);
    }

    /// <summary>Authenticates <paramref name="phone"/> over a fresh link and learns which card it signs with.</summary>
    public static Task<PhoneSignerComputerSession> OpenAsync(IPhoneSignerLink link, PhoneSignerIdentityKey identity,
                                                             PhoneSignerPeer phone, string computerName,
                                                             PhoneSignerTimeouts? timeouts = null)
    {
        var limits = timeouts ?? PhoneSignerTimeouts.Default;
        return Deadline(limits.Handshake, link, async () =>
        {
            var handshake = new PhoneSignerComputerHandshake(identity, phone.Key);
            await link.SendAsync(handshake.Offer).ConfigureAwait(false);
            var channel = handshake.Finish(await link.ReceiveAsync().ConfigureAwait(false));
            return await GreetAsync(link, channel, phone.Key, computerName, limits).ConfigureAwait(false);
        });
    }

    /// <summary>
    /// Pairs with the phone that scanned <paramref name="pairing"/>'s code. <paramref name="showCode"/> puts the
    /// connection code on the computer's screen (again, with the tries left, after a wrong one); the pairing
    /// completes only when the owner typed that code on the phone. Closing <paramref name="link"/> withdraws it.
    /// A caller that gets an error after <paramref name="showCode"/> ran must not reuse <paramref name="pairing"/>:
    /// one scanned code allows one set of tries.
    /// </summary>
    public static async Task<PhoneSignerComputerSession> PairAsync(IPhoneSignerLink link, PhoneSignerComputerPairing pairing,
                                                                   string computerName,
                                                                   Func<string, string, int?, Task> showCode,
                                                                   PhoneSignerTimeouts? timeouts = null)
    {
        var limits = timeouts ?? PhoneSignerTimeouts.Default;
        var answer = await Deadline(limits.Handshake, link, async () =>
        {
            await link.SendAsync(pairing.Offer).ConfigureAwait(false);
            return pairing.Finish(await link.ReceiveAsync().ConfigureAwait(false));
        }).ConfigureAwait(false);
        var channel = answer.Channel;
        await showCode(answer.PhoneName, answer.Code, null).ConfigureAwait(false);
        await link.SendAsync(channel.Seal(new PhoneSignerMessage.Pair(computerName))).ConfigureAwait(false);
        var attemptsLeft = PhoneSignerContract.PairingCodeAttempts;
        while (true)
        {
            var typed = await Deadline(limits.PairingConfirmation, link, async () =>
                channel.Open(await link.ReceiveAsync().ConfigureAwait(false)) switch
                {
                    PhoneSignerMessage.PairingCode code => code.Code,
                    // The owner gave up on the phone.
                    PhoneSignerMessage.Failure failure => throw new PhoneSignerException(failure.Code, failure.AttemptsLeft),
                    _ => throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed),
                }).ConfigureAwait(false);
            if (CryptographicOperations.FixedTimeEquals(System.Text.Encoding.ASCII.GetBytes(typed),
                                                        System.Text.Encoding.ASCII.GetBytes(answer.Code))) break;
            attemptsLeft--;
            await link.SendAsync(channel.Seal(new PhoneSignerMessage.Failure("pair", PhoneSignerFailureCode.WrongCode, attemptsLeft)))
                .ConfigureAwait(false);
            if (attemptsLeft <= 0)
            {
                link.Close();
                throw new PhoneSignerException(PhoneSignerFailureCode.WrongCode, 0);
            }
            await showCode(answer.PhoneName, answer.Code, attemptsLeft).ConfigureAwait(false);
        }
        return await Deadline(limits.Handshake, link, async () =>
        {
            await link.SendAsync(channel.Seal(new PhoneSignerMessage.Paired(answer.Nonce))).ConfigureAwait(false);
            if (channel.Open(await link.ReceiveAsync().ConfigureAwait(false)) is not PhoneSignerMessage.Paired { Nonce: null })
                throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
            return await GreetAsync(link, channel, answer.PhoneKey, computerName, limits).ConfigureAwait(false);
        }).ConfigureAwait(false);
    }

    private static async Task<PhoneSignerComputerSession> GreetAsync(IPhoneSignerLink link, PhoneSignerChannel channel,
                                                                     byte[] phoneKey, string computerName,
                                                                     PhoneSignerTimeouts timeouts)
    {
#if LEGACY
        int? ceiSigning = null;
#else
        const int ceiSigning = 1;
#endif
        await link.SendAsync(channel.Seal(new PhoneSignerMessage.Hello(computerName, PhoneSignerContract.ProtocolVersion, ceiSigning)))
            .ConfigureAwait(false);
        switch (channel.Open(await link.ReceiveAsync().ConfigureAwait(false)))
        {
            case PhoneSignerMessage.Identity identity:
                var session = new PhoneSignerComputerSession(link, channel, phoneKey, identity, timeouts);
                _ = Task.Run(session.ListenAsync);
                return session;
            case PhoneSignerMessage.Failure failure:
                throw new PhoneSignerException(failure.Code, failure.AttemptsLeft);
            default:
                throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        }
    }

    /// <summary>Closes <paramref name="link"/> if the operation has not finished in time, which makes its pending read throw.</summary>
    private static async Task<T> Deadline<T>(TimeSpan limit, IPhoneSignerLink link, Func<Task<T>> operation)
    {
#if NETFRAMEWORK
        using var watchdog = new FrameworkWatchdog(() => link.Close(), limit);
#else
        await using var watchdog = new Timer(_ => link.Close(), null, limit, Timeout.InfiniteTimeSpan);
#endif
        return await operation().ConfigureAwait(false);
    }

    /// <summary>
    /// <paramref name="identityChanged"/>: the phone switched to another card (or to none).
    /// <paramref name="ended"/>: the link is gone. Both run on a thread-pool thread.
    /// </summary>
    public void Observe(Action<byte[]?> identityChanged, Action ended)
    {
        bool alreadyClosed;
        lock (_lock)
        {
            _identityChanged = identityChanged;
            _ended = ended;
            alreadyClosed = _closed;
        }
        if (alreadyClosed) ended();
    }

    /// <summary>
    /// Asks the phone for one signature and returns it only after checking it against <paramref name="certificateDer"/>.
    /// Cancelling tells the phone to stop; a card conversation already under way still finishes there.
    /// </summary>
    public async Task<byte[]> SignAsync(PhoneSignerSignRequest request, byte[] certificateDer,
                                        Action<PhoneSignerStage>? progress = null, CancellationToken cancellation = default)
    {
        // A request that cannot be encoded must fail here, not take the link down when it is sent.
        if (!request.IsWellFormed || Convert.ToHexStringLower(SHA256.HashData(certificateDer)) != request.CertificateSha256
#if !LEGACY
            || RomanianCEIProfile.Issued(certificateDer) != PhoneSignerDigestPolicy.IsCeiRequest(request.DigestInfo)
#endif
            || !Encodes(request))
            throw new PhoneSignerException(PhoneSignerFailureCode.InvalidRequest);
        cancellation.ThrowIfCancellationRequested();
        var pending = new Pending(request.Id, new(TaskCreationOptions.RunContinuationsAsynchronously), progress);
        lock (_lock)
        {
            if (_closed) throw new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost);
            if (_pending is not null || _preview is not null || _hub is not null) throw new PhoneSignerException(PhoneSignerFailureCode.Busy);
#if LEGACY
            if (!_announced.AsSpan().SequenceEqual(certificateDer))
#else
            if (PhoneSignerDigestPolicy.IsCeiRequest(request.DigestInfo) && !_announced.AsSpan().SequenceEqual(certificateDer))
#endif
                throw new PhoneSignerException(PhoneSignerFailureCode.CardChanged);
            _pending = pending;
#if LEGACY
            // A concurrent identity change must enqueue its cancellation after this request.
            _outbox.Send(new PhoneSignerMessage.Sign(request));
#endif
        }
#if !LEGACY
        _outbox.Send(new PhoneSignerMessage.Sign(request));
#endif
        (byte[] Signature, byte[] Certificate) result;
#if NETFRAMEWORK
        using (new FrameworkWatchdog(() => Abandon(request.Id, new PhoneSignerException(PhoneSignerFailureCode.Cancelled)), _timeouts.Request))
        using (cancellation.Register(() => Abandon(request.Id, new OperationCanceledException(cancellation))))
#else
        await using (new Timer(_ => Abandon(request.Id, new PhoneSignerException(PhoneSignerFailureCode.Cancelled)), null,
                               _timeouts.Request, Timeout.InfiniteTimeSpan))
        await using (cancellation.Register(() => Abandon(request.Id, new OperationCanceledException(cancellation))))
#endif
        {
            result = await pending.Completion.Task.ConfigureAwait(false);
        }
        if (!result.Certificate.AsSpan().SequenceEqual(certificateDer)) throw new PhoneSignerException(PhoneSignerFailureCode.CardChanged);
        if (!PhoneSignerDigestPolicy.Verify(result.Signature, request.DigestInfo, certificateDer))
            throw new PhoneSignerException(PhoneSignerFailureCode.CardError);
        return result.Signature;
    }

    /// <summary>
    /// Blocking form for the core's signing callbacks (the PAdES/XAdES builders are synchronous). Never call it on
    /// the UI thread.
    /// </summary>
    public byte[] SignAndWait(PhoneSignerSignRequest request, byte[] certificateDer, Action<PhoneSignerStage>? progress = null,
                              CancellationToken cancellation = default) =>
        Task.Run(() => SignAsync(request, certificateDer, progress, cancellation), CancellationToken.None).GetAwaiter().GetResult();

    /// <summary>
    /// Asks the phone's owner, separately from any signature, for the saved preview of the card
    /// <paramref name="certificateDer"/> (spec/phone-signer.md §4.1). Only an explicit user action may start this; it is
    /// never retried. Cancelling withdraws the request. Before use the app decodes the result with
    /// <see cref="IdentityDocument.FromSavedPreview"/>, checks the live phone, certificate and holder again, and clears
    /// the bytes afterwards.
    /// </summary>
    /// <exception cref="PhoneSignerException">Declined, busy, unsupported, another card, a broken transfer, a lost link, or no answer in time.</exception>
    public async Task<byte[]> RequestPreviewAsync(byte[] certificateDer, CancellationToken cancellation = default)
    {
        cancellation.ThrowIfCancellationRequested();
        var preview = new PendingPreview(Convert.ToHexStringLower(SHA256.HashData(certificateDer)));
        lock (_lock)
        {
            PhoneSignerFailureCode? refusal =
                _closed ? PhoneSignerFailureCode.ConnectionLost
                : !_previewSupported ? PhoneSignerFailureCode.Unsupported
                : _pending is not null || _preview is not null || _hub is not null ? PhoneSignerFailureCode.Busy
                : _announced is null ? PhoneSignerFailureCode.NoCard
                : !_announced.AsSpan().SequenceEqual(certificateDer) ? PhoneSignerFailureCode.CardChanged
                : null;
            if (refusal is { } code) throw new PhoneSignerException(code);
            _preview = preview;
            _outbox.Send(new PhoneSignerMessage.PreviewRequest(preview.Id, preview.Hash));
        }
        void Withdraw(Exception error)
        {
            lock (_lock) if (ReferenceEquals(_preview, preview)) EndPreview(error, withdraw: true);
        }
#if NETFRAMEWORK
        using (new FrameworkWatchdog(() => Withdraw(new PhoneSignerException(PhoneSignerFailureCode.Cancelled)), _timeouts.Request))
        using (cancellation.Register(() => Withdraw(new OperationCanceledException(cancellation))))
#else
        await using (new Timer(_ => Withdraw(new PhoneSignerException(PhoneSignerFailureCode.Cancelled)), null,
                               _timeouts.Request, Timeout.InfiniteTimeSpan))
        await using (cancellation.Register(() => Withdraw(new OperationCanceledException(cancellation))))
#endif
        {
            return await preview.Completion.Task.ConfigureAwait(false);
        }
    }

    /// <summary>Called under the lock. Late records of an ended request cannot complete its successor.</summary>
    private void EndPreview(Exception error, bool withdraw = false)
    {
        if (_preview is not { } current) return;
        _preview = null;
        CryptographicOperations.ZeroMemory(current.Bytes);
        if (withdraw) _outbox.Send(new PhoneSignerMessage.Cancel(current.Id));
        current.Completion.TrySetException(error);
    }

#if !LEGACY
    public async Task<Uri> RequestHubLoginAsync(CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        var request = new HubRequest(Guid.NewGuid().ToString("D"), new(TaskCreationOptions.RunContinuationsAsynchronously));
        lock (_lock)
        {
            if (_closed) throw new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost);
            if (!_supportsHub) throw new PhoneSignerException(PhoneSignerFailureCode.Unsupported);
            if (_pending != null || _preview != null || _hub != null) throw new PhoneSignerException(PhoneSignerFailureCode.Busy);
            _hub = request;
            _outbox.Send(new PhoneSignerMessage.HubLogin(request.Id));
        }
        try
        {
            return await request.Result.Task.WaitAsync(TimeSpan.FromMinutes(5), cancellation).ConfigureAwait(false);
        }
        finally
        {
            lock (_lock)
            {
                if (_hub == request)
                {
                    _hub = null;
                    _outbox.Send(new PhoneSignerMessage.Cancel(request.Id));
                }
            }
        }
    }
#endif

    private void Receive(PhoneSignerMessage.PreviewChunk chunk)
    {
        lock (_lock)
        {
            if (_preview is not { } current || current.Id != chunk.Id) return;
            var limit = PhoneSignerContract.MaxPreviewBytes;
#if !LEGACY
            if (_announced is { } der && RomanianCEIProfile.Issued(der)) limit = RomanianCEIImages.TransferLimit;
#endif
            // The total is bounded before anything is allocated for it.
            PhoneSignerFailureCode? refusal =
                chunk.CertificateSha256 != current.Hash ? PhoneSignerFailureCode.CardChanged
                : chunk.Total < 1 || chunk.Total > limit
                  || (current.Bytes is { } started && started.Length != chunk.Total)
                  || chunk.Offset != current.Received || chunk.Offset >= chunk.Total
                  || chunk.Bytes.Length != Math.Min(PhoneSignerContract.PreviewChunkBytes, chunk.Total - chunk.Offset)
                    ? PhoneSignerFailureCode.InvalidRequest
                : null;
            if (refusal is { } code)
            {
                EndPreview(new PhoneSignerException(code), withdraw: true);
                return;
            }
            var bytes = current.Bytes ??= new byte[chunk.Total];
            chunk.Bytes.CopyTo(bytes, current.Received);
            current.Received += chunk.Bytes.Length;
            if (current.Received < bytes.Length) return;
            _preview = null;
            current.Completion.TrySetResult(bytes);
        }
    }

    /// <summary>
    /// Withdraws the signature in flight, if any: the phone is told to stop and the waiting caller is cancelled. A
    /// preview is withdrawn through its own cancellation token.
    /// </summary>
    public void CancelPending()
    {
        string? id;
        lock (_lock) id = _pending?.Id;
        if (id is not null) Abandon(id, new OperationCanceledException());
    }

    public void Close() => Finish();

    private static bool Encodes(PhoneSignerSignRequest request)
    {
        try
        {
            _ = new PhoneSignerMessage.Sign(request).Encode();
            return true;
        }
        catch (PhoneSignerMessageException)
        {
            return false;
        }
    }

    /// <summary>Stops waiting for <paramref name="id"/> locally and tells the phone.</summary>
    private void Abandon(string id, Exception error)
    {
        if (Take(id) is not { } waiting) return;
        _outbox.Send(new PhoneSignerMessage.Cancel(id));
        waiting.Completion.TrySetException(error);
    }

    private Pending? Take(string id)
    {
        lock (_lock)
        {
            if (_pending is not { } current || current.Id != id) return null;
            _pending = null;
            return current;
        }
    }

    private async Task ListenAsync()
    {
        try
        {
            while (true)
            {
                switch (_channel.Open(await _link.ReceiveAsync().ConfigureAwait(false)))
                {
                    case PhoneSignerMessage.Identity identity:
                        Action<byte[]?>? changed;
                        lock (_lock)
                        {
#if LEGACY
                            if (!_announced.AsSpan().SequenceEqual(identity.Certificate))
                            {
                                _selectionVersion++;
                                if (_pending is { } signing)
                                    Abandon(signing.Id, new PhoneSignerException(PhoneSignerFailureCode.CardChanged));
                            }
#endif
                            if (!identity.SupportsPreview || identity.Token is not null || !_announced.AsSpan().SequenceEqual(identity.Certificate))
                                EndPreview(new PhoneSignerException(PhoneSignerFailureCode.CardChanged), withdraw: true);
                            _name = identity.Name;
                            _announced = identity.Certificate;
                            _token = identity.Token;
                            _supportsHub = identity.SupportsHUB;
                            if (!_supportsHub) _hub?.Result.TrySetException(new PhoneSignerException(PhoneSignerFailureCode.Unsupported));
                            _previewSupported = identity.SupportsPreview && identity.Token is null;
                            changed = _identityChanged;
                        }
                        changed?.Invoke(identity.Certificate);
                        break;
                    case PhoneSignerMessage.HubRedirect redirect:
                        lock (_lock)
                        {
                            if (_hub?.Id == redirect.Id)
                            {
                                _hub.Result.TrySetResult(new Uri(redirect.Destination));
                                _hub = null;
                            }
                        }
                        break;
                    case PhoneSignerMessage.PreviewChunk chunk:
                        Receive(chunk);
                        CryptographicOperations.ZeroMemory(chunk.Bytes);
                        break;
                    case PhoneSignerMessage.Progress progress:
                        Action<PhoneSignerStage>? report;
                        lock (_lock) report = _pending?.Id == progress.Id ? _pending.Progress : null;
                        report?.Invoke(progress.Stage);
                        break;
                    case PhoneSignerMessage.Signature signature:
                        Take(signature.Id)?.Completion.TrySetResult((signature.Value, signature.Certificate));
                        break;
                    case PhoneSignerMessage.Failure failure:
                        var reported = new PhoneSignerException(failure.Code, failure.AttemptsLeft);
                        if (Take(failure.Id) is { } refused) refused.Completion.TrySetException(reported.ToCardError());
                        else lock (_lock)
                        {
                            if (_preview?.Id == failure.Id) EndPreview(reported);
                            if (_hub?.Id == failure.Id)
                            {
                                _hub.Result.TrySetException(reported);
                                _hub = null;
                            }
                        }
                        break;
                }
            }
        }
        catch (Exception)
        {
            // A closed link, a record that does not open, a message outside the contract: all end the session.
            Finish();
        }
    }

    private void Finish()
    {
        Pending? waiting;
        Action? notify;
        lock (_lock)
        {
            if (_closed) return;
            _closed = true;
            _hub?.Result.TrySetException(new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost));
            _hub = null;
            EndPreview(new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost));
            waiting = _pending;
            _pending = null;
            notify = _ended;
        }
        _outbox.Finish();
        _link.Close();
        // The phone may still complete the card conversation; its result is lost with the link.
        waiting?.Completion.TrySetException(new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost));
        notify?.Invoke();
    }
}
