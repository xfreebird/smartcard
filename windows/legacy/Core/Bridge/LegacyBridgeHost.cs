using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using MoldSign.App.Services;
using MoldSign.Desktop.Mcp;

namespace MoldSign.Core;

/// <summary>Origin-checked browser signing on loopback. Native file requests require a separate local grant.</summary>
public sealed partial class LegacyBridgeHost : IDisposable
{
    private readonly object _lifecycle = new();
    private readonly LegacySigningService _service;
    private readonly Func<LegacyCertificate, string, string, LegacySigningOptions, string?> _approve;
    private readonly Func<IReadOnlyList<LegacyCertificate>> _cards;
    private readonly string? _identityPath;
    private readonly string _password;
    // A requested port can be zero in tests. HttpPort and HttpsPort report the actual bound endpoints.
    private readonly int _requestedHttpPort, _requestedHttpsPort;
    private Server? _server;
    private bool _disposed;
    private Source _source = new(null);

    // Null selects a local reader. A selected phone which is unavailable offers no
    // cards. Replacing the delegate invalidates offers, even for the same certificate.
    public Func<LegacyPhoneSigner?>? PhoneSource
    {
        get => Volatile.Read(ref _source).Capture;
        set => Interlocked.Exchange(ref _source, new Source(value)).Cancel();
    }

    public Func<LegacyCardDetails, string, string, LegacySigningOptions, bool>? ApprovePhone { get; set; }

    /// <summary>Websites may get a visible stamp: a setting, off at first.</summary>
    public Func<bool>? StampsWanted { get; set; }
    /// <summary>Asks where the stamp goes in these bytes, before any PIN. Null refuses the request; options without a
    /// stamp sign invisibly, as the person chose.</summary>
    public Func<byte[], string, LegacySigningOptions, CancellationToken, LegacySigningOptions?>? PlaceStamp { get; set; }
    public Func<LegacyCardDetails, string, string, LegacySigningOptions, CancellationToken, bool>? ApprovePhoneCancellable { get; set; }
    // Window coordinator for an entire signing operation, independent of the
    // shorter approval dialog. Both hooks run on the worker, outside _gate.
    public Func<bool>? TryBeginRequest { get; set; }
    public Action? EndRequest { get; set; }
    public Action<bool>? PhoneRequestActivity { get; set; }
    public Func<LegacyCertificate, string, string, LegacySigningOptions, CancellationToken, string?>? ApproveCancellable { get; set; }
    public Func<LegacyCertificate, string, string, LegacySigningOptions, CancellationToken, string?>? ApproveMpassSacCancellable { get; set; }

    private sealed class Source(Func<LegacyPhoneSigner?>? capture)
    {
        internal readonly Func<LegacyPhoneSigner?>? Capture = capture;
        internal readonly CancellationTokenSource Changed = new();
        internal void Cancel()
        {
            try { Changed.Cancel(); }
            catch (AggregateException) { } // A closing transport cannot undo a source change.
        }
    }

#if NET10_0_OR_GREATER
    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
#endif
    public LegacyBridgeHost(LegacySigningService service, Func<LegacyCertificate, string, string, string?> approve)
        : this(service, (certificate, origin, description, _) => approve(certificate, origin, description)) { }

#if NET10_0_OR_GREATER
    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
#endif
    public LegacyBridgeHost(LegacySigningService service,
        Func<LegacyCertificate, string, string, LegacySigningOptions, string?> approve)
        : this(service, approve, 18480, 18443) { }

#if NET10_0_OR_GREATER
    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
#endif
    public LegacyBridgeHost(LegacySigningService service,
        Func<LegacyCertificate, string, string, LegacySigningOptions, string?> approve,
        int httpPort, int httpsPort)
        : this(service, approve, () => Discover(service), null, BridgeTls.Password, httpPort, httpsPort)
    {
        if (httpPort is < 1 or > 65535) throw new ArgumentOutOfRangeException(nameof(httpPort));
        if (httpsPort is < 1 or > 65535 || httpPort == httpsPort) throw new ArgumentOutOfRangeException(nameof(httpsPort));
    }

    // Tests inject only synthetic identities, certificates and a simulated reader.
    internal LegacyBridgeHost(LegacySigningService service, Func<LegacyCertificate, string, string, string?> approve,
        Func<IReadOnlyList<LegacyCertificate>> cards, string identityPath, string password,
        int httpPort = 0, int httpsPort = 0)
        : this(service, (certificate, origin, description, _) => approve(certificate, origin, description),
            cards, identityPath, password, httpPort, httpsPort) { }

