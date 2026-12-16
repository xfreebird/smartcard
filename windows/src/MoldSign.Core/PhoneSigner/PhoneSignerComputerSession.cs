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
            await foreach (var message in _queue.Reader.ReadAllAsync().ConfigureAwait(false))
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

    private readonly IPhoneSignerLink _link;
    private readonly PhoneSignerChannel _channel;
    private readonly PhoneSignerOutbox _outbox;
    private readonly PhoneSignerTimeouts _timeouts;
    private readonly Lock _lock = new();
    private string _name;
    private byte[]? _announced;
    private Pending? _pending;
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

    public bool IsOpen
    {
        get { lock (_lock) return !_closed; }
    }

    private PhoneSignerComputerSession(IPhoneSignerLink link, PhoneSignerChannel channel, byte[] phoneKey, string name,
                                       byte[]? certificate, PhoneSignerTimeouts timeouts)
    {
        _link = link;
        _channel = channel;
        PhoneKey = phoneKey;
        _name = name;
        _announced = certificate;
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
        await link.SendAsync(channel.Seal(new PhoneSignerMessage.Hello(computerName, PhoneSignerContract.ProtocolVersion)))
            .ConfigureAwait(false);
        switch (channel.Open(await link.ReceiveAsync().ConfigureAwait(false)))
        {
            case PhoneSignerMessage.Identity identity:
                var session = new PhoneSignerComputerSession(link, channel, phoneKey, identity.Name, identity.Certificate, timeouts);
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
        await using var watchdog = new Timer(_ => link.Close(), null, limit, Timeout.InfiniteTimeSpan);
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
            || !Encodes(request))
            throw new PhoneSignerException(PhoneSignerFailureCode.InvalidRequest);
        cancellation.ThrowIfCancellationRequested();
        var pending = new Pending(request.Id, new(TaskCreationOptions.RunContinuationsAsynchronously), progress);
        lock (_lock)
        {
            if (_closed) throw new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost);
            if (_pending is not null) throw new PhoneSignerException(PhoneSignerFailureCode.Busy);
            _pending = pending;
        }
        _outbox.Send(new PhoneSignerMessage.Sign(request));
        (byte[] Signature, byte[] Certificate) result;
        await using (new Timer(_ => Abandon(request.Id, new PhoneSignerException(PhoneSignerFailureCode.Cancelled)), null,
                               _timeouts.Request, Timeout.InfiniteTimeSpan))
        await using (cancellation.Register(() => Abandon(request.Id, new OperationCanceledException(cancellation))))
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

    /// <summary>Withdraws the request in flight, if any: the phone is told to stop and the waiting caller is cancelled.</summary>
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
                            _name = identity.Name;
                            _announced = identity.Certificate;
                            changed = _identityChanged;
                        }
                        changed?.Invoke(identity.Certificate);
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
                        Take(failure.Id)?.Completion.TrySetException(new PhoneSignerException(failure.Code, failure.AttemptsLeft).ToCardError());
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
