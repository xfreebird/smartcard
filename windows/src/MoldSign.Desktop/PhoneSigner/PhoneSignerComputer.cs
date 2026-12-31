using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.Identity;

namespace MoldSign.Desktop.PhoneSigner;

public enum PhoneSignerAvailability { Unknown, Ready, PoweredOff, Unauthorized, Unsupported }

/// <summary>
/// Computer side of the Bluetooth profile (spec/phone-signer.md §4): finds phones that offer the phone-signer
/// service and hands each connected one over as a record link. Which phone is the owner's is decided above, by
/// the handshake. Events may be raised on any thread.
/// </summary>
public interface IPhoneSignerCentral
{
    event Action<PhoneSignerAvailability>? AvailabilityChanged;

    /// <summary>A phone whose characteristics are ready; nothing about it is trusted yet. The string names the device for <see cref="Ignore"/>.</summary>
    event Action<IPhoneSignerLink, string>? Connected;

    /// <summary>Scan and connect to one phone at a time. Bluetooth is used only between Start and Stop.</summary>
    void Start();

    void Stop();

    /// <summary>This phone did not complete the handshake: do not connect to it again before <paramref name="duration"/> passes.</summary>
    void Ignore(string phone, TimeSpan duration);

    /// <summary>Only an explicit new QR offer makes previously ignored phones eligible immediately.</summary>
    void ResetBackoff();
}

/// <summary>This computer's long-term key and the phones it is paired with.</summary>
public interface IPhoneSignerStore
{
    IReadOnlyList<PhoneSignerPeer> Peers { get; }

    void Save(IReadOnlyList<PhoneSignerPeer> peers);

    /// <summary>The key, created on first use. Null when the protected storage of this device refuses.</summary>
    PhoneSignerIdentityKey? Identity();

    /// <summary>Forgets the key and every phone: a later pairing starts from a fresh key.</summary>
    void Reset();
}

public enum PhoneConnection { Off, Searching, Connected, BluetoothOff, BluetoothDenied, Unsupported }

public enum PhonePairingStage
{
    /// <summary>The code is on screen, waiting for a phone to scan it.</summary>
    Waiting,
    /// <summary>A phone scanned the code: its owner types the digits there.</summary>
    Code,
    Connected,
    Expired,
    Failed,
}

/// <summary>The connection dialog: a code to scan, then digits to type on the phone.</summary>
/// <param name="Url">Null when this computer could not create its identity key; the stage is then Failed.</param>
/// <param name="AttemptsLeft">Set after a wrong code was typed on the phone.</param>
public sealed record PhonePairing(string? Url, PhonePairingStage Stage, string Phone = "", string Code = "", int? AttemptsLeft = null);

/// <summary>
/// The computer's view of its phone: the paired devices, the live link and the card the phone signs with.
/// Nothing here holds a PIN; the computer only ever receives finished signatures (spec/phone-signer.md).
/// Every member is used on one thread, the one that owns <c>context</c> (the UI thread); <see cref="Changed"/> is
/// raised there.
/// </summary>
public sealed class PhoneSignerComputer
{
    private readonly IPhoneSignerStore _store;
    private readonly Func<IPhoneSignerCentral> _createCentral;
    private readonly string _computerName;
    private readonly SynchronizationContext _context;
    private readonly PhoneSignerTimeouts _timeouts;
    private readonly TimeSpan _pairingLifetime;
    private List<PhoneSignerPeer> _phones;
    private IPhoneSignerCentral? _central;
    private PhoneSignerComputerSession? _session, _boundPreviewSession;
    private PhoneSignerComputerPairing? _handshake;
    private IPhoneSignerLink? _candidate;
    private volatile object _scan = new();
    private CancellationTokenSource? _expiry;
    private bool _wanted;
    private PhoneSignerAvailability _availability = PhoneSignerAvailability.Unknown;
    /// <summary>Links that broke before a phone was recognised, per phone: the next try waits a little longer.</summary>
    private readonly Dictionary<string, int> _misses = [];