    internal LegacyBridgeHost(LegacySigningService service,
        Func<LegacyCertificate, string, string, LegacySigningOptions, string?> approve,
        Func<IReadOnlyList<LegacyCertificate>> cards, string? identityPath, string password,
        int httpPort = 0, int httpsPort = 0)
    {
        _service = service;
        _approve = approve;
        _cards = cards;
        _identityPath = identityPath;
        _password = password;
        _requestedHttpPort = httpPort;
        _requestedHttpsPort = httpsPort;
    }

#if NET10_0_OR_GREATER
    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
#endif
    private static IReadOnlyList<LegacyCertificate> Discover(LegacySigningService service)
    {
        var offered = new List<LegacyCertificate>();
        foreach (var reader in service.Readers().Where(item => item.CardPresent))
        {
            try { offered.AddRange(service.Certificates(reader.Name)); }
            catch (CardException) { } // No identity from an unreadable or disabled reader. Do not retry it.
        }
        return offered;
    }

    public bool IsRunning { get { lock (_lifecycle) return _server?.Valid == true; } }
    public bool HasTls => IsRunning;
    public int HttpPort { get { lock (_lifecycle) return _server?.HttpPort ?? 0; } }
    public int HttpsPort { get { lock (_lifecycle) return _server?.HttpsPort ?? 0; } }

    public void Start()
    {
        lock (_lifecycle)
        {
            if (_disposed) throw new ObjectDisposedException(nameof(LegacyBridgeHost));
            if (_server?.Valid == true) return;
            if (_server != null) Stop();
            _ = BridgeOriginPolicy.Default;
            LegacyBridgeIdentity identity;
            try { identity = new LegacyBridgeIdentity(_identityPath ?? ResolveIdentityPath(), _password); }
            catch (Exception) { throw new InvalidDataException("The HTTPS identity is unavailable or invalid."); }
            var server = new Server(this, identity);
            try { server.Open(); }
            catch { server.Dispose(); throw; }
            _server = server;
        }
    }

    public void Stop()
    {
        lock (_lifecycle)
        {
            RevokeNativeFolder();
            _server?.Dispose();
            _server = null;
        }
    }

    private void StopIfCurrent(Server server)
    {
        lock (_lifecycle)
            if (ReferenceEquals(server, _server)) Stop();
    }

    public void Dispose()
    {
        lock (_lifecycle) { _disposed = true; Stop(); }
    }

    private sealed class Server(LegacyBridgeHost host, LegacyBridgeIdentity identity) : IDisposable
    {
        private const string PollPrefix = "/sign/data/PKCS11/";
        private const string AllowHeaders = "Origin, x-requested-with, content-type, accept, error, Location";
        private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(10);
        private readonly object _gate = new();
        private readonly TcpListener _http = new(IPAddress.Loopback, host._requestedHttpPort);
        private readonly TcpListener _https = new(IPAddress.Loopback, host._requestedHttpsPort);
        private readonly HashSet<TcpClient> _clients = [];
        private readonly List<Job> _jobs = [];
        private readonly Dictionary<string, Offer> _offers = new(StringComparer.Ordinal);
        private readonly CancellationTokenSource _shutdown = new();
        private Task _worker = Task.CompletedTask;
        private Timer? _expiry;
        private bool _stopped, _discovering;
        private int _incoming;

        internal int HttpPort => ((IPEndPoint)_http.LocalEndpoint).Port;
        internal int HttpsPort => ((IPEndPoint)_https.LocalEndpoint).Port;
        internal bool Valid => identity.IsCurrent;

        private sealed record Offer(IReadOnlyList<LegacyCertificate> Cards, Stopwatch Age, Source Source,
            LegacyPhoneSigner? Phone, NativeGrant? Grant)
        {
            internal bool StillSelected(LegacyBridgeHost owner) => ReferenceEquals(Source, Volatile.Read(ref owner._source));

            // Capture may dispatch to the UI thread. Never run this while holding _gate.
            internal bool CanSign(LegacyBridgeHost owner)
            {
                if (!StillSelected(owner)) return false;
                if (Source.Capture is null) return Phone is null;
                return Phone is { IsCurrent: true } && Phone.IsSameSession(Source.Capture()) && StillSelected(owner);
            }
        }

