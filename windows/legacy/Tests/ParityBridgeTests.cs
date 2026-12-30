using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Private test ports, a generated TLS identity, simulated readers and local PKI responses only.</summary>
public sealed partial class ParityBridgeTests : IDisposable
{
    private const string Portal = "https://msign.gov.md";
    private const string OtherPortal = "https://mpass.gov.md";
    private const string Blocked = "https://unknown.invalid";
    private const string HostName = "localhost.cts.md";
    private readonly TestFiles _files = new();
    private readonly TestIdentity _signer = new(withSecond: true);
    private readonly FakePki _pki;
    private readonly LegacySigningService _service;
    private readonly List<SimulatedIDPrime> _tokens = [];
    private readonly List<LegacyCertificate> _additionalOffers = [];
    private Func<ICardTransport>? _alternateToken;
    private string _reader = SimulatedIDPrime.Name;
    private readonly LegacyBridgeHost _host;
    private readonly HttpClient _client;
    private readonly string _pfx;
    private readonly byte[] _document = MinimalPdf();
    private int _discoveries, _approvals;
    private bool _changed, _lost, _duplicate;
    private Action<SigningStep>? _onStep;
    private Func<LegacyCertificate, string, string, string?> _approve = (_, _, _) => null;

    public ParityBridgeTests()
    {
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=Local bridge test", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var names = new SubjectAlternativeNameBuilder();
        names.AddDnsName(HostName);
        request.CertificateExtensions.Add(names.Build());
        using var certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddHours(-1), DateTimeOffset.UtcNow.AddHours(1));
        var password = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
        _pfx = _files.Write("synthetic.p12", certificate.Export(X509ContentType.Pfx, password));
        _pki = new FakePki(_signer);
        var service = _service = LegacySigningTests.Service(_signer, _pki, () =>
        {
            if (_alternateToken != null) return _alternateToken();
            var card = new SimulatedIDPrime(_changed ? _signer.Second! : _signer) { LosePinAnswer = _lost };
            _tokens.Add(card);
            return card;
        });
        service.ExperimentalTokens = true;
        service.Progress = step => _onStep?.Invoke(step);
        _host = new LegacyBridgeHost(service, (current, origin, description) =>
        {
            Interlocked.Increment(ref _approvals);
            return _approve(current, origin, description);
        }, () =>
        {
            Interlocked.Increment(ref _discoveries);
            var offered = service.Certificates(_reader);
            return _duplicate ? [.. offered, .. offered] : [.. offered, .. _additionalOffers];
        }, _pfx, password);
        _host.Start();
        _client = Client(certificate.RawData);
    }

    private HttpClient Client(byte[] expected) => new(new SocketsHttpHandler
    {
        UseProxy = false, AllowAutoRedirect = false,
        SslOptions = {
            EnabledSslProtocols = SslProtocols.Tls12, CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
            RemoteCertificateValidationCallback = (_, leaf, _, errors) => leaf != null &&
                (errors & ~SslPolicyErrors.RemoteCertificateChainErrors) == 0 &&
                leaf.GetRawCertData().AsSpan().SequenceEqual(expected)
        },
        // Even absolute Location URLs stay on our own sockets. No DNS, proxy or external requests.
        ConnectCallback = async (context, cancellation) =>
        {
            var address = context.DnsEndPoint;
            if (!(address.Host == HostName && address.Port == _host.HttpsPort ||
                  address.Host == "127.0.0.1" && address.Port == _host.HttpPort))
                throw new InvalidOperationException("Unexpected bridge endpoint.");
            var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
            try
            {
                await socket.ConnectAsync(IPAddress.Loopback, address.Port, cancellation);
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch { socket.Dispose(); throw; }
        }
    }) { Timeout = TimeSpan.FromSeconds(15) };

    private Uri Endpoint(bool secure, string path) => new(secure
        ? $"https://{HostName}:{_host.HttpsPort}{path}" : $"http://127.0.0.1:{_host.HttpPort}{path}");

    private async Task<HttpResponseMessage> Send(HttpMethod method, Uri uri, string? origin = Portal,
        HttpContent? content = null, bool desktop = false)
    {
        using var request = new HttpRequestMessage(method, uri) { Content = content };
        if (origin != null) request.Headers.Add("Origin", origin);
        if (desktop) request.Headers.Add("moldSign", "DesktopSuiteClient");
        if (method == HttpMethod.Options)
        {
            request.Headers.Add("Access-Control-Request-Method", "POST");
            request.Headers.Add("Access-Control-Request-Private-Network", "true");
        }
        return await _client.SendAsync(request);
    }

    private StringContent Pdf(TestIdentity signer, string? id = null) => new(JsonSerializer.Serialize(new
    {
        contentType = "Pdf", signFormat = "PAdES-T", data = _document, pin = "untrusted-fixture",
        certificate = new { certificateBase64 = signer.Certificate, certificateId = id ?? Id(signer) }
    }), Encoding.UTF8, "application/json");

    private static string Id(TestIdentity signer) => Convert.ToHexString(SHA1.HashData(signer.Certificate)).ToLowerInvariant();
    private static string Header(HttpResponseMessage response, string name) => Assert.Single(response.Headers.GetValues(name));

    private async Task Discover(bool secure)
    {
        using var list = await Send(HttpMethod.Get, Endpoint(secure, "/certificates"));
        Assert.Equal(HttpStatusCode.OK, list.StatusCode);
        Assert.Equal(Portal, Header(list, "Access-Control-Allow-Origin"));
        Assert.True(list.Headers.CacheControl?.NoStore);
        using var json = JsonDocument.Parse(await list.Content.ReadAsByteArrayAsync());
        var cards = json.RootElement.GetProperty("certificateModel").EnumerateArray().ToArray();
        foreach (var signer in new[] { _signer, _signer.Second! })
        {
            var card = Assert.Single(cards, cert => cert.GetProperty("certificateId").GetString() == Id(signer));
            Assert.Equal(signer.Certificate, card.GetProperty("certificateBase64").GetBytesFromBase64());
        }
    }

    private async Task<Uri> Submit(bool secure, HttpContent content)
    {
        using var result = await Send(HttpMethod.Post, Endpoint(secure, "/sign/data"), content: content);
        Assert.Equal(HttpStatusCode.Created, result.StatusCode);
        // MPass polls only for an empty 201. Both headers must be readable from the browser.
        Assert.Empty(await result.Content.ReadAsByteArrayAsync());
        Assert.Contains("sessionId", Header(result, "Access-Control-Expose-Headers"));
        Assert.Contains("Location", Header(result, "Access-Control-Expose-Headers"));
        Assert.Equal(Portal, Header(result, "Access-Control-Allow-Origin"));
        var id = Header(result, "sessionId");
        Assert.True(Guid.TryParse(id, out _));
        var location = Assert.IsType<Uri>(result.Headers.Location);
        Assert.True(location.IsAbsoluteUri);
        Assert.Equal(Endpoint(secure, $"/sign/data/PKCS11/{id}/Any"), location);
        return location;
    }

    [Fact]
    public async Task Forbidden_origins_never_reach_the_reader_or_get_CORS_headers()
    {
        var sign = Endpoint(false, "/sign/data");
        using var preflight = await Send(HttpMethod.Options, sign);
        Assert.Equal(HttpStatusCode.OK, preflight.StatusCode);
        Assert.Equal(Portal, Header(preflight, "Access-Control-Allow-Origin"));
        Assert.Equal("Origin", Header(preflight, "Vary"));
        Assert.Equal("true", Header(preflight, "Access-Control-Allow-Private-Network"));
        Assert.Contains("Location", Header(preflight, "Access-Control-Expose-Headers"));
        foreach (var method in new[] { HttpMethod.Get, HttpMethod.Options, HttpMethod.Post })
        {
            using var denied = await Send(method, method == HttpMethod.Get ? Endpoint(false, "/certificates") : sign,
                Blocked, method == HttpMethod.Post ? Pdf(_signer) : null, desktop: true);
            Assert.Equal(HttpStatusCode.Forbidden, denied.StatusCode);
            Assert.False(denied.Headers.Contains("Access-Control-Allow-Origin"));
            Assert.False(denied.Headers.Contains("Access-Control-Allow-Private-Network"));
        }
        using var absent = await Send(HttpMethod.Get, Endpoint(false, "/certificates"), origin: null);
        Assert.Equal(HttpStatusCode.Forbidden, absent.StatusCode);
        foreach (var path in new[] { "/sign/file", "/sign/pdf" })
        {
            using var denied = await Send(HttpMethod.Post, Endpoint(false, path), content: Pdf(_signer));
            Assert.Equal(HttpStatusCode.Forbidden, denied.StatusCode);
        }
        Assert.Equal(0, _discoveries + _approvals + _pki.TimestampRequests);
        Assert.Empty(_tokens);
    }

    [Fact]
    public async Task Forbidden_POST_replies_before_the_body_finishes_without_resetting_the_socket()
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        using var client = new TcpClient { SendBufferSize = 8192, NoDelay = true };
        await client.ConnectAsync(IPAddress.Loopback, _host.HttpPort, limit.Token);
        using var wire = client.GetStream();
        using var reply = new StreamReader(wire, Encoding.ASCII, false, 1024, leaveOpen: true);
        // Hold back the tail of a fragmented upload. The bridge must refuse from the headers,
        // then discard in-flight bytes without dispatching them or losing the reply to a reset.
        var tail = new byte[256 * 1024];
        var head = $"POST /sign/data HTTP/1.1\r\nHost: 127.0.0.1:{_host.HttpPort}\r\n" +
            $"Origin: {Blocked}\r\nmoldSign: DesktopSuiteClient\r\nContent-Length: {tail.Length + 1}\r\n\r\nx";
        await wire.WriteAsync(Encoding.ASCII.GetBytes(head), limit.Token);
        Assert.Equal("HTTP/1.1 403 Forbidden", await reply.ReadLineAsync(limit.Token));
        while (true)
        {
            var field = await reply.ReadLineAsync(limit.Token);
            Assert.NotNull(field);
            if (field.Length == 0) break;
            Assert.DoesNotContain("Access-Control-", field, StringComparison.OrdinalIgnoreCase);
        }
        await wire.WriteAsync(tail, limit.Token);
        Assert.Null(await reply.ReadLineAsync(limit.Token));
        Assert.Equal(0, _discoveries + _approvals + _pki.TimestampRequests);
        Assert.Empty(_tokens);
    }

    [Fact]
    public async Task Browser_preflight_uses_the_exact_vendor_origins_and_bound_host()
    {
        var sign = Endpoint(false, "/sign/data");
        foreach (var origin in new[] { "http://localhost", "http://dms", "http://service.gov.md", "https://service.maib.md" })
        {
            using var accepted = await Send(HttpMethod.Options, sign, origin);
            Assert.Equal(HttpStatusCode.OK, accepted.StatusCode);
            Assert.Equal(origin, Header(accepted, "Access-Control-Allow-Origin"));
            Assert.Contains("content-type", Header(accepted, "Access-Control-Allow-Headers"));
        }
        foreach (var origin in new[] { "http://localhost:8080", "http://127.0.0.1", "http://service.maib.md",
                     "https://msign.gov.md.invalid", "null" })
        {
            using var denied = await Send(HttpMethod.Options, sign, origin, desktop: true);
            Assert.Equal(HttpStatusCode.Forbidden, denied.StatusCode);
            Assert.False(denied.Headers.Contains("Access-Control-Allow-Origin"));
        }
        using var request = new HttpRequestMessage(HttpMethod.Options, sign);
        request.Headers.Add("Origin", Portal);
        request.Headers.Host = "unbound.invalid:" + sign.Port;
        using var rebinding = await _client.SendAsync(request);
        Assert.Equal(HttpStatusCode.Forbidden, rebinding.StatusCode);
        Assert.False(rebinding.Headers.Contains("Access-Control-Allow-Origin"));
        Assert.Equal(0, _discoveries + _approvals);
    }

    [Fact]
    public async Task Browser_fixture_round_trips_the_full_chooser_and_refuses_header_only_browser_requests()
    {
        var uri = Endpoint(false, "/certificates?private_only=true");
        const string origin = "http://localhost";
        foreach (var name in new[] { "Sec-Fetch-Mode", "Referer" })
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, uri);
            request.Headers.Add("moldSign", "DesktopSuiteClient");
            request.Headers.Add(name, name == "Referer" ? origin + "/" : "navigate");
            using var refused = await _client.SendAsync(request);
            Assert.Equal(HttpStatusCode.Forbidden, refused.StatusCode);
            Assert.False(refused.Headers.Contains("Access-Control-Allow-Origin"));
        }
        Assert.Equal(0, _discoveries);
        using var list = await Send(HttpMethod.Get, uri, origin);
        Assert.Equal(HttpStatusCode.OK, list.StatusCode);
        using var json = JsonDocument.Parse(await list.Content.ReadAsByteArrayAsync());
        var card = json.RootElement.GetProperty("certificateModel").EnumerateArray()
            .Single(entry => entry.GetProperty("certificateId").GetString() == Id(_signer));
        var sign = Endpoint(false, "/sign/data");
        StringContent Content(object certificate) => new(JsonSerializer.Serialize(new
        {
            contentType = "Pdf", signFormat = "PAdES-T", algorithm = "SHA-1", data = _document,
            certificate, pin = "ignored-fixture-value"
        }), Encoding.UTF8, "application/json");
        using var weak = await Send(HttpMethod.Post, sign, origin, Content(new { certificateId = Id(_signer) }));
        Assert.Equal(HttpStatusCode.BadRequest, weak.StatusCode);
        Assert.Null(weak.Headers.Location);
        Assert.Equal(0, _approvals);
        _approve = (_, requester, _) => requester == origin ? SimulatedIDPrime.UserPin : null;
        using var accepted = await Send(HttpMethod.Post, sign, origin, Content(card));
        Assert.Equal(HttpStatusCode.Created, accepted.StatusCode);
        var poll = Assert.IsType<Uri>(accepted.Headers.Location);
        using var response = await Send(HttpMethod.Get, poll, origin);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(1, _approvals);
        Assert.Equal(1, _tokens.Sum(token => token.PinAttempts));
        Assert.Equal(1, _pki.TimestampRequests);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Poll_waits_for_local_consent_and_delivers_the_exact_selected_signature_once(bool secure)
    {
        await Discover(secure);
        var selected = _signer.Second!;
        var shown = new TaskCompletionSource<(LegacyCertificate Current, string Origin, string Description)>(
            TaskCreationOptions.RunContinuationsAsynchronously);
        using var release = new ManualResetEventSlim();
        _approve = (current, origin, description) =>
        {
            shown.TrySetResult((current, origin, description));
            return release.Wait(TimeSpan.FromSeconds(15)) ? SimulatedIDPrime.SignaturePin : null;
        };
        var location = await Submit(secure, Pdf(selected));
        Task<HttpResponseMessage> pending;
        try
        {
            var consent = await shown.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.Equal(Portal, consent.Origin);
            Assert.Equal(selected.Certificate, consent.Current.CopyDer());
            Assert.True(consent.Current.UsesSignaturePin);
            Assert.Contains(Convert.ToHexString(SHA256.HashData(_document)), consent.Description);
            using var wrongOrigin = await Send(HttpMethod.Get, location, OtherPortal);
            using var wrongScheme = await Send(HttpMethod.Get, Endpoint(!secure, location.AbsolutePath));
            Assert.Equal(HttpStatusCode.NotFound, wrongOrigin.StatusCode);
            Assert.Equal(HttpStatusCode.NotFound, wrongScheme.StatusCode);

            // Exactly one poll can wait. Receiving a 404 for its peer proves the first was registered,
            // without assuming timing or sleeping for an arbitrary interval.
            var first = Send(HttpMethod.Get, location);
            var second = Send(HttpMethod.Get, location);
            var completed = await Task.WhenAny(first, second);
            using var duplicate = await completed;
            Assert.Equal(HttpStatusCode.NotFound, duplicate.StatusCode);
            pending = completed == first ? second : first;
            Assert.False(pending.IsCompleted);
            Assert.Equal(0, _tokens.Sum(t => t.PinAttempts));
        }
        finally { release.Set(); }
        using var response = await pending;
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var json = JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync());
        var signed = json.RootElement.GetProperty("base64File").GetBytesFromBase64();
        LegacySigningTests.VerifyPdf(_document, signed, selected);
        Assert.Equal(Verdict.Invalid, Assert.Single(Validator.ValidatePdf([.. signed, 1])).Verdict);
        using var replay = await Send(HttpMethod.Get, location);
        Assert.Equal(HttpStatusCode.NotFound, replay.StatusCode);
        Assert.Equal(1, _approvals);
        Assert.Equal(1, _tokens.Sum(t => t.PinAttempts));
        Assert.Equal(1, selected.SignCalls);
        Assert.Equal(0, _signer.SignCalls);
        Assert.Equal(1, _pki.TimestampRequests);
    }

    [Fact]
    public async Task A_post_needs_a_unique_exact_certificate_offered_on_the_same_connection_scheme_and_origin()
    {
        var sign = Endpoint(false, "/sign/data");
        using var noOffer = await Send(HttpMethod.Post, sign, content: Pdf(_signer));
        Assert.Equal(HttpStatusCode.BadRequest, noOffer.StatusCode);
        await Discover(false);
        using var crossOrigin = await Send(HttpMethod.Post, sign, OtherPortal, Pdf(_signer));
        using var crossScheme = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), content: Pdf(_signer));
        using var mismatch = await Send(HttpMethod.Post, sign, content: Pdf(_signer, Id(_signer.Second!)));
        using var unavailable = new TestIdentity();
        using var unknown = await Send(HttpMethod.Post, sign, content: Pdf(unavailable));
        _duplicate = true;
        using var refreshed = await Send(HttpMethod.Get, Endpoint(false, "/certificates"));
        Assert.Equal(HttpStatusCode.OK, refreshed.StatusCode);
        using var ambiguous = await Send(HttpMethod.Post, sign, content: Pdf(_signer));
        foreach (var response in new[] { crossOrigin, crossScheme, mismatch, unknown, ambiguous })
        {
            Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
            Assert.Null(response.Headers.Location);
        }
        Assert.Equal(0, _approvals + _tokens.Sum(t => t.PinAttempts) + _pki.TimestampRequests);
    }

    [Theory]
    [InlineData("changed", 0, 0)]
    [InlineData("declined", 1, 0)]
    [InlineData("wrong", 1, 1)]
    [InlineData("lost", 1, 1)]
    [InlineData("tsa", 1, 1)]
    public async Task Failed_signing_is_one_shot_and_returns_no_private_details(string mode, int consents, int attempts)
    {
        await Discover(false);
        _changed = mode == "changed";
        _lost = mode == "lost";
        _pki.FailFirstTimestamp = mode == "tsa";
        _approve = (_, _, _) => mode switch
        {
            "declined" => null,
            "wrong" => new string('1', 4),
            _ => SimulatedIDPrime.UserPin
        };
        var location = await Submit(false, Pdf(_signer));
        using var result = await Send(HttpMethod.Get, location);
        Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
        Assert.Equal("Signing declined or unavailable", Header(result, "error"));
        Assert.Empty(await result.Content.ReadAsByteArrayAsync());
        using var replay = await Send(HttpMethod.Get, location);
        Assert.Equal(HttpStatusCode.NotFound, replay.StatusCode);
        Assert.Equal(consents, _approvals);
        Assert.Equal(attempts, _tokens.Sum(t => t.PinAttempts));
        Assert.Equal(mode == "tsa" ? 1 : 0, _pki.TimestampRequests);
        Assert.Equal(mode == "tsa" ? 1 : 0, _signer.SignCalls);
        Assert.Equal(0, _signer.Second!.SignCalls);
    }

    [Fact]
    public async Task XML_payload_uses_explicit_SHA256_and_embeds_only_the_supplied_bytes()
    {
        await Discover(true);
        var original = "Synthetic XML payload"u8.ToArray();
        StringContent Xml(string algorithm) => new(new XElement("SignFileInputModel",
            new XElement("contentType", "Text"), new XElement("algorithm", algorithm),
            new XElement("signFormat", "XAdES-BES"), new XElement("signatureType", "Embedded"),
            new XElement("data", Convert.ToBase64String(original)), new XElement("certificate",
                new XElement("certificateBase64", Convert.ToBase64String(_signer.Certificate))))
            .ToString(SaveOptions.DisableFormatting), Encoding.UTF8, "application/xml");
        using var unsupported = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), content: Xml("SHA-1"));
        Assert.Equal(HttpStatusCode.BadRequest, unsupported.StatusCode);
        Assert.Equal(0, _approvals);
        _approve = (_, _, _) => SimulatedIDPrime.UserPin;
        var location = await Submit(true, Xml("SHA-256"));
        using var response = await Send(HttpMethod.Get, location);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var json = JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync());
        var signed = json.RootElement.GetProperty("base64File").GetBytesFromBase64();
        var report = Assert.Single(Validator.ValidateXades(signed, new Dictionary<string, byte[]>()));
        Assert.Equal("XAdES-BES", report.Level);
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        Assert.Contains(Convert.ToBase64String(original), Encoding.UTF8.GetString(signed));
        Assert.Equal(1, _approvals);
        Assert.Equal(1, _tokens.Sum(t => t.PinAttempts));
        Assert.Equal(0, _pki.TimestampRequests);
    }

    [Theory]
    [InlineData(false, "on")]
    [InlineData(true, "on")]
    [InlineData(true, "off")]
    [InlineData(true, "revoked")]
    public async Task MPass_Text_SHA1_Embedded_XAdES_T_signs_natively_behind_the_SafeNet_option(bool idPrime, string option)
    {
        _service.SafeNetMpassEnabled = option != "off";
        var epassTokens = new List<SimulatedEPass2003>();
        using var vector = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "epass2003.json")));
        var syntheticPin = vector.RootElement.GetProperty("syntheticPIN").GetString()!;
        if (!idPrime)
        {
            _reader = SimulatedEPass2003.Name;
            _alternateToken = () => { var token = new SimulatedEPass2003(_signer); epassTokens.Add(token); return token; };
        }
        _approve = (certificate, origin, _) =>
        {
            Assert.Equal(idPrime ? TokenFamily.IdPrime : TokenFamily.EPass2003, certificate.Family);
            Assert.Equal(OtherPortal, origin);
            Assert.Equal(_signer.Certificate, certificate.CopyDer());
            Assert.False(certificate.UsesSignaturePin || certificate.UsesMpassSacPin);
            if (option == "revoked") _service.SafeNetMpassEnabled = false;
            return idPrime ? SimulatedIDPrime.UserPin : syntheticPin;
        };
        using var discovery = await Send(HttpMethod.Get, Endpoint(true, "/certificates?private_only=true"), OtherPortal);
        discovery.EnsureSuccessStatusCode();
        using var certificates = JsonDocument.Parse(await discovery.Content.ReadAsByteArrayAsync());
        var certificate = Assert.Single(certificates.RootElement.GetProperty("certificateModel").EnumerateArray(),
            entry => entry.GetProperty("certificateId").GetString() == Id(_signer));
        var challenge = "Synthetic MPass authentication challenge"u8.ToArray();
        var body = new StringContent(JsonSerializer.Serialize(new
        {
            algorithm = "SHA-1", certificate, signatureType = "Embedded", contentType = "Text", signFormat = "XAdES-T",
            data = Convert.ToBase64String(challenge),
        }), Encoding.UTF8, "application/json");
        using var created = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), OtherPortal, body);
        if (option == "off")
        {
            Assert.Equal(HttpStatusCode.BadRequest, created.StatusCode);
            Assert.Equal(0, _approvals + _tokens.Sum(token => token.PinAttempts) + _signer.SignCalls + _pki.TimestampRequests);
            return;
        }
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        Assert.Empty(await created.Content.ReadAsByteArrayAsync());
        var location = Assert.IsType<Uri>(created.Headers.Location);
        Assert.True(location.IsAbsoluteUri);
        Assert.Equal(OtherPortal, Header(created, "Access-Control-Allow-Origin"));
        using var result = await Send(HttpMethod.Get, location, OtherPortal);
        if (option == "revoked")
        {
            Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
            Assert.Equal(1, _approvals);
            Assert.Equal(0, _tokens.Sum(token => token.PinAttempts) + _signer.SignCalls + _pki.TimestampRequests);
            return;
        }
        Assert.Equal(HttpStatusCode.OK, result.StatusCode);
        using var json = JsonDocument.Parse(await result.Content.ReadAsByteArrayAsync());
        var signed = json.RootElement.GetProperty("base64File").GetBytesFromBase64();
        var report = Assert.Single(Validator.ValidateXades(signed, new Dictionary<string, byte[]>()));
        Assert.Equal("XAdES-T", report.Level);
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        var xml = XDocument.Parse(Encoding.UTF8.GetString(signed));
        XNamespace ds = "http://www.w3.org/2000/09/xmldsig#";
        Assert.Equal("http://www.w3.org/2000/09/xmldsig#rsa-sha1", xml.Descendants(ds + "SignatureMethod").Single().Attribute("Algorithm")!.Value);
        Assert.Contains(Convert.ToBase64String(challenge), xml.Descendants(ds + "Object").Select(element => element.Value));
        Assert.Equal(1, _approvals);
        Assert.Equal(1, epassTokens.Sum(token => token.PinAttempts) + _tokens.Sum(token => token.PinAttempts));
        Assert.Equal(1, _signer.SignCalls);
        Assert.Equal(0, _signer.Second!.SignCalls);
        Assert.Equal(1, _pki.TimestampRequests);
    }

    [Fact]
    public async Task TLS_rejects_a_mismatched_server_pin_and_a_corrupt_identity_prevents_both_listeners()
    {
        using var mismatched = Client(_signer.Certificate);
        var error = await Assert.ThrowsAsync<HttpRequestException>(() => mismatched.GetAsync(Endpoint(true, "/certificates")));
        Assert.Equal(HttpRequestError.SecureConnectionError, error.HttpRequestError);
        Assert.Equal(0, _discoveries);
        _host.Stop();
        File.WriteAllBytes(_pfx, [0, 1, 2]);
        Assert.Throws<InvalidDataException>(_host.Start);
        Assert.False(_host.IsRunning || _host.HasTls);
        Assert.Equal(0, _host.HttpPort + _host.HttpsPort);
    }

    public void Dispose()
    {
        _client.Dispose();
        _host.Dispose();
        _pki.Dispose();
        _signer.Dispose();
        _files.Dispose();
    }
}