    public PhoneSignerComputer(IPhoneSignerStore store, Func<IPhoneSignerCentral> central, string computerName,
                               SynchronizationContext? context = null, PhoneSignerTimeouts? timeouts = null,
                               TimeSpan? pairingLifetime = null)
    {
        _store = store;
        _createCentral = central;
        _computerName = computerName;
        _context = context ?? SynchronizationContext.Current
            ?? throw new InvalidOperationException("The phone signer needs the UI thread's synchronization context.");
        _timeouts = timeouts ?? PhoneSignerTimeouts.Default;
        _pairingLifetime = pairingLifetime ?? PhoneSignerPairingOffer.Lifetime;
        _phones = [.. store.Peers];
        RestoreCachedCertificate();
    }

    public event Action? Changed;

    private void Notify()
    {
        BindPreview();
        Changed?.Invoke();
    }

    /// <summary>Most recently used first.</summary>
    public IReadOnlyList<PhoneSignerPeer> Phones => _phones;
    public PhoneConnection Connection { get; private set; } = PhoneConnection.Off;
    /// <summary>The card announced by the connected phone; while searching, the one it announced last time.</summary>
    public CertificateSummary? Certificate { get; private set; }
    /// <summary>The USB token that holds <see cref="Certificate"/>; null: an identity card, or a phone too old to say.</summary>
    public TokenFamily? Token { get; private set; }
    /// <summary>Where the phone is with the request in flight.</summary>
    public PhoneSignerStage? Stage { get; private set; }
    public PhonePairing? Pairing { get; private set; }

    public PhoneSignerPeer? Phone => _phones.FirstOrDefault();
    public bool CanSign => Connection == PhoneConnection.Connected && Certificate is not null;
    /// <summary>The authenticated link, for the document signer.</summary>
    public PhoneSignerComputerSession? LiveSession => Connection == PhoneConnection.Connected ? _session : null;

    /// <summary>Portrait and details of the live card, never requested by signing or pairing.</summary>
    public PhoneIdentityPreview Preview { get; } = new();

    /// <summary>The live session behind <paramref name="card"/>, or null when that selection is over.</summary>
    public PhoneSignerComputerSession? SessionFor(PhoneIdentityPreview.Card card) =>
        ReferenceEquals(Preview.Selected, card) && EligiblePreviewSession is { } session && ReferenceEquals(session, _boundPreviewSession)
        && session.Certificate.AsSpan().SequenceEqual(card.Certificate.Der) ? session : null;

    // Eligibility is checked against the live link, separately from the session bound to the displayed preview.
    private PhoneSignerComputerSession? EligiblePreviewSession =>
        LiveSession is { IsOpen: true } session && Pairing is null && Phone?.Is(session.PhoneKey) == true ? session : null;

    /// <summary>A preview belongs to one connection and one card: anything else ends it before the change is announced.</summary>
    private void BindPreview()
    {
        var session = EligiblePreviewSession;
        // A USB token has no identity document to show, import or save.
        if (session is null || Token is not null || Certificate is not { } certificate || !session.Certificate.AsSpan().SequenceEqual(certificate.Der))
        {
            _boundPreviewSession = null;
            Preview.Connect(null);
            return;
        }
        if (ReferenceEquals(session, _boundPreviewSession) && Preview.Selected is { } current && current.SupportsImport == session.SupportsPreview
            && current.Certificate.Der.AsSpan().SequenceEqual(certificate.Der)) return;
        _boundPreviewSession = session;
        Preview.Connect(new PhoneIdentityPreview.Card(certificate, session.SupportsPreview));
    }

    /// <summary>
    /// The user asked to see the portrait and details saved on the phone: its owner approves there, separately from any
    /// signature. The result appears in <see cref="Preview"/>.
    /// </summary>
    /// <exception cref="PhoneSignerException"/>
    /// <exception cref="IdentityDocumentException"/>
    /// <exception cref="OperationCanceledException"/>
    public Task ImportPreviewAsync(PhoneIdentityPreview.Card card, CancellationToken cancellation = default) =>
        Preview.LoadAsync(card, PhoneIdentityPreview.Origin.Phone, async cancelled =>
        {
            var session = SessionFor(card) ?? throw new OperationCanceledException();
            var bytes = await session.RequestPreviewAsync(card.Certificate.Der, cancelled);
            if (ReferenceEquals(SessionFor(card), session)) return bytes;
#if NETFRAMEWORK
            CryptographicOperations.ZeroMemory(bytes);
#else
            System.Security.Cryptography.CryptographicOperations.ZeroMemory(bytes);
#endif
            throw new OperationCanceledException();
        }, cancellation);