        private sealed class Job(string scope, string origin, LegacyCertificate selected, BridgePayload document,
            Offer offer, NativeBridgeDocument? file, MpassSacRequest? mpassSac = null, bool nativeMpass = false,
            string? batch = null)
        {
            internal readonly string Scope = scope, Origin = origin, Id = Guid.NewGuid().ToString("D");
            internal string Batch => batch ?? Id;
            internal readonly LegacyCertificate Selected = selected;
            internal readonly Offer Binding = offer;
            internal readonly NativeBridgeDocument? File = file;
            internal readonly MpassSacRequest? MpassSac = mpassSac;
            internal readonly bool NativeMpass = nativeMpass;
            internal string PollPath => File is null ? PollPrefix + Id + "/Any"
                : (File.Pdf ? "/sign/pdf/PKCS11/" : "/sign/file/PKCS11/") + Id;
            internal readonly Stopwatch Age = Stopwatch.StartNew();
            internal BridgePayload? Input = document;
            internal byte[]? Output;
            internal bool Started, Done, Polling;
            internal int Size => File != null && Input != null ? AppMcpFolder.InputLimit :
                Input?.Data.Length ?? Output?.Length ?? 0;
        }

        internal void Open()
        {
            _http.ExclusiveAddressUse = _https.ExclusiveAddressUse = true;
            _https.Start(16);
            _http.Start(16);
            _expiry = new Timer(_ => Expire(), null, 5000, 5000);
            _worker = Task.Factory.StartNew(ProcessJobs, CancellationToken.None,
                TaskCreationOptions.LongRunning, TaskScheduler.Default);
            _ = Accept(_https, true);
            _ = Accept(_http, false);
        }

