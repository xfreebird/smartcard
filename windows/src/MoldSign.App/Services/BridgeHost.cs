using System.Collections.Concurrent;
using System.Formats.Asn1;
using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using System.Threading.Channels;
using System.Xml;
using System.Xml.Linq;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Hosting;
using MoldSign.Core;

namespace MoldSign.App.Services;

/// <param name="Remote">The card that signed is at another device (a paired phone): nothing was asked on this
/// computer, and a failure says nothing about a PIN saved here.</param>
public sealed record BridgeOutcome(string Origin, string Format, CardEntry Card, Exception? Error, bool Remote = false);

/// <summary>Loopback MoldSign bridge: HTTPS, consent, queued signing and origin-bound PIN sessions.</summary>
public sealed class BridgeHost(
    BridgeOriginPolicy policy,
    Func<string> tlsPfxPath,
    Func<IReadOnlyList<CardEntry>> cards,
    SigningService signing,
    ConsentProvider consent,
    int httpPort = BridgeProtocol.HttpPort,
    int httpsPort = BridgeProtocol.HttpsPort,
    bool allowsLegacyDesktopClient = false,
    IBridgeFileSigner? fileSigner = null) : IAsyncDisposable
{
    private sealed record Result(string? Base64, string? Error, string? Payload = null, string ContentType = "application/json");
    private sealed record Document(byte[] Bytes, string ContentType, string Format, string Packaging,
        string Algorithm, CertificateSelection Certificate, BridgeFileSigningRequest? FileRequest = null, bool HasPinField = false,
        bool ExplicitMpassWire = false)
    {
        public bool IsPdf => ContentType.Equals("Pdf", StringComparison.OrdinalIgnoreCase) ||
                             ContentType.Equals("application/pdf", StringComparison.OrdinalIgnoreCase);
    }
    private sealed record Job(string Id, string Origin, Document Document, CardEntry Card, string? Batch,
        BridgeRemoteCard? Remote = null, MpassSacRequest? MpassSac = null, bool NativeMpass = false);
    /// <summary>A portal batch signed by a remote card: the session that started it, for which origin and card.</summary>
    private sealed record RemoteBatch(string Origin, string Certificate, DateTimeOffset LastUse);
    private sealed record PinSession(string Origin, string Certificate, ConsentResult Consent, DateTimeOffset LastUse);
    private sealed class Session(string origin, bool fileRequest = false)
    {
        public string Origin { get; } = origin;
        public bool FileRequest { get; } = fileRequest;
        public DateTimeOffset Created { get; } = DateTimeOffset.UtcNow;
        public TaskCompletionSource<Result> Completion { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private readonly IBridgeFileSigner _fileSigner = fileSigner ?? new BridgeFileSigner(signing);
    private readonly ConcurrentDictionary<string, Session> _sessions = new();
    private readonly ConcurrentDictionary<string, PinSession> _pins = new();
    private readonly ConcurrentDictionary<string, RemoteBatch> _remoteBatches = new();
    private readonly SemaphoreSlim _lifecycle = new(1);
    private WebApplication? _app;
    private Channel<Job>? _jobs;
    private CancellationTokenSource? _shutdown;
    private Task? _worker;
    public Func<ConsentRequest, CancellationToken, ConsentResult>? AuthorizeCancellable { get; set; }
    private X509Certificate2Collection? _identity;

    /// <summary>
    /// The owner signs with a card at another device (a paired phone, PS-08). Null result: the readers sign. Throws
    /// while that device is chosen but cannot be asked: pages then see no card and a request is told why. While it
    /// is chosen it is the only card: no reader's card is listed or asked in its place.
    /// </summary>
    public Func<BridgeRemoteCard?>? RemoteCard { get; set; }
    /// <summary>What a page is told when <see cref="RemoteCard"/> or its signature fails.</summary>
    public Func<Exception, string>? RemoteErrorMessage { get; set; }

    public Func<bool>? PreviewPdfEnabled { get; set; }
    public Func<byte[], CardEntry, string, CancellationToken, Task<PdfStampPlacement?>>? PreviewPdf { get; set; }
    private sealed record StampSession(string Origin, string Certificate, PdfStampPlacement? Placement, DateTimeOffset Created);
    private readonly ConcurrentDictionary<string, StampSession> _stamps = new();
    private async Task<PdfStampPlacement?> StampAsync(Job job, byte[] data, CancellationToken token)
    {
        if (PreviewPdf is not { } preview) return null;
        if (!(PreviewPdfEnabled?.Invoke() ?? true)) { _stamps.TryRemove(job.Batch ?? job.Id, out _); return null; }
        foreach (var key in _stamps.Where(e => DateTimeOffset.UtcNow - e.Value.Created > TimeSpan.FromMinutes(5)).Select(e => e.Key).ToArray()) _stamps.TryRemove(key, out _);
        var batch = job.Batch ?? job.Id;
        PdfStampPlacement? placement;
        // What the person chose is kept as it was given. Each document gets a copy that fits its pages (all pages),
        // or the editor again when it lacks a chosen page.
        var kept = _stamps.TryGetValue(batch, out var cached) && cached.Origin == job.Origin && cached.Certificate == job.Card.Certificate.Sha1 ? cached : null;
        var reused = kept?.Placement?.ReusedFor(data);
        if (kept is not null && (kept.Placement is null || reused is not null))
        {
            placement = reused; _stamps[batch] = kept with { Created = DateTimeOffset.UtcNow };
        }
        else
        {
            placement = await preview(data, job.Card, job.Origin, token);
            _stamps[batch] = new StampSession(job.Origin, job.Card.Certificate.Sha1, placement, DateTimeOffset.UtcNow);
        }
        return placement is null ? null : placement with { DocumentSHA256 = Convert.ToHexString(SHA256.HashData(data)) };
    }

    public event EventHandler<BridgeOutcome>? Completed;
    public event EventHandler? SigningStarted;
    public bool AllowsLegacyDesktopClient { get; set; } = allowsLegacyDesktopClient;
    public bool IsRunning => _app is not null;
    public bool HasTls => _identity is not null && IsRunning;

    public async Task StartAsync(CancellationToken cancellationToken = default)
    {
        await _lifecycle.WaitAsync(cancellationToken);
        try
        {
            if (_app is not null) return;
            var identity = BridgeTls.Load(tlsPfxPath());
            WebApplication? app = null;
            try
            {
                var builder = WebApplication.CreateSlimBuilder(new WebApplicationOptions { Args = [] });
                builder.Logging.ClearProviders();
                builder.WebHost.ConfigureKestrel(kestrel =>
                {
                    kestrel.AddServerHeader = false;
                    kestrel.Limits.MaxRequestBodySize = BridgeProtocol.MaxRequestBodyBytes;
                    kestrel.Listen(IPAddress.Loopback, httpPort);
                    kestrel.Listen(IPAddress.Loopback, httpsPort, listen => listen.UseHttps(options =>
                    {
                        options.ServerCertificate = identity.First(c => c.HasPrivateKey);
                        options.ServerCertificateChain = new X509Certificate2Collection(
                            identity.Where(c => !c.HasPrivateKey).ToArray());
                    }));
                });
                app = builder.Build();
                app.Use(OriginGateAsync);
                app.MapGet("/certificates", CertificatesAsync);
                app.MapPost("/sign/data", CreateAsync);
                app.MapGet("/sign/data/PKCS11/{id}/Any", PollAsync);
                app.MapGet("/hello", (HttpContext context) => NativeControlResult(context, hello: true));
                // The wallet is continuously refreshed by the host's reader monitor.
                app.MapPost("/certificates/refresh", (HttpContext context) => NativeControlResult(context, hello: false));
                app.MapPost("/sign/pdf", CreateFileAsync);
                app.MapPost("/sign/file", CreateFileAsync);
                app.MapGet("/sign/pdf/PKCS11/{id}", PollAsync);
                app.MapGet("/sign/file/PKCS11/{id}", PollAsync);
                // Verification needs a consent-only dialog: never ask for a card PIN just to verify.
                foreach (var path in new[] { "/sign/file/verify", "/verify/pdf", "/sign/pdf/verify" })
                    app.MapPost(path, () => Results.StatusCode(StatusCodes.Status501NotImplemented));
                var jobs = Channel.CreateBounded<Job>(new BoundedChannelOptions(32)
                {
                    SingleReader = true,
                    FullMode = BoundedChannelFullMode.Wait,
                });
                await app.StartAsync(cancellationToken);
                _identity = identity;
                _shutdown = new CancellationTokenSource();
                var token = _shutdown.Token;
                _jobs = jobs;
                _app = app;
                _worker = Task.Run(() => ProcessJobsAsync(jobs.Reader, token), CancellationToken.None);
            }
            catch
            {
                if (app is not null) await app.DisposeAsync();
                foreach (var certificate in identity) certificate.Dispose();
                throw;
            }
        }
        finally { _lifecycle.Release(); }
    }

    public async Task StopAsync()
    {
        await _lifecycle.WaitAsync(CancellationToken.None);
        try
        {
            if (_app is not { } app) return;
            _app = null;
            if (_shutdown is not null) await _shutdown.CancelAsync();
            _jobs?.Writer.TryComplete();
            _jobs = null;
            foreach (var session in _sessions.Values)
                session.Completion.TrySetResult(new Result(null, "Browser connection stopped"));
            _sessions.Clear();
            _pins.Clear();
            _stamps.Clear();
            try { await app.StopAsync(TimeSpan.FromSeconds(5)); }
            finally
            {
                await app.DisposeAsync();
                if (_worker is not null) await _worker;
                _worker = null;
                if (_identity is { } identity)
                    foreach (var certificate in identity) certificate.Dispose();
                _identity = null;
                _shutdown?.Dispose();
                _shutdown = null;
            }
        }
        finally { _lifecycle.Release(); }
    }

    public ValueTask DisposeAsync() => new(StopAsync());

    private Task CertificatesAsync(HttpContext context) => context.Response.WriteAsJsonAsync(
        new CertificateListResponse(OfferedCards().Select(CertificateModelFor).ToArray()), context.RequestAborted);

    /// <summary>A remote card has no reader on this computer.</summary>
    private static CardEntry RemoteEntry(BridgeRemoteCard remote) => new("", remote.Certificate);

    private bool Enabled(CertificateSummary certificate) => !certificate.IsUsbToken ||
        (certificate.UsesInstalledClient
            ? signing.ExperimentalTokens && (!certificate.IsSafeNetClient || signing.SafeNetClientEnabled) &&
                (!certificate.IsCryptoMateClient || signing.CryptoMateClientEnabled)
            : signing.NativeTokensEnabled);

    /// <summary>
    /// The bridge speaks the protocol of the Moldovan portals. A Romanian identity card is never listed to a page
    /// and never signs for one, whoever hands it to this host; the Moldovan cards beside it are served as before.
    /// </summary>
    private static bool IsListed(CardEntry card) => !card.Certificate.IsRomanianCEI;

    private IReadOnlyList<CardEntry> OfferedCards()
    {
        try
        {
            return RemoteCard?.Invoke() is { } remote ? new[] { RemoteEntry(remote) }.Where(IsListed).ToArray()
                : cards().Where(c => IsListed(c) && Enabled(c.Certificate)).ToArray();
        }
        // The phone is chosen but cannot be asked now: no card, and no reader's card in its place.
        catch (Exception) { return []; }
    }

    private static CertificateModel CertificateModelFor(CardEntry entry, int index)
    {
        using var certificate = X509CertificateLoader.LoadCertificate(entry.Certificate.Der);
        return new CertificateModel
        {
            CertificateId = entry.Certificate.Sha1.ToLowerInvariant(),
            Label = entry.Certificate.SigningLabel,
            ProviderId = $"PKCS11-{index}",
            Policy = "1.2.498.3.32.1.1",
            CertificateName = $"{entry.Certificate.SigningLabel} ({entry.Certificate.Organization ?? "null"}) (1.2.498.3.32.1.1)",
            SubjectDN = BrowserDN(certificate.SubjectName),
            IssuerDN = BrowserDN(certificate.IssuerName),
            Authority = false,
            Trusted = true,
            PrivateKeyPresent = true,
            CertificateBase64 = Convert.ToBase64String(entry.Certificate.Der),
        };
    }

    private static string BrowserDN(X500DistinguishedName name)
    {
        var sequence = new AsnReader(name.RawData, AsnEncodingRules.DER).ReadSequence();
        var attributes = new List<string>();
        while (sequence.HasData)
        {
            var set = sequence.ReadSetOf();
            while (set.HasData)
            {
                var attribute = set.ReadSequence();
                var oid = attribute.ReadObjectIdentifier();
                var key = oid switch
                {
                    "2.5.4.3" => "CN", "2.5.4.4" => "SN", "2.5.4.42" => "GN",
                    "2.5.4.6" => "C", "2.5.4.7" => "L", "2.5.4.8" => "ST",
                    "2.5.4.10" => "O", "2.5.4.11" => "OU", "2.5.4.5" => "SERIALNUMBER",
                    _ => oid,
                };
                var value = attribute.ReadCharacterString((UniversalTagNumber)attribute.PeekTag().TagValue);
                attributes.Add($"{key}={value}");
            }
        }
        // The portal splits on ',' and '=' without trimming keys; .NET's ", CN=" loses the holder.
        attributes.Reverse();
        return string.Join(",", attributes);
    }

    private IResult NativeControlResult(HttpContext context, bool hello)
    {
        if (!AllowsLegacyDesktopClient || !IsNativeRequest(context.Request)) return Results.StatusCode(StatusCodes.Status403Forbidden);
        return hello ? Results.Text("Hello world") : Results.Ok();
    }

    private Task CreateFileAsync(HttpContext context)
    {
        // File paths are never accepted from a browser, even an allowed government origin.
        if (!AllowsLegacyDesktopClient || !IsNativeRequest(context.Request))
        {
            context.Response.StatusCode = StatusCodes.Status403Forbidden;
            return Task.CompletedTask;
        }
        return CreateAsync(context);
    }

    private static bool IsNativeRequest(HttpRequest request) =>
        !request.Headers.ContainsKey("Origin") &&
        !request.Headers.Keys.Any(key => key.StartsWith("Sec-Fetch-", StringComparison.OrdinalIgnoreCase));

    private static bool IsLegacyRoute(HttpRequest request)
    {
        var path = request.Path.Value ?? "";
        if (HttpMethods.IsGet(request.Method))
        {
            if (path is "/hello" or "/certificates" or "/certificates/") return true;
            var segments = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
            return segments.Length == 4 && segments[0] == "sign" && (segments[1] is "pdf" or "file") &&
                segments[2] == "PKCS11" && Guid.TryParseExact(segments[3], "D", out _);
        }
        return HttpMethods.IsPost(request.Method) && (path is "/certificates/refresh" or "/sign/pdf" or "/sign/file");
    }

    // A legacy certificateId is a SHA-1 identifier. It can confirm an exact selection but must
    // never select a token container on its own or silently fall back to a renewed credential.
    private sealed record CertificateSelection(string? Base64, string? Id)
    {
        public static CertificateSelection Read(JsonElement root)
        {
            // Both flat desktop fields and the portal's nested certificate object are in use.
            var fields = root.EnumerateObject().ToList();
            foreach (var property in root.EnumerateObject())
                if (property.Name.Equals("certificate", StringComparison.OrdinalIgnoreCase) &&
                    property.Value.ValueKind != JsonValueKind.Null)
                    fields.AddRange(property.Value.EnumerateObject());
            string? Field(string name) => Unique(fields.Where(p => p.Name.Equals(name, StringComparison.OrdinalIgnoreCase))
                .Select(p => p.Value.GetString()));
            return new(Field("certificateBase64"), Field("certificateId"));
        }

        public static CertificateSelection Read(XDocument xml)
        {
            string? Field(string name) => Unique(xml.Descendants()
                .Where(e => e.Name.LocalName.Equals(name, StringComparison.OrdinalIgnoreCase))
                .Select(e => e.HasElements ? throw new InvalidDataException("Invalid certificate selector") : e.Value));
            return new(Field("certificateBase64"), Field("certificateId"));
        }

        private static string? Unique(IEnumerable<string?> values)
        {
            var distinct = values.Distinct().Take(2).ToArray();
            if (distinct.Length > 1) throw new InvalidDataException("Conflicting certificate selectors");
            return distinct.FirstOrDefault();
        }

        public CardEntry Resolve(IReadOnlyList<CardEntry> available)
        {
            if (!string.IsNullOrEmpty(Base64))
            {
                var selected = Convert.FromBase64String(Base64);
                available = available.Where(c => c.Certificate.Der.AsSpan().SequenceEqual(selected)).ToArray();
            }
            if (available.Count != 1) throw new InvalidDataException("Select an available signing certificate");
            var card = available[0];
            if (Id is not null && card.Certificate.IsUsbToken && string.IsNullOrWhiteSpace(Base64))
                throw new InvalidDataException("A token certificate ID requires its exact certificate");
            if (Id is not null && (card.Certificate.IsUsbToken || Id.Length > 0) &&
                !card.Certificate.Sha1.Equals(Id, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("The certificate ID does not match the signing certificate");
            return card;
        }
    }

    private static async Task<Document> ParseFileAsync(HttpContext context)
    {
        var xmlResponse = context.Request.ContentType?.Contains("xml", StringComparison.OrdinalIgnoreCase) == true;
        Dictionary<string, string?> fields;
        CertificateSelection certificate;
        List<string> files;
        if (xmlResponse)
        {
            using var reader = XmlReader.Create(context.Request.Body, new XmlReaderSettings
            {
                Async = true, DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null,
                MaxCharactersInDocument = BridgeProtocol.MaxRequestBodyBytes,
            });
            var xml = await XDocument.LoadAsync(reader, LoadOptions.None, context.RequestAborted);
            certificate = CertificateSelection.Read(xml);
            fields = xml.Descendants().Where(e => !e.HasElements).GroupBy(e => e.Name.LocalName)
                .ToDictionary(g => g.Key, g => (string?)g.First().Value);
            files = xml.Descendants().Where(e => e.Name.LocalName == "filesToSign" && !e.HasElements).Select(e => e.Value).ToList();
        }
        else
        {
            using var json = await JsonDocument.ParseAsync(context.Request.Body,
                new JsonDocumentOptions { MaxDepth = 16 }, context.RequestAborted);
            fields = json.RootElement.EnumerateObject().Where(p => p.Value.ValueKind is JsonValueKind.String or JsonValueKind.Null)
                .ToDictionary(p => p.Name, p => p.Value.GetString());
            certificate = CertificateSelection.Read(json.RootElement);
            files = json.RootElement.TryGetProperty("filesToSign", out var list) && list.ValueKind == JsonValueKind.Array
                ? list.EnumerateArray().Select(e => e.GetString() ?? "").ToList() : [];
            if (fields.TryGetValue("signatureFile", out var signature) && !string.IsNullOrEmpty(signature))
                throw new InvalidDataException("Adding a signature to an existing XML signature is not supported");
        }
        string? Field(string name) => fields.GetValueOrDefault(name);
        var pdf = context.Request.Path == "/sign/pdf";
        if (pdf) files = [Field("originalFile") ?? ""];
        if (files.Count is 0 or > 64 || files.Any(string.IsNullOrWhiteSpace)) throw new InvalidDataException("Missing input files");
        var destination = pdf ? Field("signedFile") : Field("destinationFile");
        if (string.IsNullOrWhiteSpace(destination)) destination = pdf
            ? Path.Combine(Path.GetDirectoryName(files[0]) ?? "", Path.GetFileNameWithoutExtension(files[0]) + "-signed.pdf")
            : files[0] + ".xades";
        foreach (var path in files.Append(destination))
            if (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\", StringComparison.Ordinal) || path.StartsWith("//", StringComparison.Ordinal))
                throw new InvalidDataException("Only absolute local file paths are supported");
        if (files.Contains(destination, StringComparer.OrdinalIgnoreCase)) throw new InvalidDataException("The output must differ from the input");
        var format = pdf ? "PAdES-T" : Field("signFormat") ?? "XAdES-T";
        if (format is not ("PAdES-T" or "XAdES-BES" or "XAdES-T" or "XAdES-C")) throw new InvalidDataException("Unsupported signature format");
        var algorithm = Field("signAlgorithm") ?? Field("algorithm") ?? "SHA-256";
        if (algorithm is not ("SHA-1" or "SHA-256")) throw new InvalidDataException("Unsupported digest algorithm");
        var packaging = string.Equals(Field("type"), "Embedded", StringComparison.OrdinalIgnoreCase) ? XadesPackaging.Enveloping : XadesPackaging.Detached;
        var fileRequest = new BridgeFileSigningRequest(files, destination, format, packaging, algorithm, certificate.Base64, pdf, xmlResponse);
        return new Document([], pdf ? "Pdf" : "Xml", format, "", algorithm, certificate, fileRequest);
    }

    private async Task CreateAsync(HttpContext context)
    {
        Prune();
        try
        {
            var document = context.Request.Path == "/sign/data" ? await ParseAsync(context) : await ParseFileAsync(context);
            BridgeRemoteCard? remote;
            try { remote = RemoteCard?.Invoke(); }
            catch (Exception error) { throw new InvalidDataException(RemoteErrorMessage?.Invoke(error) ?? error.Message, error); }
            IReadOnlyList<CardEntry> available = remote is null ? cards() : [RemoteEntry(remote)];
            // A request that names a Romanian card finds no certificate and ends here, before consent and a PIN.
            var card = document.Certificate.Resolve(available.Where(IsListed).ToArray());
            if (!Enabled(card.Certificate)) throw new InvalidDataException("USB token support is disabled.");
            var origin = context.Request.Headers.Origin.ToString();
            MpassSacRequest? mpass = new(origin, context.Request.Path.Value ?? "", document.ContentType,
                document.Packaging, document.Format, document.Algorithm, card.Reader,
                document.Certificate.Base64 is { Length: > 0 } der ? Convert.FromBase64String(der) : [], document.Bytes,
                signing.NativeTokensEnabled, signing.SafeNetMpassEnabled, document.HasPinField, remote is not null,
                document.FileRequest is not null,
                context.Request.Query.ContainsKey("use_pin_session") || context.Request.Query.ContainsKey("keep_pin_session"),
                context.Request.IsHttps, document.ExplicitMpassWire);
            var mpassShape = MpassSacOperation.Allows(mpass with { NativeEnabled = true, ExplicitOptIn = true });
            var nativeMpass = false;
            if (card.Certificate.IsIDPrime && mpassShape && !card.Certificate.UsesSignaturePin)
            {
                // The gated MPass login: native md940 SHA-1 by default, the installed SAC client only
                // when the host explicitly prefers it and a provider exists. Gate off refuses before consent.
                if (!MpassSacOperation.Allows(mpass) || AuthorizeCancellable is null)
                    throw new InvalidDataException("Enable native USB support and the separate SafeNet MPass option for an md940 user-PIN certificate. No PIN attempt was made.");
                if (signing.PrefersInstalledIDPrimeMPass && signing.MpassProviderAvailable)
                {
                    if (!signing.MpassSacAvailable) throw new InvalidDataException(MpassSacOperation.ModuleUnavailable);
                }
                else
                {
                    // Driver-free native md940 SHA-1, scoped to the exact gated MPass login.
                    nativeMpass = true;
                    mpass = null;
                }
            }
            else mpass = null;
            // A portal algorithm applies only to XAdES. PAdES always uses SHA-256.
            if (mpass is null && !nativeMpass && (card.Certificate.IsIDPrime || card.Certificate.UsesInstalledClient) && !document.IsPdf &&
                !document.Algorithm.Equals("SHA-256", StringComparison.OrdinalIgnoreCase) &&
                !document.Algorithm.Equals("SHA256", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("This token requires SHA-256.");
            if ((card.Certificate.UsesSignaturePin || card.Certificate.UsesInstalledClient) &&
                document.FileRequest is { Files.Count: > 1 })
                throw new InvalidDataException("This token requires a fresh PIN for each document.");
            if (_sessions.Count >= 128) { context.Response.StatusCode = 429; return; }
            var id = Guid.NewGuid().ToString();
            var session = new Session(origin, document.FileRequest is not null);
            _sessions[id] = session;
            var batch = context.Request.Query["use_pin_session"].FirstOrDefault();
            if (_jobs is null || !_jobs.Writer.TryWrite(new Job(id, origin, document, card, batch, remote, mpass, nativeMpass)))
            {
                _sessions.TryRemove(id, out _);
                context.Response.StatusCode = 503;
                return;
            }
            context.Response.StatusCode = StatusCodes.Status201Created;
            var pollPath = document.FileRequest is null ? $"/sign/data/PKCS11/{id}/Any" : $"{context.Request.Path}/PKCS11/{id}";
            // Never reflect a caller-controlled Host header into an actionable result URL.
            var resultHost = context.Request.IsHttps ? "localhost.cts.md" : "127.0.0.1";
            context.Response.Headers.Location = $"{context.Request.Scheme}://{resultHost}:{context.Connection.LocalPort}{pollPath}";
            context.Response.Headers["sessionId"] = id;
        }
        catch (Exception error) when (error is JsonException or XmlException or FormatException or InvalidDataException or InvalidOperationException or ArgumentException)
        {
            context.Response.StatusCode = StatusCodes.Status400BadRequest;
            context.Response.Headers["error"] = SafeHeader(error.Message);
        }
    }

    private async Task PollAsync(HttpContext context, string id)
    {
        var origin = context.Request.Headers.Origin.ToString();
        if (!_sessions.TryGetValue(id, out var session) || session.Origin != origin)
        {
            context.Response.StatusCode = 404;
            return;
        }
        if (session.FileRequest && (!AllowsLegacyDesktopClient || !IsNativeRequest(context.Request)))
        {
            context.Response.StatusCode = StatusCodes.Status403Forbidden;
            return;
        }
        try
        {
            var result = await session.Completion.Task.WaitAsync(TimeSpan.FromMinutes(10), context.RequestAborted);
            if (result.Error is { } error)
            {
                context.Response.StatusCode = StatusCodes.Status400BadRequest;
                context.Response.Headers["error"] = SafeHeader(error);
            }
            else if (result.Payload is { } payload)
            {
                context.Response.ContentType = result.ContentType;
                await context.Response.WriteAsync(payload, context.RequestAborted);
            }
            else
            {
                await context.Response.WriteAsJsonAsync(new { base64File = result.Base64 }, context.RequestAborted);
            }
            _sessions.TryRemove(id, out _);
            if (context.Request.Query["keep_pin_session"] != "1") { _pins.TryRemove(id, out _); _remoteBatches.TryRemove(id, out _); }
        }
        catch (TimeoutException)
        {
            context.Response.StatusCode = 408;
            _sessions.TryRemove(id, out _);
            _pins.TryRemove(id, out _);
            _remoteBatches.TryRemove(id, out _);
        }
        catch (OperationCanceledException) when (context.RequestAborted.IsCancellationRequested) { }
    }

    private async Task ProcessJobsAsync(ChannelReader<Job> reader, CancellationToken token)
    {
        try
        {
            await foreach (var job in reader.ReadAllAsync(token))
            {
                if (!_sessions.TryGetValue(job.Id, out var session)) continue;
                Exception? failure = null;
                ConsentResult? accepted = null;
                try { SigningStarted?.Invoke(this, EventArgs.Empty); }
                catch (Exception) { }
                try
                {
                    token.ThrowIfCancellationRequested();
                    ConsentResult Authorize(ConsentRequest request)
                    {
                        token.ThrowIfCancellationRequested();
                        job.Card.Certificate.EnsureSameCard(request.Certificate);
                        if ((request.UsesMpassSac || request.UsesNativeMpass) && AuthorizeCancellable is null) return ConsentResult.Cancelled;
                        if (!Enabled(request.Certificate))
                            throw new CardException(CardErrorKind.UnsupportedToken, "USB token support is disabled.");
                        if (!request.Certificate.IsUsbToken && job.Batch is { } batch && _pins.TryGetValue(batch, out var stored) &&
                            stored.Origin == job.Origin &&
                            stored.Certificate.Equals(request.Certificate.Sha1, StringComparison.OrdinalIgnoreCase) &&
                            DateTimeOffset.UtcNow - stored.LastUse < TimeSpan.FromMinutes(5))
                        {
                            _pins[batch] = stored with { LastUse = DateTimeOffset.UtcNow };
                            accepted = stored.Consent;
                        }
                        else accepted = AuthorizeCancellable is { } authorize ? authorize(request, token) : consent(request);
                        token.ThrowIfCancellationRequested();
                        return accepted;
                    }
                    Result result;
                    if (job.Remote is { } remote)
                    {
                        // The card is at a paired phone: it approves (it is told the site), asks for the PIN and
                        // signs. Nothing is asked on this computer.
                        result = await SignRemotelyAsync(job, remote, token);
                    }
                    else if (job.Document.FileRequest is { } fileRequest)
                    {
                        // Consent happens before reading any requested path. Ignore a submitted PIN:
                        // a local client must not bypass the app's explicit authorization UI.
                        // A queued file request can outlive a token swap. Confirm the exact live identity
                        // before showing a PIN prompt, then check it again while signing the approved file.
                        var presented = job.Card.Certificate.IsUsbToken
                            ? signing.Certificate(job.Card.Reader, job.Card.Certificate.Sha256)
                            : job.Card.Certificate;
                        var decision = Authorize(new ConsentRequest
                        {
                            Requester = "MoldSign Desktop Suite",
                            Documents = fileRequest.Files.Append(fileRequest.Destination).ToArray(),
                            Format = fileRequest.Format,
                            Certificate = presented,
                            RemainingAttempts = presented.IsUsbToken
                                ? signing.TokenRemainingAttempts(job.Card.Reader, presented.UsesSignaturePin) : null,
                        });
                        if (decision.IsCancelled) throw new OperationCanceledException("Signing cancelled");
                        var used = 0;
                        ConsentResult Approved(ConsentRequest request)
                        {
                            job.Card.Certificate.EnsureSameCard(request.Certificate);
                            token.ThrowIfCancellationRequested();
                            if (!Enabled(request.Certificate) ||
                                request.Certificate.IsUsbToken && Interlocked.Exchange(ref used, 1) != 0)
                                return ConsentResult.Cancelled;
                            return decision;
                        }
                        if (fileRequest.Pdf && PreviewPdf is not null)
                            fileRequest = fileRequest with { Stamp = await StampAsync(job, await File.ReadAllBytesAsync(fileRequest.Files.Single(), token), token) };
                        var path = _fileSigner.Sign(fileRequest, job.Card, Approved);
                        var payload = fileRequest.Pdf ? JsonSerializer.Serialize(new { path }) :
                            JsonSerializer.Serialize(new { fileLocation = path, signatures = Array.Empty<object>() });
                        if (!fileRequest.Pdf && fileRequest.XmlResponse)
                            payload = new XElement("XadesSignatureModelContainer", new XElement("fileLocation", path), new XElement("signatures")).ToString(SaveOptions.DisableFormatting);
                        result = new Result(null, null, payload, fileRequest.XmlResponse && !fileRequest.Pdf ? "application/xml" : "application/json");
                    }
                    else
                    {
                        var placement = job.Document.IsPdf ? await StampAsync(job, job.Document.Bytes, token) : null;
                        result = new Result(Convert.ToBase64String(job.MpassSac is { } scope
                            ? signing.SignMpassSac(scope, Authorize, token) : Sign(job, Authorize, placement)), null);
                    }
                    if (!job.Card.Certificate.IsUsbToken && !token.IsCancellationRequested && accepted is { IsCancelled: false })
                        _pins[job.Id] = new PinSession(job.Origin, job.Card.Certificate.Sha1, accepted, DateTimeOffset.UtcNow);
                    session.Completion.TrySetResult(result);
                }
                catch (Exception error)
                {
                    failure = error;
                    if (job.Batch is { } batch) { _pins.TryRemove(batch, out _); _remoteBatches.TryRemove(batch, out _); }
                    _pins.TryRemove(job.Id, out _);
                    _remoteBatches.TryRemove(job.Id, out _);
                    session.Completion.TrySetResult(new Result(null,
                        job.Remote is null ? error.Message : RemoteErrorMessage?.Invoke(error) ?? error.Message));
                }
                try { Completed?.Invoke(this, new BridgeOutcome(job.Origin, job.Document.Format, job.Card, failure, job.Remote is not null)); }
                catch (Exception) { /* An observer must not terminate the signing queue. */ }
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
    }

    /// <summary>
    /// The batch a job belongs to on the other device: the one <c>use_pin_session</c> started, while it is still this
    /// origin's and this card's (the rule a reader's PIN is reused by); otherwise its own.
    /// </summary>
    private string RemoteBatchFor(Job job, BridgeRemoteCard remote)
    {
        var now = DateTimeOffset.UtcNow;
        foreach (var entry in _remoteBatches)
            if (now - entry.Value.LastUse >= TimeSpan.FromMinutes(5)) _remoteBatches.TryRemove(entry.Key, out _);
        var batch = job.Id;
        if (job.Batch is { } wanted && _remoteBatches.TryGetValue(wanted, out var started) && started.Origin == job.Origin &&
            started.Certificate.Equals(remote.Certificate.Sha1, StringComparison.OrdinalIgnoreCase))
        {
            _remoteBatches[wanted] = started with { LastUse = now };
            batch = wanted;
        }
        _remoteBatches[job.Id] = new RemoteBatch(job.Origin, remote.Certificate.Sha1, now);
        return batch;
    }

    private async Task<Result> SignRemotelyAsync(Job job, BridgeRemoteCard remote, CancellationToken token)
    {
        var certificate = remote.Certificate.Der;
        var batch = RemoteBatchFor(job, remote);
        byte[] Ask(byte[] digestInfo, string document)
        {
            token.ThrowIfCancellationRequested();
            return remote.Sign(digestInfo, new BridgeRemoteRequest(job.Origin, document, batch));
        }
        if (job.Document.FileRequest is { } fileRequest)
        {
            if (fileRequest.Pdf && PreviewPdf is not null)
                fileRequest = fileRequest with { Stamp = await StampAsync(job, await File.ReadAllBytesAsync(fileRequest.Files.Single(), token), token) };
            var name = Path.GetFileName(fileRequest.Files[0]);
            if (fileRequest.Files.Count > 1) name += $" (+{fileRequest.Files.Count - 1})";
            var path = _fileSigner.SignRemote(fileRequest, certificate, digestInfo => Ask(digestInfo, name));
            var payload = fileRequest.Pdf ? JsonSerializer.Serialize(new { path }) :
                JsonSerializer.Serialize(new { fileLocation = path, signatures = Array.Empty<object>() });
            if (!fileRequest.Pdf && fileRequest.XmlResponse)
                payload = new XElement("XadesSignatureModelContainer", new XElement("fileLocation", path), new XElement("signatures")).ToString(SaveOptions.DisableFormatting);
            return new Result(null, null, payload, fileRequest.XmlResponse && !fileRequest.Pdf ? "application/xml" : "application/json");
        }
        if (job.Document.IsPdf)
        {
            var placement = await StampAsync(job, job.Document.Bytes, token);
            return new Result(Convert.ToBase64String(signing.SignPdfRemote(job.Document.Bytes, certificate,
                digestInfo => Ask(digestInfo, "document.pdf"), placement)), null);
        }
        var format = job.Document.Format switch
        {
            "XAdES-BES" => XadesFormat.Bes,
            "XAdES-T" => XadesFormat.T,
            "XAdES-C" => XadesFormat.C,
            _ => throw new InvalidDataException("Unsupported signature format"),
        };
        var packaging = job.Document.Packaging.Equals("Embedded", StringComparison.OrdinalIgnoreCase)
            ? XadesPackaging.Enveloping : XadesPackaging.Detached;
        var dir = Directory.CreateTempSubdirectory("MoldSign-");
        try
        {
            var input = Path.Combine(dir.FullName, "document.xml");
            await File.WriteAllBytesAsync(input, job.Document.Bytes, token);
            // Unnamed content: the format stands for the document on the phone's approval.
            return new Result(Convert.ToBase64String(signing.SignXadesRemote([input], format, packaging, certificate,
                digestInfo => Ask(digestInfo, job.Document.Format), job.Document.Algorithm)), null);
        }
        finally { dir.Delete(recursive: true); }
    }

    private byte[] Sign(Job job, ConsentProvider authorize, PdfStampPlacement? placement = null)
    {
        var dir = Directory.CreateTempSubdirectory("MoldSign-");
        try
        {
            var pdf = job.Document.IsPdf;
            var input = Path.Combine(dir.FullName, pdf ? "document.pdf" : "document.xml");
            var output = Path.Combine(dir.FullName, pdf ? "signed.pdf" : "signed.xml");
            File.WriteAllBytes(input, job.Document.Bytes);
            var requester = Uri.TryCreate(job.Origin, UriKind.Absolute, out var uri) ? uri.Host : "localhost";
            if (pdf)
                signing.SignPdf(input, output, authorize, requester, job.Card.Reader, job.Card.Certificate.Sha1, placement,
                    expectedCertificateSha256: job.Card.Certificate.Sha256);
            else
            {
                var format = job.Document.Format switch
                {
                    "XAdES-BES" => XadesFormat.Bes,
                    "XAdES-T" => XadesFormat.T,
                    "XAdES-C" => XadesFormat.C,
                    _ => throw new InvalidDataException("Unsupported signature format"),
                };
                var packaging = job.Document.Packaging.Equals("Embedded", StringComparison.OrdinalIgnoreCase)
                    ? XadesPackaging.Enveloping : XadesPackaging.Detached;
                signing.SignXades([input], format, packaging, output, authorize, requester,
                    job.Card.Reader, job.Card.Certificate.Sha1, digestAlgorithm: job.Document.Algorithm,
                    expectedCertificateSha256: job.Card.Certificate.Sha256, idPrimeMPassSHA1: job.NativeMpass);
            }
            return File.ReadAllBytes(output);
        }
        finally { dir.Delete(recursive: true); }
    }

    private static async Task<Document> ParseAsync(HttpContext context)
    {
        string data, contentType, format, packaging, algorithm;
        bool hasPinField;
        var explicitMpassWire = false;
        CertificateSelection certificate;
        if (context.Request.ContentType?.Contains("xml", StringComparison.OrdinalIgnoreCase) == true)
        {
            using var reader = XmlReader.Create(context.Request.Body, new XmlReaderSettings
            {
                Async = true, DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null,
                MaxCharactersInDocument = BridgeProtocol.MaxRequestBodyBytes,
            });
            var xml = await XDocument.LoadAsync(reader, LoadOptions.None, context.RequestAborted);
            hasPinField = xml.Descendants().Any(e => e.Name.LocalName.Equals("pin", StringComparison.OrdinalIgnoreCase));
            string? Field(string name) => xml.Descendants().FirstOrDefault(e => e.Name.LocalName == name && !e.HasElements)?.Value;
            data = Field("data") ?? "";
            contentType = Field("contentType") ?? "";
            format = Field("signFormat") ?? "XAdES-T";
            packaging = Field("signatureType") ?? "Embedded";
            algorithm = Field("algorithm") ?? "SHA-256";
            certificate = CertificateSelection.Read(xml);
        }
        else
        {
            using var json = await JsonDocument.ParseAsync(context.Request.Body,
                new JsonDocumentOptions { MaxDepth = 16 }, context.RequestAborted);
            hasPinField = HasPinProperty(json.RootElement);
            string? Field(string name) => json.RootElement.TryGetProperty(name, out var value) ? value.GetString() : null;
            data = Field("data") ?? "";
            contentType = Field("contentType") ?? "";
            format = Field("signFormat") ?? "XAdES-T";
            packaging = Field("signatureType") ?? "Embedded";
            algorithm = Field("algorithm") ?? "SHA-256";
            explicitMpassWire = context.Request.ContentType?.Split(';')[0].Trim().Equals("application/json", StringComparison.OrdinalIgnoreCase) == true &&
                Field("contentType") == "Text" && Field("signatureType") == "Embedded" &&
                Field("signFormat") == "XAdES-T" && Field("algorithm") == "SHA-1";
            certificate = CertificateSelection.Read(json.RootElement);
        }
        if (string.IsNullOrWhiteSpace(data)) throw new InvalidDataException("Missing document data");
        if (contentType.Equals("Pdf", StringComparison.OrdinalIgnoreCase) ||
            contentType.Equals("application/pdf", StringComparison.OrdinalIgnoreCase))
            format = "PAdES-T";
        return new Document(Convert.FromBase64String(data), contentType, format, packaging, algorithm, certificate,
            HasPinField: hasPinField, ExplicitMpassWire: explicitMpassWire);
    }

    private static bool HasPinProperty(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.Object => value.EnumerateObject().Any(p => p.Name.Equals("pin", StringComparison.OrdinalIgnoreCase) || HasPinProperty(p.Value)),
        JsonValueKind.Array => value.EnumerateArray().Any(HasPinProperty),
        _ => false
    };

    private void Prune()
    {
        var now = DateTimeOffset.UtcNow;
        foreach (var entry in _pins)
            if (now - entry.Value.LastUse >= TimeSpan.FromMinutes(5)) _pins.TryRemove(entry.Key, out _);
        foreach (var entry in _sessions)
            if (now - entry.Value.Created >= TimeSpan.FromMinutes(10))
            {
                entry.Value.Completion.TrySetResult(new Result(null, "Signing request expired"));
                _sessions.TryRemove(entry.Key, out _);
            }
    }

    private static string SafeHeader(string text) =>
        new(text.Take(400).Select(c => c is >= ' ' and <= '~' ? c : ' ').ToArray());

    private async Task OriginGateAsync(HttpContext context, RequestDelegate next)
    {
        var remote = context.Connection.RemoteIpAddress;
        string? origin = context.Request.Headers.Origin.Count > 0 ? context.Request.Headers.Origin.ToString() : null;
        string? desktop = context.Request.Headers[BridgeOriginPolicy.DesktopClientHeaderName].FirstOrDefault();
        var path = context.Request.Path.Value ?? "";
        var fileRoute = path.StartsWith("/sign/pdf", StringComparison.Ordinal) || path.StartsWith("/sign/file", StringComparison.Ordinal);
        if ((fileRoute || path is "/hello" or "/certificates/refresh") &&
            (!AllowsLegacyDesktopClient || !IsNativeRequest(context.Request)))
        {
            context.Response.StatusCode = StatusCodes.Status403Forbidden;
            return;
        }
        var legacy = AllowsLegacyDesktopClient && IsNativeRequest(context.Request) && IsLegacyRoute(context.Request);
        if (remote is null || !IPAddress.IsLoopback(remote) || !(policy.IsAllowed(origin, desktop) || legacy))
        {
            context.Response.StatusCode = 403;
            return;
        }
        if (origin is not null) context.Response.Headers.AccessControlAllowOrigin = origin;
        context.Response.Headers.AccessControlAllowMethods = BridgeProtocol.AllowMethods;
        context.Response.Headers.AccessControlAllowHeaders = BridgeProtocol.AllowHeaders;
        context.Response.Headers.AccessControlExposeHeaders = BridgeProtocol.AllowHeaders + ", sessionId";
        context.Response.Headers.AccessControlMaxAge = BridgeProtocol.MaxAgeSeconds;
        if (origin is not null) context.Response.Headers.Vary = "Origin";
        if (HttpMethods.IsOptions(context.Request.Method))
        {
            context.Response.Headers["Access-Control-Allow-Private-Network"] = "true";
            context.Response.StatusCode = 200;
            return;
        }
        await next(context);
    }
}