    /// <summary>The owner chose "Phone" on the Sign screen (or left it). Bluetooth is used only while that holds.</summary>
    public void SetWanted(bool wanted)
    {
        _wanted = wanted;
        Refresh();
    }

    public void Report(PhoneSignerStage? stage)
    {
        if (Stage == stage) return;
        Stage = stage;
        Notify();
    }

    // MARK: Pairing

    public void BeginPairing()
    {
        // No notification in between: the connection dialog closes itself when it sees "no pairing", and it is
        // listening while this runs (it opened first, and "New code" calls this again).
        StopPairing();
        if (_store.Identity() is not { } identity)
        {
            Pairing = new PhonePairing(null, PhonePairingStage.Failed);
            Refresh();
            return;
        }
        var handshake = new PhoneSignerComputerPairing(identity, _computerName);
        _handshake = handshake;
        Pairing = new PhonePairing(handshake.Pairing.Url, PhonePairingStage.Waiting);
        // The owner may have just reset the phone. End the old scan before clearing its
        // backoff so a late reconnect cannot suppress the phone for the lifetime of this QR.
        _central?.Stop();
        RetireCandidate();
        _session?.Close();
        _session = null;
        Stage = null;
        RestoreCachedCertificate();
        _misses.Clear();
        _central?.ResetBackoff();
        var expiry = _expiry = new CancellationTokenSource();
        _ = ExpireAsync(expiry.Token);
        Refresh();
    }

    /// <summary>Stops the code's five-minute timer. The token stays readable after its source is disposed.</summary>
    private void CancelExpiry()
    {
        if (_expiry is null) return;
        _expiry.Cancel();
        _expiry.Dispose();
        _expiry = null;
    }

    private async Task ExpireAsync(CancellationToken cancelled)
    {
        try
        {
            await Task.Delay(_pairingLifetime, cancelled);
        }
        catch (OperationCanceledException)
        {
            return;
        }
        if (cancelled.IsCancellationRequested || Pairing?.Stage != PhonePairingStage.Waiting) return;
        _handshake = null;
        RetireCandidate();
        Pairing = Pairing with { Stage = PhonePairingStage.Expired };
        Refresh();
    }

    public void EndPairing()
    {
        StopPairing();
        Refresh();
    }

    private void StopPairing()
    {
        CancelExpiry();
        if (_handshake is not null) RetireCandidate();
        _handshake = null;
        Pairing = null;
    }

    private void RetireCandidate()
    {
        _scan = new object();
        var previous = _candidate;
        _candidate = null;
        previous?.Close();
    }

    public void Forget(PhoneSignerPeer phone)
    {
        _phones.RemoveAll(peer => peer.Is(phone.Key));
        if (_session is { } session && phone.Is(session.PhoneKey)) session.Close();
        if (_phones.Count == 0)
        {
            // A later pairing starts from a fresh key: nothing links it to the forgotten phone.
            _store.Reset();
            Certificate = null;
        }
        else
        {
            _store.Save(_phones);
            if (_session is null) RestoreCachedCertificate();
        }
        Refresh();
    }

    /// <summary>
    /// Removes a card from every phone's history, keeping the pairings. Its live announcement can still be used for
    /// signing until the phone changes cards or disconnects. False: the stored list could not be rewritten; call again.
    /// </summary>
    /// <param name="certificateSha1">Hex, either case (<see cref="CertificateSummary.Sha1"/>).</param>
    public bool ForgetCard(string certificateSha1)
    {
        bool Matches(PhoneSignerPeer peer) => peer.Certificate is { } der && SavedCards.CertificateId(der) is { } id
            && string.Equals(id, certificateSha1, StringComparison.OrdinalIgnoreCase);
        PhoneSignerPeer Scrubbed(PhoneSignerPeer peer) => Matches(peer) ? peer with { Certificate = null, Token = null } : peer;

        // Scrub the display even if persistence fails. Check storage independently, so a retry still finds a
        // certificate that is already gone from memory.
        var changed = _phones.Any(Matches);
        if (changed) _phones = [.. _phones.Select(Scrubbed)];
        var stale = LiveSession is null && string.Equals(Certificate?.Sha1, certificateSha1, StringComparison.OrdinalIgnoreCase);
        if (stale) RestoreCachedCertificate();
        var stored = _store.Peers;
        var saved = true;
        if (stored.Any(Matches))
        {
            _store.Save([.. stored.Select(Scrubbed)]);
            saved = !_store.Peers.Any(Matches);
        }
        if (changed || stale) Notify();
        return saved;
    }