        public void Dispose()
        {
            TcpClient[] active;
            lock (_gate)
            {
                if (_stopped) return;
                _stopped = true;
                _expiry?.Dispose();
                _offers.Clear();
                foreach (var job in _jobs) Forget(job);
                _jobs.Clear();
                active = _clients.ToArray();
                Monitor.PulseAll(_gate);
            }
            try
            {
                _http.Stop();
                _https.Stop();
                foreach (var client in active) client.Close();
            }
            finally
            {
                try { _shutdown.Cancel(); }
                catch (AggregateException) { }
                // A review may be waiting for the dispatcher that called Stop. Never join
                // it here. Only the job worker links this token, so dispose after it exits.
                _ = _worker.ContinueWith(_ => _shutdown.Dispose(), CancellationToken.None,
                    TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
            }
        }

        private static void Clear(byte[]? bytes)
        {
            if (bytes != null) Array.Clear(bytes, 0, bytes.Length);
        }

        private static void Forget(Job job)
        {
            if (!job.Started) Clear(job.Input?.Data); // The worker owns an active signing snapshot.
            Clear(job.Output);
        }

        private void Expire()
        {
            if (!Valid) { host.StopIfCurrent(this); return; }
            lock (_gate)
            {
                foreach (var job in _jobs.Where(job => job.Age.Elapsed >= Lifetime).ToArray())
                {
                    _jobs.Remove(job);
                    Forget(job);
                }
                foreach (var key in _offers.Where(pair => pair.Value.Age.Elapsed >= Lifetime).Select(pair => pair.Key).ToArray())
                    _offers.Remove(key);
                Monitor.PulseAll(_gate);
            }
        }

        private async Task Accept(TcpListener listener, bool secure)
        {
            while (true)
            {
                TcpClient client;
                try { client = await listener.AcceptTcpClientAsync().ConfigureAwait(false); }
                catch (Exception)
                {
                    // A listener failure disables both ports. A stale server may not stop a new one.
                    host.StopIfCurrent(this);
                    return;
                }
                lock (_gate)
                {
                    if (_stopped || _clients.Count >= 16) { client.Close(); continue; }
                    _clients.Add(client);
                }
                // Even a client accepted just before shutdown must run Handle's socket cleanup.
                _ = Task.Run(() => Handle(client, secure), CancellationToken.None);
            }
        }

        private void Handle(TcpClient client, bool secure)
        {
            try
            {
                if (client.Client.RemoteEndPoint is not IPEndPoint remote || !IPAddress.IsLoopback(remote.Address)) return;
                client.ReceiveTimeout = client.SendTimeout = 15000;
                using var deadline = new Timer(_ => client.Close(), null, 60000, Timeout.Infinite);
                using var network = client.GetStream();
                using var stream = secure ? identity.Accept(network) : network;
                var headers = new Dictionary<string, string>();
                RequestFrame? frame = null;
                try
                {
                    frame = new RequestFrame(stream, BridgeWire.ReadHead(stream));
                    Dispatch(frame, secure, deadline, headers);
                }
                catch (BridgeSizeException) { BridgeWire.Write(stream, 413, headers); }
                catch (InvalidDataException) { BridgeWire.Write(stream, 400, headers); }
                frame?.DiscardAfterReply(client);
            }
            catch (Exception) { } // Closed sockets and TLS failures expose no request data.
            finally
            {
                client.Close();
                lock (_gate) _clients.Remove(client);
            }
        }

        private sealed class RequestFrame(Stream stream, BridgeRequest head)
        {
            internal readonly Stream Stream = stream;
            internal readonly BridgeRequest Head = head;
            private int _remaining = head.BodyLength;

            internal void ReadBody(byte[] bytes)
            {
                while (_remaining > 0)
                {
                    var count = Stream.Read(bytes, bytes.Length - _remaining, _remaining);
                    if (count == 0) throw new EndOfStreamException();
                    _remaining -= count;
                }
            }

            // Closing with unread POST bytes can reset the connection and lose a refusal.
            // After flushing the final reply, discard only the validated remainder. Never
            // solicit, parse or dispatch these bytes. Keep the original deadline active.
            internal void DiscardAfterReply(TcpClient client)
            {
                if (_remaining == 0) return;
                using var limit = new Timer(_ => client.Close(), null, 1000, Timeout.Infinite);
                var buffer = new byte[Math.Min(8192, _remaining)];
                try
                {
                    while (_remaining > 0)
                    {
                        var count = Stream.Read(buffer, 0, Math.Min(buffer.Length, _remaining));
                        if (count == 0) break;
                        _remaining -= count;
                    }
                }
                finally { Clear(buffer); }
            }
        }

        private void Dispatch(RequestFrame frame, bool secure, Timer deadline, Dictionary<string, string> headers)
        {
            var stream = frame.Stream;
            var request = frame.Head;
            if (!Valid) { BridgeWire.Write(stream, 503, headers); return; }
            var port = secure ? HttpsPort : HttpPort;
            var authority = (secure ? LegacyBridgeIdentity.Host : "127.0.0.1") + ":" + port;
            request.Headers.TryGetValue("Origin", out var origin);
            request.Headers.TryGetValue(BridgeOriginPolicy.DesktopClientHeaderName, out var desktop);
            var fileRoute = request.Path.StartsWith("/sign/file", StringComparison.Ordinal) ||
                request.Path.StartsWith("/sign/pdf", StringComparison.Ordinal);
            var control = request.Path is "/hello" or "/certificates/refresh";
            var nativeCaller = origin is null && !request.Headers.ContainsKey("Referer") &&
                !request.Headers.Keys.Any(key => key.StartsWith("Sec-Fetch-", StringComparison.OrdinalIgnoreCase));
            var grant = nativeCaller ? Volatile.Read(ref host._native) : null;
            var nativeRoute = grant != null && (fileRoute || control ||
                (request.Method == "GET" && request.Path is "/certificates" or "/certificates/"));
            if (!request.Headers.TryGetValue("Host", out var target) ||
                !(target.Equals(authority, StringComparison.OrdinalIgnoreCase) || target == "127.0.0.1:" + port) ||
                (!nativeRoute && !BridgeOriginPolicy.Default.IsAllowed(origin, desktop)) ||
                (origin is null && !nativeCaller) ||
                (origin != null && (!Uri.TryCreate(origin, UriKind.Absolute, out var uri) ||
                    uri.Scheme is not ("https" or "http") || uri.UserInfo.Length != 0 ||
                    uri.GetLeftPart(UriPartial.Authority) != origin.TrimEnd('/'))) ||
                ((fileRoute || control) && (!nativeRoute || request.Method == "OPTIONS")))
            {
                BridgeWire.Write(stream, 403, headers);
                return;
            }
            if (origin != null)
            {
                headers["Access-Control-Allow-Origin"] = origin;
                headers["Vary"] = "Origin";
            }
            headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS";
            headers["Access-Control-Allow-Headers"] = AllowHeaders;
            headers["Access-Control-Expose-Headers"] = AllowHeaders + ", sessionId";
            headers["Access-Control-Max-Age"] = "3600";
            var scope = (secure ? "https:" : "http:") + origin;
            if (request.Method == "OPTIONS")
            {
                headers["Access-Control-Allow-Private-Network"] = "true";
                BridgeWire.Write(stream, 200, headers);
            }
            else if (request.Method == "GET" && request.Path == "/hello")
                BridgeWire.Write(stream, 200, headers, "Hello world"u8.ToArray(), media: "text/plain");
            else if (request.Method == "POST" && request.Path == "/certificates/refresh")
            {
                lock (_gate) _offers.Remove(scope);
                BridgeWire.Write(stream, 200, headers);
            }
            else if (request.Method == "GET" && request.Path is "/certificates" or "/certificates/")
                ListCards(stream, scope, headers, grant);
            else if (request.Method == "POST" && request.Path is "/sign/data" or "/sign/pdf" or "/sign/file")
                Submit(frame, scope, fileRoute ? NativeRequester : origin ?? "localhost",
                    (secure ? "https://" : "http://") + authority, headers, fileRoute ? grant : null, secure);
            else if (request.Method == "GET" && (fileRoute || request.Path.StartsWith(PollPrefix, StringComparison.Ordinal)))
            {
                deadline.Change((int)Lifetime.TotalMilliseconds + 15000, Timeout.Infinite);
                Poll(stream, request.Path, scope, headers, fileRoute ? grant : null);
            }
            else BridgeWire.Write(stream, 404, headers);
        }

        private void ListCards(Stream stream, string scope, Dictionary<string, string> headers, NativeGrant? grant)
        {
            bool available;
            lock (_gate)
            {
                available = !_stopped && !_discovering && (_offers.Count < 32 || _offers.ContainsKey(scope));
                if (available) { _discovering = true; _offers.Remove(scope); }
            }
            if (!available) { BridgeWire.Write(stream, 503, headers); return; }
            byte[] body;
            try
            {
                var source = Volatile.Read(ref host._source);
                var phone = source.Capture?.Invoke();
                IReadOnlyList<LegacyCertificate> discovered = source.Capture is null
                    ? host._cards() : phone is { IsCurrent: true }
                        ? [new LegacyCertificate("", [], phone.Certificate, null)] : [];
                if (discovered.Count > 128) throw new InvalidDataException();
                // An expired eID is still useful in Card details, but must not be offered to a site.
                var cards = discovered.Where(LegacySigningService.IsCurrentlyValid).ToArray();
                body = BridgePayload.ListCertificates(cards);
                lock (_gate)
                {
                    if (_stopped || !ReferenceEquals(source, Volatile.Read(ref host._source)))
                    {
                        Clear(body);
                        throw new InvalidDataException();
                    }
                    _offers[scope] = new Offer(cards, Stopwatch.StartNew(), source, phone, grant);
                }
            }
            catch (Exception) { BridgeWire.Write(stream, 503, headers); return; }
            finally { lock (_gate) _discovering = false; }
            try { BridgeWire.Write(stream, 200, headers, body); }
            finally { Clear(body); }
        }

        private void Submit(RequestFrame frame, string scope, string origin,
            string endpoint, Dictionary<string, string> headers, NativeGrant? grant, bool secure)
        {
            var stream = frame.Stream;
            var request = frame.Head;
            Offer? offer;
            lock (_gate)
            {
                if (_stopped || !_offers.TryGetValue(scope, out offer) || offer.Age.Elapsed >= Lifetime)
                    throw new InvalidDataException();
                if (grant != null)
                {
                    if (!ReferenceEquals(offer.Grant, grant)) throw new InvalidDataException();
                    if (request.BodyLength > NativeBridgeDocument.MaxBodyBytes) throw new BridgeSizeException();
                }
                if (_incoming + request.BodyLength > BridgeWire.MaxBodyBytes) throw new BridgeSizeException();
                _incoming += request.BodyLength;
            }
            BridgePayload? payload = null;
            NativeBridgeDocument? file = null;
            Job? job = null;
            try
            {
                // Framework clients may wait for 100 Continue. Never solicit bytes
                // until the caller, fixed length, offer and folder grant have passed.
                if (request.BodyLength > 0 && request.Headers.ContainsKey("Expect"))
                {
                    var ready = "HTTP/1.1 100 Continue\r\n\r\n"u8.ToArray();
                    stream.Write(ready, 0, ready.Length);
                    stream.Flush();
                }
                var bytes = new byte[request.BodyLength];
                try
                {
                    frame.ReadBody(bytes);
                    request.Headers.TryGetValue("Content-Type", out var contentType);
                    if (grant != null)
                    {
                        file = NativeBridgeDocument.Parse(bytes, contentType ?? "", request.Path == "/sign/pdf", grant.Selection.Path);
                        payload = file.Selector;
                    }
                    else payload = BridgePayload.Parse(bytes, contentType ?? "");
                }
                finally { Clear(bytes); }
                var mpassShape = secure && request.Path == "/sign/data" && !request.HasQuery && grant == null &&
                    offer.Phone == null && origin == "https://mpass.gov.md" && payload.CanonicalMpassJson &&
                    !payload.HasPinField && payload.Certificate is { Length: > 0 } &&
                    payload.WireContentType == "Text" && payload.WirePackaging == "Embedded" &&
                    payload.WireFormat == "XAdES-T" && payload.WireAlgorithm == "SHA-1";
                var card = payload.Select(offer.Cards, allowMpassSac: mpassShape);
                MpassSacRequest? mpass = null;
                var nativeMpass = false;
                if (mpassShape && card.Family == TokenFamily.IdPrime)
                {
                    mpass = new(origin, request.Path, payload.WireContentType, payload.WirePackaging,
                        payload.WireFormat, payload.WireAlgorithm, card.Reader, payload.Certificate!, payload.Data,
                        host._service.NativeTokensEnabled, host._service.SafeNetMpassEnabled);
                    if (!MpassSacOperation.Allows(mpass))
                        throw new InvalidDataException("Enable native USB support and the separate SafeNet MPass option for an md940 user-PIN certificate. No PIN attempt was made.");
                    // Driver-free by default. The installed client only when the host prefers it and it is there.
                    if (host._service.PrefersInstalledIDPrimeMPass && host._service.MpassProviderAvailable)
                    {
                        if (host.ApproveMpassSacCancellable == null || !host._service.MpassSacAvailable)
                            throw new InvalidDataException(MpassSacOperation.ModuleUnavailable);
                    }
                    else
                    {
                        nativeMpass = true;
                        mpass = null;
                    }
                }
                if (!LegacySigningService.IsCurrentlyValid(card) || !offer.CanSign(host)) throw new InvalidDataException();
                lock (_gate)
                {
                    if (_stopped || !_offers.TryGetValue(scope, out var current) || current != offer ||
                        !offer.StillSelected(host) || offer.Age.Elapsed >= Lifetime) throw new InvalidDataException();
                    if (grant != null && !ReferenceEquals(grant, Volatile.Read(ref host._native)))
                        throw new InvalidDataException();
                    var size = file is null ? payload.Data.Length : AppMcpFolder.InputLimit;
                    if (_jobs.Count < 8 && _jobs.Sum(item => (long)item.Size) + size <= BridgeWire.MaxBodyBytes)
                    {
                        job = new Job(scope, origin, card, payload, offer, file, mpass, nativeMpass, request.Batch);
                        _jobs.Add(job);
                        Monitor.PulseAll(_gate);
                    }
                }
            }
            finally
            {
                lock (_gate) _incoming -= request.BodyLength;
                if (job is null) Clear(payload?.Data);
            }
            if (job is null) { BridgeWire.Write(stream, 429, headers); return; }
            headers["Location"] = endpoint + job.PollPath;
            headers["sessionId"] = job.Id;
            BridgeWire.Write(stream, 201, headers);
        }

        private void Poll(Stream stream, string path, string scope, Dictionary<string, string> headers, NativeGrant? grant)
        {
            byte[]? result = null;
            int status;
            var media = "application/json";
            lock (_gate)
            {
                var job = _jobs.FirstOrDefault(item => item.Scope == scope && path == item.PollPath &&
                    (item.File is null || ReferenceEquals(item.Binding.Grant, grant)));
                if (job is null || job.Polling) status = 404;
                else
                {
                    job.Polling = true;
                    while (!job.Done && _jobs.Contains(job) && job.Age.Elapsed < Lifetime)
                        Monitor.Wait(_gate, 1000);
                    _jobs.Remove(job);
                    if (!job.Done || job.Age.Elapsed >= Lifetime)
                    {
                        Forget(job);
                        status = 408;
                    }
                    else
                    {
                        result = job.Output;
                        if (job.File?.XmlResponse == true) media = "application/xml";
                        status = result is null ? 400 : 200;
                        if (result is null) headers["error"] = "Signing declined or unavailable";
                    }
                }
            }
            try { BridgeWire.Write(stream, status, headers, result, signedFile: grant is null && result != null, media: media); }
            finally { Clear(result); }
        }

        private bool Active(Job job)
        {
            lock (_gate) return !_stopped && Valid && _jobs.Contains(job) && job.Age.Elapsed < Lifetime &&
                job.Binding.StillSelected(host) &&
                (job.File is null || ReferenceEquals(job.Binding.Grant, Volatile.Read(ref host._native)));
        }

        private byte[]? Execute(Job job, BridgePayload document)
        {
            if (job.File is not { } native)
            {
                // Fixed metadata for detached XAdES. No browser-controlled path is opened.
                var root = Path.DirectorySeparatorChar == '\\' ? @"C:\" : "/";
                return Sign(job, document, root + (document.Options.Format == LegacySignatureFormat.PadesT
                    ? "document.pdf" : "document.xml"), null);
            }

            // A separate per-run folder grant and prompt precede the very first file read.
            // The second prompt approves the bytes, digest, algorithm, requester and certificate.
            if (job.Binding.Grant is not { } grant || !grant.ApproveRead(native.InputPath) ||
                !Active(job) || !job.Binding.CanSign(host)) return null;
            using var folder = new AppMcpFolder(grant.Selection);
            if (folder.VerifiedPath() is null) return null;
            var snapshot = native.Read(folder);
            byte[]? signed = null;
            try
            {
                signed = Sign(job, document with { Data = snapshot }, native.InputPath, folder);
                if (signed is null || !Active(job) || folder.VerifiedPath() is null) return null;
                return native.Save(folder, signed, Guid.Parse(job.Id));
            }
            finally { Clear(snapshot); Clear(signed); }
        }

        private sealed record StampChoice(string Origin, string Certificate, LegacySigningOptions Options, DateTime Used);
        private readonly Dictionary<string, StampChoice> _stamps = new(); // the worker's own; ends with this server

        // One decision per site, certificate and batch, the decision to sign without a stamp included. The editor comes
        // back when a later document lacks a chosen page.
        private LegacySigningOptions? Stamped(Job job, BridgePayload document, CancellationToken token)
        {
            if (host.PlaceStamp is not { } place) return document.Options;
            if (host.StampsWanted?.Invoke() != true) { _stamps.Remove(job.Batch); return document.Options; }
            var now = DateTime.UtcNow;
            foreach (var old in _stamps.Where(item => now - item.Value.Used > TimeSpan.FromMinutes(5)).Select(item => item.Key).ToArray())
                _stamps.Remove(old);
            var kept = _stamps.TryGetValue(job.Batch, out var known) && known.Origin == job.Origin &&
                known.Certificate == job.Selected.Sha256 ? known : null;
            var reused = kept?.Options.Stamp?.ReusedFor(document.Data);
            if (kept != null && (kept.Options.Stamp is null || reused != null))
            {
                _stamps[job.Batch] = kept with { Used = now };
                return kept.Options with { Stamp = reused?.BoundTo(document.Data) };
            }
            if (place(document.Data, job.Origin, document.Options, token) is not { Format: LegacySignatureFormat.PadesT } chosen) return null;
            _stamps[job.Batch] = new(job.Origin, job.Selected.Sha256, chosen, DateTime.UtcNow);
            return chosen;
        }

        private byte[]? Sign(Job job, BridgePayload document, string path, AppMcpFolder? folder)
        {
            var label = document.Options.Format switch
            {
                LegacySignatureFormat.PadesT => "PAdES-T",
                LegacySignatureFormat.XadesBes => "XAdES-BES",
                LegacySignatureFormat.XadesT => "XAdES-T",
                LegacySignatureFormat.XadesC => "XAdES-C",
                _ => throw new InvalidDataException()
            };
            if (document.XadesAlgorithm == "SHA-1") label += " (SHA-1)";
            using var sha = System.Security.Cryptography.SHA256.Create();
            var description = $"{label} · {document.Data.Length} B · SHA-256 " + Hex.Encode(sha.ComputeHash(document.Data));
            if (job.File != null) description = path + Environment.NewLine + description;
            bool Current() => Active(job) && (folder is null || folder.VerifiedPath() != null) &&
                LegacySigningService.IsCurrentlyValid(job.Selected);
            if (!Current()) return null;
            using var cancellation = CancellationTokenSource.CreateLinkedTokenSource(
                _shutdown.Token, job.Binding.Source.Changed.Token,
                job.File is null ? CancellationToken.None : job.Binding.Grant!.Revoked.Token);
            var remaining = Lifetime - job.Age.Elapsed;
            if (remaining <= TimeSpan.Zero) return null;
            cancellation.CancelAfter(remaining);
            if (document.Options.Format == LegacySignatureFormat.PadesT && job.MpassSac is null && !job.NativeMpass)
            {
                if (Stamped(job, document, cancellation.Token) is not { } options ||
                    cancellation.IsCancellationRequested || !Current()) return null;
                document = document with { Options = options };
            }
            if (job.MpassSac is { } mpass)
            {
                if (host.ApproveMpassSacCancellable is not { } approve) return null;
                return host._service.SignMpassSac(mpass, job.Selected, certificate =>
                {
                    if (!Current() || cancellation.IsCancellationRequested || !LegacySigningService.IsCurrentlyValid(certificate)) return null;
                    var pin = approve(certificate, job.Origin, description,
                        document.Options with { UsesMpassSac = true }, cancellation.Token);
                    return !cancellation.IsCancellationRequested && Current() ? pin : null;
                }, cancellation.Token);
            }
            if (job.Binding.Phone is { } phone)
            {
                var approveCancellable = host.ApprovePhoneCancellable;
                var approvePhone = host.ApprovePhone;
                if (!job.Selected.MatchesDer(phone.Certificate) || !job.Binding.CanSign(host) ||
                    !Current() || (approveCancellable is null && approvePhone is null)) return null;
                var activity = host.PhoneRequestActivity;
                void Notify(bool active)
                {
                    try { activity?.Invoke(active); }
                    catch (Exception) { } // Window lifetime notifications never decide consent.
                }
                try
                {
                    Notify(true);
                    if (!Current() || !job.Binding.CanSign(host) || cancellation.IsCancellationRequested) return null;
                    var approved = approveCancellable != null
                        ? approveCancellable(phone.Details, job.Origin, description, document.Options, cancellation.Token)
                        : approvePhone!(phone.Details, job.Origin, description, document.Options);
                    if (!approved || cancellation.IsCancellationRequested ||
                        !job.Binding.CanSign(host) || !Current()) return null;
                    return phone.SignSnapshot(host._service, path, document.Data, document.Options,
                        job.Origin, job.Id, cancellation: cancellation.Token, xadesAlgorithm: document.XadesAlgorithm);
                }
                finally { Notify(false); }
            }
            string? Approve(LegacyCertificate certificate)
            {
                if (!Current() || !LegacySigningService.IsCurrentlyValid(certificate)) return null;
                var pin = host.ApproveCancellable is { } approve
                    ? approve(certificate, job.Origin, description, document.Options, cancellation.Token)
                    : host._approve(certificate, job.Origin, description, document.Options);
                return !cancellation.IsCancellationRequested && Current() ? pin : null;
            }
            if (job.NativeMpass) return host._service.SignNativeMpass(document.Data, job.Selected, Approve, cancellation.Token);
            return host._service.SignSnapshot(path, document.Data, job.Selected, Approve, document.Options, xadesAlgorithm: document.XadesAlgorithm, cancellation: cancellation.Token);
        }

        private void ProcessJobs()
        {
            while (true)
            {
                Job? job;
                lock (_gate)
                {
                    while (!_stopped && !_jobs.Any(item => !item.Started)) Monitor.Wait(_gate);
                    if (_stopped) return;
                    job = _jobs.First(item => !item.Started);
                    job.Started = true;
                }
                var document = job.Input!;
                byte[]? result = null;
                Action? release = null;
                try
                {
                    if (!Active(job) || !LegacySigningService.IsCurrentlyValid(job.Selected) || !job.Binding.CanSign(host))
                        continue;
                    if (host.TryBeginRequest is { } begin)
                    {
                        var end = host.EndRequest;
                        if (!begin()) continue;
                        release = end;
                        // The UI may have been busy while the worker waited for its dispatcher.
                        if (!Active(job) || !LegacySigningService.IsCurrentlyValid(job.Selected) ||
                            !job.Binding.CanSign(host)) continue;
                    }
                    result = Execute(job, document);
                }
                catch (Exception) { } // Return only the fixed error above. Never expose a PIN, file or card error.
                finally
                {
                    Clear(document.Data);
                    lock (_gate)
                    {
                        job.Input = null;
                        if (Active(job)) job.Output = result;
                        else Clear(result);
                        job.Done = true;
                        Monitor.PulseAll(_gate);
                    }
                    // Releasing the UI can disconnect a hidden phone and change the
                    // selected source. Publish the one-shot result before that happens.
                    try { release?.Invoke(); }
                    catch (Exception) { } // A closing window cannot strand the worker or repeat the signature.
                }
            }
        }
    }
}