    /// <summary>What is shown while no phone is connected: the card the most recent phone announced last.</summary>
    private void RestoreCachedCertificate()
    {
        var cached = Phone?.Certificate;
        Token = cached is null ? null : Phone?.Token;
        if (Certificate is { } shown && cached.AsSpan().SequenceEqual(shown.Der)) return;
        Certificate = Summary(cached);
    }

    // MARK: Link

    private void Refresh()
    {
        var active = _handshake is not null || (_wanted && _phones.Count > 0);
        if (!active)
        {
            _central?.Stop();
            RetireCandidate();
            _session?.Close();
            _session = null;
            RestoreCachedCertificate();
            Stage = null;
            Connection = PhoneConnection.Off;
            Notify();
            return;
        }
        if (_central is null)
        {
            _central = _createCentral();
            _central.AvailabilityChanged += value => _context.Post(_ => AvailabilityChanged(value), null);
            _central.Connected += (link, phone) =>
            {
                var scan = _scan;
                _context.Post(_ => _ = CandidateAsync(link, phone, scan), null);
            };
        }
        _central.Start();
        if (_session is null) Connection = Idle;
        Notify();
    }

    private PhoneConnection Idle => _availability switch
    {
        PhoneSignerAvailability.PoweredOff => PhoneConnection.BluetoothOff,
        PhoneSignerAvailability.Unauthorized => PhoneConnection.BluetoothDenied,
        PhoneSignerAvailability.Unsupported => PhoneConnection.Unsupported,
        _ => PhoneConnection.Searching,
    };

    private void AvailabilityChanged(PhoneSignerAvailability value)
    {
        _availability = value;
        if (_session is not null || Connection == PhoneConnection.Off) return;
        Connection = Idle;
        Notify();
    }

    /// <summary>A phone offering the service is connected. The handshake decides whether it is ours.</summary>
    private async Task CandidateAsync(IPhoneSignerLink link, string id, object scan)
    {
        if (!ReferenceEquals(_scan, scan) || _session is not null || _candidate is not null)
        {
            link.Close();
            return;
        }
        _candidate = link;
        try
        {
            if (_handshake is { } handshake && Pairing?.Stage == PhonePairingStage.Waiting)
            {
                await PairAsync(link, id, handshake);
                return;
            }
            if (_handshake is not null || !_wanted || _store.Identity() is not { } identity)
            {
                link.Close();
                return;
            }
            await ReconnectAsync(link, id, identity);
        }
        finally
        {
            if (ReferenceEquals(_candidate, link)) _candidate = null;
        }
    }

    private async Task ReconnectAsync(IPhoneSignerLink link, string id, PhoneSignerIdentityKey identity)
    {
        var known = _phones.ToArray();
        var refused = 0;
        foreach (var phone in known)
        {
            if (!ReferenceEquals(_candidate, link) || !link.IsOpen) break;
            try
            {
                var session = await PhoneSignerComputerSession.OpenAsync(link, identity, phone, _computerName, _timeouts);
                if (!ReferenceEquals(_candidate, link))
                {
                    session.Close();
                    return;
                }
                _misses.Remove(id);
                Adopt(session);
                return;
            }
            catch (PhoneSignerHandshakeException)
            {
                refused++;   // another phone, or one that no longer knows this computer
            }
            catch (Exception)
            {
                break;
            }
        }
        link.Close();
        if (!ReferenceEquals(_candidate, link)) return;
        if (refused == known.Length)
        {
            // It answered for every phone this computer knows and is none of them.
            _central?.Ignore(id, TimeSpan.FromSeconds(300));
        }
        else
        {
            // The link broke or the phone was not ready (app just opened, Bluetooth hiccup): try again soon,
            // and more slowly if it keeps happening.
            var count = _misses.GetValueOrDefault(id);
            _misses[id] = count + 1;
            _central?.Ignore(id, TimeSpan.FromSeconds(Math.Min(1.5 * Math.Pow(2, count), 120)));
        }
    }

    private async Task PairAsync(IPhoneSignerLink link, string id, PhoneSignerComputerPairing handshake)
    {
        try
        {
            var session = await PhoneSignerComputerSession.PairAsync(link, handshake, _computerName, (name, code, attemptsLeft) =>
            {
                var shown = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                _context.Post(_ =>
                {
                    if (ReferenceEquals(_handshake, handshake)) Show(code, name, attemptsLeft);
                    shown.TrySetResult();
                }, null);
                return shown.Task;
            }, _timeouts);
            if (Pairing is null || !ReferenceEquals(_handshake, handshake))
            {
                session.Close();
                return;
            }
            CancelExpiry();
            _handshake = null;
            _misses.Remove(id);
            Pairing = Pairing with { Stage = PhonePairingStage.Connected, Phone = session.PhoneName };
            Adopt(session);
        }
        catch (Exception)
        {
            link.Close();
            if (!ReferenceEquals(_handshake, handshake)) return;
            if (Pairing?.Stage == PhonePairingStage.Waiting)
            {
                // Not the phone that scanned this code, or not yet: look again in a moment.
                _central?.Ignore(id, TimeSpan.FromSeconds(3));
            }
            else if (Pairing is not null)
            {
                // A phone saw the digits and did not finish: this scanned code is spent.
                _handshake = null;
                Pairing = Pairing with { Stage = PhonePairingStage.Failed };
                Refresh();
            }
        }
    }

    /// <summary>Only a phone that scanned this computer's code gets this far.</summary>
    private void Show(string code, string phone, int? attemptsLeft)
    {
        if (Pairing is null || _handshake is null) return;
        Pairing = Pairing with { Stage = PhonePairingStage.Code, Phone = phone, Code = code, AttemptsLeft = attemptsLeft };
        Notify();
    }

    private void Adopt(PhoneSignerComputerSession session)
    {
        _session = session;
        Connection = PhoneConnection.Connected;
        IdentityChanged(session);
        session.Observe(
            identityChanged: _ => _context.Post(_ =>
            {
                if (ReferenceEquals(_session, session)) IdentityChanged(session);
            }, null),
            ended: () => _context.Post(_ =>
            {
                if (!ReferenceEquals(_session, session)) return;
                _session = null;
                RestoreCachedCertificate();
                Stage = null;
                if (Connection == PhoneConnection.Connected) Connection = Idle;
                Notify();
            }, null));
    }

    private void IdentityChanged(PhoneSignerComputerSession session)
    {
        var (der, token) = session.Announcement;
        var known = _phones.FirstOrDefault(peer => peer.Is(session.PhoneKey));
        // A repeated announcement on this link must not cache a forgotten card again.
        var repeated = known is not null && Phone?.Is(session.PhoneKey) == true && (Certificate?.Der).AsSpan().SequenceEqual(der);
        var peer = (known ?? new PhoneSignerPeer(session.PhoneKey, session.PhoneName, DateTimeOffset.UtcNow)) with
        {
            Name = session.PhoneName, Certificate = repeated ? known!.Certificate : der,
        };
        // An app updated on the phone names the token for a card it announced before.
        peer = peer with { Token = peer.Certificate is null ? null : token };
        Certificate = Summary(der);
        Token = token;
        _phones.RemoveAll(other => other.Is(peer.Key));
        _phones.Insert(0, peer);
        _store.Save(_phones);
        Notify();
    }

    private static CertificateSummary? Summary(byte[]? der)
    {
        if (der is null) return null;
        try
        {
            return CertificateSummary.FromDer(der);
        }
        catch (Exception)
        {
            return null;   // not a certificate: the phone has no usable card
        }
    }
}
