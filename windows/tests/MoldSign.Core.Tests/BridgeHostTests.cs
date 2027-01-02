using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using System.Security.Cryptography.Xml;
using System.Xml;
using System.Xml.Linq;
using MoldSign.App.Services;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core.Tests;

public sealed class BridgeHostTests : IAsyncLifetime
{
    private readonly string _identity = Path.Combine(Path.GetTempPath(), $"moldsign-bridge-{Guid.NewGuid()}.p12");
    private readonly RSA _key = RSA.Create(2048);
    private X509Certificate2 _certificate = null!;
    private BridgeHost _server = null!;
    private HttpClient _client = null!;
    private IReadOnlyList<CardEntry> _cards = [];
    private Func<ICardTransport> _connect = () => throw new IOException("Test transport unavailable");
    private Func<ConsentRequest, ConsentResult> _consent = _ => ConsentResult.Cancelled;
    private int _consents;
    private int _httpPort;

    public async Task InitializeAsync()
    {
        var request = new CertificateRequest("CN=localhost.cts.md,O=Bridge Test,C=MD", _key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var san = new SubjectAlternativeNameBuilder();
        san.AddDnsName("localhost.cts.md");
        request.CertificateExtensions.Add(san.Build());
        _certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        File.WriteAllBytes(_identity, _certificate.Export(X509ContentType.Pfx, BridgeTls.Password));
        _cards = [new CardEntry("Test reader", CertificateSummary.FromDer(_certificate.RawData))];
        _httpPort = FreePort();
        var httpsPort = FreePort();
        while (httpsPort == _httpPort) httpsPort = FreePort();
        _server = new BridgeHost(BridgeOriginPolicy.Default, () => _identity, () => _cards,
            new SigningService(() => _connect()), request => { Interlocked.Increment(ref _consents); return _consent(request); },
            _httpPort, httpsPort);
        await _server.StartAsync();
        _client = new HttpClient(new SocketsHttpHandler
        {
            UseProxy = false,
            SslOptions = { RemoteCertificateValidationCallback = (_, certificate, _, _) => certificate?.GetCertHashString() == _certificate.Thumbprint },
            // Results come back as https://localhost.cts.md:<port>/…: reach that name on this computer whatever
            // the network's DNS says. A router with DNS Rebind Protection does not answer it at all.
            ConnectCallback = async (context, cancellation) =>
            {
                var socket = new Socket(SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
                try
                {
                    await socket.ConnectAsync(IPAddress.Loopback, context.DnsEndPoint.Port, cancellation);
                    return new NetworkStream(socket, ownsSocket: true);
                }
                catch { socket.Dispose(); throw; }
            },
        }) { BaseAddress = new Uri($"https://127.0.0.1:{httpsPort}"), Timeout = TimeSpan.FromSeconds(10) };
        _client.DefaultRequestHeaders.Add("Origin", "https://msign.gov.md");
    }

    public async Task DisposeAsync()
    {
        await _server.DisposeAsync();
        _client.Dispose();
        _certificate.Dispose();
        _key.Dispose();
        File.Delete(_identity);
    }

    [Fact]
    public async Task LegacyDesktopAccessIsOptInAndNeverAcceptsBrowserRequests()
    {
        _client.DefaultRequestHeaders.Remove("Origin");
        using var disabled = await _client.GetAsync("/hello");
        Assert.Equal(HttpStatusCode.Forbidden, disabled.StatusCode);
        _server.AllowsLegacyDesktopClient = true;
        Assert.Equal("Hello world", await _client.GetStringAsync("/hello"));
        using var refresh = await _client.PostAsync("/certificates/refresh", new StringContent(""));
        Assert.True(refresh.IsSuccessStatusCode);
        using var browser = new HttpRequestMessage(HttpMethod.Post, "/sign/pdf")
        {
            Content = new StringContent("{}", Encoding.UTF8, "application/json"),
        };
        browser.Headers.Add("Origin", "https://msign.gov.md");
        using var rejectedBrowser = await _client.SendAsync(browser);
        Assert.Equal(HttpStatusCode.Forbidden, rejectedBrowser.StatusCode);
        using var fetch = new HttpRequestMessage(HttpMethod.Get, "/hello");
        fetch.Headers.Add("Sec-Fetch-Mode", "no-cors");
        using var rejectedFetch = await _client.SendAsync(fetch);
        Assert.Equal(HttpStatusCode.Forbidden, rejectedFetch.StatusCode);
        using var unrelated = await _client.PostAsync("/encrypt", new StringContent("{}"));
        Assert.Equal(HttpStatusCode.Forbidden, unrelated.StatusCode);
        _server.AllowsLegacyDesktopClient = false;
        using var revoked = await _client.GetAsync("/hello");
        Assert.Equal(HttpStatusCode.Forbidden, revoked.StatusCode);
    }

    [Fact]
    public async Task NativeFileSigningRequiresConsentAndReturnsVendorPathContract()
    {
        var signer = new RecordingFileSigner();
        await RestartWithFileSignerAsync(signer);
        _client.DefaultRequestHeaders.Remove("Origin");
        var input = Path.Combine(Path.GetTempPath(), "input.pdf");
        var output = Path.Combine(Path.GetTempPath(), "signed.pdf");
        var body = JsonSerializer.Serialize(new { originalFile = input, signedFile = output, certificateId = "", pin = "untrusted-client-pin" });
        // A submitted PIN cannot bypass consent; no file adapter is called when the user cancels.
        using var cancelled = await _client.PostAsync("/sign/pdf", new StringContent(body, Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.Created, cancelled.StatusCode);
        using var cancelledResult = await _client.GetAsync(cancelled.Headers.Location);
        Assert.Equal(HttpStatusCode.BadRequest, cancelledResult.StatusCode);
        Assert.Equal(0, signer.Calls);
        Assert.Equal(1, _consents);
        _consent = _ => ConsentResult.WithPin("fixture-pin");
        using var created = await _client.PostAsync("/sign/pdf", new StringContent(body, Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        Assert.Empty(await created.Content.ReadAsByteArrayAsync());
        Assert.StartsWith("/sign/pdf/PKCS11/", created.Headers.Location!.AbsolutePath);
        using var result = JsonDocument.Parse(await _client.GetStringAsync(created.Headers.Location));
        Assert.Equal(output, result.RootElement.GetProperty("path").GetString());
        Assert.Equal(1, signer.Calls);
        Assert.Equal(2, _consents);
        Assert.True(signer.ConsentAccepted);
    }

    [Fact]
    public async Task NativePdfStampPreviewIsAskedOncePerBatchAndBoundToTheDocument()
    {
        var signer = new RecordingFileSigner();
        await RestartWithFileSignerAsync(signer);
        var previews = 0;
        var previewEnabled = true;
        _server.PreviewPdfEnabled = () => previewEnabled;
        _server.PreviewPdf = (_, card, origin, _) =>
        {
            previews++;
            Assert.Equal("", origin);
            Assert.Equal(_cards[0].Certificate.Sha1, card.Certificate.Sha1);
            return Task.FromResult<PdfStampPlacement?>(new PdfStampPlacement(X: .1, Y: .2));
        };
        _consent = _ => ConsentResult.WithPin("fixture-pin");
        _client.DefaultRequestHeaders.Remove("Origin");
        var directory = Directory.CreateTempSubdirectory("moldsign-bridge-stamp-");
        try
        {
            var input = Path.Combine(directory.FullName, "contract.pdf");
            await File.WriteAllBytesAsync(input, SigningCoreTests.MinimalPdf());
            async Task<string> SignAsync(string output, string? batch = null)
            {
                var body = JsonSerializer.Serialize(new { originalFile = input, signedFile = Path.Combine(directory.FullName, output) });
                using var created = await _client.PostAsync("/sign/pdf" + (batch is null ? "" : $"?use_pin_session={batch}"),
                    new StringContent(body, Encoding.UTF8, "application/json"));
                Assert.Equal(HttpStatusCode.Created, created.StatusCode);
                // The portal keeps the first PIN session for the rest of its batch.
                using var result = JsonDocument.Parse(await _client.GetStringAsync(created.Headers.Location + "?keep_pin_session=1"));
                Assert.EndsWith(output, result.RootElement.GetProperty("path").GetString());
                return created.Headers.GetValues("sessionId").Single();
            }

            var first = await SignAsync("one.pdf");
            var expectedHash = Convert.ToHexString(SHA256.HashData(await File.ReadAllBytesAsync(input)));
            Assert.Equal(new PdfStampPlacement(X: .1, Y: .2, DocumentSHA256: expectedHash), signer.LastRequest?.Stamp);
            await SignAsync("two.pdf", batch: first);
            Assert.Equal(expectedHash, signer.LastRequest?.Stamp?.DocumentSHA256);
            Assert.Equal(1, previews); // the batch keeps its placement
            Assert.Equal(1, _consents); // and its consent
            previewEnabled = false;
            await SignAsync("three.pdf", batch: first);
            Assert.NotNull(signer.LastRequest);
            Assert.Null(signer.LastRequest.Stamp);
            Assert.Equal(1, previews);
            Assert.Equal(3, signer.Calls);
        }
        finally { directory.Delete(true); }
    }

    /// <summary>
    /// A website batch with a place of its own on each page: the editor is asked once and its places are used for
    /// every document that has the pages, with one consent and one PIN. A document without one of the pages opens
    /// the editor again, and cancelling the editor cancels the request.
    /// </summary>
    [Fact]
    public async Task AWebsiteBatchKeepsEachPagesPlaceAndAsksAgainForAShorterDocument()
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var sessions = await StartSigningAsync(identity, pki);
        string? requester = null;
        _consent = request => { requester = request.Requester; return ConsentResult.WithPin("1234"); }; // simulator only

        var both = new PdfStampPlacement(Language: PdfStampLanguage.Ro).Selecting([0, 2], preferred: 0)
            .Placing(SigningCoreTests.TopLeft, 0).Placing(SigningCoreTests.BottomRight, 2);
        // What the person does in the editor: two places on a document with three pages; on a shorter one, page 1
        // where it was and page 2 at the bottom right.
        var shorter = new PdfStampPlacement(Language: PdfStampLanguage.Ro).Selecting([0, 1], preferred: 0)
            .Placing(SigningCoreTests.TopLeft, 0).Placing(SigningCoreTests.BottomRight, 1);
        var shown = new List<(int Pages, string Origin)>();
        var cancels = false;
        _server.PreviewPdfEnabled = () => true;
        _server.PreviewPdf = (data, _, origin, _) =>
        {
            var count = StampPdf.PageCount(data) ?? 0;
            lock (shown) shown.Add((count, origin));
            if (cancels) throw new OperationCanceledException("The stamp editor was closed");
            return Task.FromResult<PdfStampPlacement?>(count >= 3 ? both : shorter);
        };

        string? session = null;
        async Task<HttpResponseMessage> RequestAsync(byte[] pdf)
        {
            var (result, named) = await BatchRequestAsync(pdf, session);
            session ??= named;
            return result;
        }
        async Task<string[]> SignAsync(byte[] pdf)
        {
            using var result = await RequestAsync(pdf);
            return await SignedAnnotationsAsync(result, pdf);
        }

        string topLeft = SigningCoreTests.TopLeftRect, bottomRight = SigningCoreTests.BottomRightRect;
        string copy = $"/Stamp {bottomRight}; /Link {bottomRight}";
        var first = await SignAsync(TestPdf.Pages(3, "first"));
        Assert.Equal([$"/Widget {topLeft}", "", copy], first);   // page 2 shows no stamp
        Assert.Equal([(3, "https://msign.gov.md")], shown);
        // Another document with the pages: the same places, no editor.
        var second = await SignAsync(TestPdf.Pages(4, "second"));
        Assert.Equal([$"/Widget {topLeft}", "", copy, ""], second);
        Assert.Single(shown);
        // A document without page 3: the editor opens again, and its answer is what this document gets.
        var third = await SignAsync(TestPdf.Pages(2, "third"));
        Assert.Equal([$"/Widget {topLeft}", copy], third);
        Assert.Equal([3, 2], shown.Select(asked => asked.Pages));
        // That answer is the batch's now, and fits the next document.
        var fourth = await SignAsync(TestPdf.Pages(3, "fourth"));
        Assert.Equal([$"/Widget {topLeft}", copy, ""], fourth);
        Assert.Equal(2, shown.Count);
        Assert.Equal(1, _consents);   // one consent and one PIN entry for the batch
        Assert.Equal("msign.gov.md", requester);
        Assert.Equal(4, identity.SignCalls);   // one signature for each document
        // The PIN the person gave once goes to the card once for each document, never twice.
        Assert.Equal(4, sessions.Count);
        Assert.All(sessions, card => Assert.Single(card.Commands, command => command[1] == 0x20));
        Assert.Equal(4, pki.TimestampRequests);

        // Cancelling the editor cancels the request: nothing is signed without the stamp instead, and the card is
        // not asked. The same for a request that starts a batch: its consent is never shown.
        cancels = true;
        foreach (var starts in (bool[])[false, true])
        {
            if (starts) session = null;
            using var refused = await RequestAsync(TestPdf.Pages(1, starts ? "sixth" : "fifth"));
            Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
            Assert.Equal("The stamp editor was closed", Assert.Single(refused.Headers.GetValues("error")));
            Assert.DoesNotContain("base64File", await refused.Content.ReadAsStringAsync());
        }
        Assert.Equal([3, 2, 1, 1], shown.Select(asked => asked.Pages));
        Assert.Equal(4, identity.SignCalls);
        Assert.Equal(4, sessions.Count);
        Assert.Equal(1, _consents);
    }

    /// <summary>
    /// All pages of a five-page PDF, page 1 top left and page 5 bottom right; page 5 was worked on last, so it
    /// carries the signature. The site then sends two pages and six pages. A stamp on all pages fits any document:
    /// the editor is not opened again, the short document shows what its pages have, and the long one after it has
    /// both places again, because what the person chose is kept as it was.
    /// </summary>
    [Fact]
    public async Task AWebsiteBatchOnAllPagesFitsEveryDocumentAndAsksOnce()
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var sessions = await StartSigningAsync(identity, pki);
        _consent = _ => ConsentResult.WithPin("1234"); // simulator only

        var chosen = (new PdfStampPlacement(Page: 4, AllPages: true, Language: PdfStampLanguage.Ro) with { Place = new PdfStampRect(.35, .45, .3, .1) })
            .Placing(SigningCoreTests.TopLeft, 0).Placing(SigningCoreTests.BottomRight, 4);
        var shown = new List<int>();
        _server.PreviewPdfEnabled = () => true;
        _server.PreviewPdf = (data, _, _, _) =>
        {
            int asked;
            lock (shown) { shown.Add(StampPdf.PageCount(data) ?? 0); asked = shown.Count; }
            // The first answer is the person's. An editor opened again would answer with a plain stamp.
            return Task.FromResult<PdfStampPlacement?>(asked == 1 ? chosen.BoundTo(data) : new PdfStampPlacement(AllPages: true));
        };

        string? session = null;
        async Task<string[]> SignAsync(byte[] pdf)
        {
            var (result, named) = await BatchRequestAsync(pdf, session);
            session ??= named;
            using (result) return await SignedAnnotationsAsync(result, pdf);
        }

        const string middleRect = "210.00000 360.00000 390.00000 440.00000";
        string first = $"/Stamp {SigningCoreTests.TopLeftRect}; /Link {SigningCoreTests.TopLeftRect}", middle = $"/Stamp {middleRect}; /Link {middleRect}";
        string field = $"/Widget {SigningCoreTests.BottomRightRect}";
        Assert.Equal([first, middle, middle, middle, field], await SignAsync(TestPdf.Pages(5, "five")));
        // Two pages: page 1 where it was put, the signature on the last page at the shared place.
        Assert.Equal([first, $"/Widget {middleRect}"], await SignAsync(TestPdf.Pages(2, "two")));
        // Six pages: page 5 has its place and the signature again, and page 6 stands at the shared place.
        Assert.Equal([first, middle, middle, middle, field, middle], await SignAsync(TestPdf.Pages(6, "six")));
        Assert.Equal([5], shown);   // the editor was opened for the first document only
        Assert.Equal(1, _consents);   // one consent and one PIN entry for the batch
        Assert.Equal(3, identity.SignCalls);   // one signature for each document
        Assert.Equal(3, sessions.Count);
        Assert.All(sessions, card => Assert.Single(card.Commands, command => command[1] == 0x20));
        Assert.Equal(3, pki.TimestampRequests);
    }

    /// <summary>
    /// The bridge with one simulated card that signs as <paramref name="identity"/>, and timestamps from the test's own
    /// authority, never from the public one. Returns the card sessions as they are opened.
    /// </summary>
    private async Task<List<CosmoXCardTests.SimulatedSmCard>> StartSigningAsync(SigningCoreTests.TestIdentity identity, SigningCoreTests.FakePki pki)
    {
        _cards = [new CardEntry("Test reader", CertificateSummary.FromDer(identity.Certificate))];
        var sessions = new List<CosmoXCardTests.SimulatedSmCard>();
        _connect = () =>
        {
            var sim = IdentityGuardTests.Simulator(identity.Certificate, CosmoXCardTests.SessionAfterAuthentication());
            sim.InternalAuthenticate = identity.Sign;
            lock (sessions) sessions.Add(sim);
            return new IdentityGuardTests.AuthenticatingTransport(sim, "Test reader");
        };
        await RestartWithSigningAsync(new SigningService(() => _connect(), pki.Trust));
        return sessions;
    }

    /// <summary>
    /// One document of a site's batch: the POST, with the batch's PIN session once there is one, and its result.
    /// Also the session the bridge named for this request.
    /// </summary>
    private async Task<(HttpResponseMessage Result, string Session)> BatchRequestAsync(byte[] pdf, string? session)
    {
        var body = JsonSerializer.Serialize(new { data = Convert.ToBase64String(pdf), contentType = "Pdf" });
        using var created = await _client.PostAsync("/sign/data" + (session is null ? "" : $"?use_pin_session={session}"),
            new StringContent(body, Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        var named = Assert.Single(created.Headers.GetValues("sessionId"));
        // The portal keeps the first PIN session for the rest of its batch.
        return (await _client.GetAsync(created.Headers.Location + "?keep_pin_session=1"), named);
    }

    /// <summary>What each page of a result's signed file shows, after checking that one signature covers the whole file.</summary>
    private static async Task<string[]> SignedAnnotationsAsync(HttpResponseMessage result, byte[] pdf)
    {
        Assert.True(result.IsSuccessStatusCode, result.Headers.TryGetValues("error", out var errors) ? string.Join(" ", errors) : "no result");
        using var json = JsonDocument.Parse(await result.Content.ReadAsStringAsync());
        var signed = Convert.FromBase64String(json.RootElement.GetProperty("base64File").GetString()!);
        Assert.Equal(pdf, signed[..pdf.Length]);
        // One signature over the whole file, whatever the number of stamps.
        var report = Assert.Single(Validator.ValidatePdf(signed));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        Assert.Equal(1, TestPdf.Count(TestPdf.Update(signed, pdf), "/ByteRange"));
        return TestPdf.Annotations(signed);
    }

    [Fact]
    public async Task ResultsAreReleasedOnlyToTheCreatingNativeClient()
    {
        var signer = new RecordingFileSigner();
        await RestartWithFileSignerAsync(signer);
        _consent = _ => ConsentResult.WithPin("fixture-pin");
        using var unknown = await _client.GetAsync($"/sign/data/PKCS11/{Guid.NewGuid()}/Any");
        Assert.Equal(HttpStatusCode.NotFound, unknown.StatusCode);

        _client.DefaultRequestHeaders.Remove("Origin");
        var body = JsonSerializer.Serialize(new { originalFile = Path.Combine(Path.GetTempPath(), "in.pdf"),
            signedFile = Path.Combine(Path.GetTempPath(), "out.pdf") });
        using var created = await _client.PostAsync("/sign/pdf", new StringContent(body, Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        using var browserPoll = new HttpRequestMessage(HttpMethod.Get, created.Headers.Location);
        browserPoll.Headers.Add("Sec-Fetch-Mode", "cors");
        using var rejected = await _client.SendAsync(browserPoll);
        Assert.Equal(HttpStatusCode.Forbidden, rejected.StatusCode);
        var location = Assert.IsType<Uri>(created.Headers.Location);
        Assert.True(location.IsAbsoluteUri);
        using var result = await _client.GetAsync(location);
        Assert.Equal(HttpStatusCode.OK, result.StatusCode);
    }

    [Fact]
    public async Task NativeXadesPreservesDigestPackagingAndActualHttpLocation()
    {
        var signer = new RecordingFileSigner();
        await RestartWithFileSignerAsync(signer);
        _consent = _ => ConsentResult.WithPin("fixture-pin");
        using var client = new HttpClient(new HttpClientHandler { UseProxy = false })
        { BaseAddress = new Uri($"http://127.0.0.1:{_httpPort}") };
        var input = Path.Combine(Path.GetTempPath(), "source.txt");
        var output = Path.Combine(Path.GetTempPath(), "signature.xml");
        var body = JsonSerializer.Serialize(new { filesToSign = new[] { input }, destinationFile = output,
            signFormat = "XAdES-BES", signAlgorithm = "SHA-1", type = "Embedded", eachFileSeparately = true });
        using var request = new HttpRequestMessage(HttpMethod.Post, "/sign/file")
        { Content = new StringContent(body, Encoding.UTF8, "application/json") };
        request.Headers.Host = "attacker.example:1234";
        using var created = await client.SendAsync(request);
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        Assert.Equal("http", created.Headers.Location!.Scheme);
        Assert.Equal("127.0.0.1", created.Headers.Location.Host);
        Assert.Equal(_httpPort, created.Headers.Location.Port);
        using var result = JsonDocument.Parse(await client.GetStringAsync(created.Headers.Location));
        Assert.Equal(output, result.RootElement.GetProperty("fileLocation").GetString());
        Assert.Equal("SHA-1", signer.LastRequest!.Algorithm);
        Assert.Equal(XadesPackaging.Enveloping, signer.LastRequest.Packaging);
        Assert.Equal("XAdES-BES", signer.LastRequest.Format);
    }

    [Fact]
    public async Task FilePathsCannotOverwriteInputsOrReachNetworkShares()
    {
        var signer = new RecordingFileSigner();
        await RestartWithFileSignerAsync(signer);
        _client.DefaultRequestHeaders.Remove("Origin");
        var local = Path.Combine(Path.GetTempPath(), "input.pdf");
        foreach (var (input, output) in new[] { (local, local), ("relative.pdf", local), (@"\\server\share\input.pdf", local) })
        {
            var body = JsonSerializer.Serialize(new { originalFile = input, signedFile = output });
            using var created = await _client.PostAsync("/sign/pdf", new StringContent(body, Encoding.UTF8, "application/json"));
            Assert.Equal(HttpStatusCode.BadRequest, created.StatusCode);
        }
        Assert.Equal(0, signer.Calls);
        Assert.Equal(0, _consents);
    }

    private async Task RestartWithFileSignerAsync(IBridgeFileSigner signer)
    {
        await _server.DisposeAsync();
        _server = new BridgeHost(BridgeOriginPolicy.Default, () => _identity, () => _cards,
            new SigningService(() => _connect()), request => { Interlocked.Increment(ref _consents); return _consent(request); },
            _httpPort, _client.BaseAddress!.Port, allowsLegacyDesktopClient: true, fileSigner: signer);
        await _server.StartAsync();
    }

    /// <summary>The same host around another signing service, for a test that brings its own timestamp authority.</summary>
    private async Task RestartWithSigningAsync(SigningService signing, IBridgeFileSigner? fileSigner = null)
    {
        await _server.DisposeAsync();
        _server = new BridgeHost(BridgeOriginPolicy.Default, () => _identity, () => _cards, signing,
            request => { Interlocked.Increment(ref _consents); return _consent(request); }, _httpPort, _client.BaseAddress!.Port,
            fileSigner: fileSigner);
        await _server.StartAsync();
    }

    /// <summary>ePass2003 always, SafeNet by the driver-free native route unless the MPass option is off or goes off during consent.</summary>
    [Theory]
    [InlineData(false, "on")]
    [InlineData(true, "on")]
    [InlineData(true, "off")]
    [InlineData(true, "revoked")]
    public async Task MPassTextSHA1EmbeddedXadesTSignsNativelyBehindTheSafeNetOption(bool idPrime, string option)
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var epassTokens = new List<SimulatedEPass2003>();
        var primeTokens = new List<SimulatedIDPrime>();
        var service = idPrime
            ? IDPrimeTests.Service(() => { var token = new SimulatedIDPrime(identity); primeTokens.Add(token); return token; }, identity, pki)
            : EPass2003Tests.Service(() => { var token = new SimulatedEPass2003(identity); epassTokens.Add(token); return token; }, identity, pki);
        service.ExperimentalTokens = false; // The native setting is independent of optional clients.
        service.SafeNetMpassEnabled = option != "off";
        await RestartWithSigningAsync(service);
        var selected = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = idPrime, IsEPass2003 = !idPrime };
        _cards = [new(idPrime ? SimulatedIDPrime.Name : SimulatedEPass2003.Name, selected)];
        _client.DefaultRequestHeaders.Remove("Origin");
        _client.DefaultRequestHeaders.Add("Origin", "https://mpass.gov.md");
        _consent = request =>
        {
            selected.EnsureSameCard(request.Certificate);
            Assert.Equal("mpass.gov.md", request.Requester);
            Assert.Equal("XAdES-T", request.Format);
            Assert.Equal(idPrime, request.UsesNativeMpass);
            Assert.False(request.UsesMpassSac);
            if (option == "revoked") service.SafeNetMpassEnabled = false;
            return ConsentResult.WithPin(idPrime ? SimulatedIDPrime.UserPin : EPass2003Tests.SyntheticPin);
        };
        // The native login is only offered to a host whose approval can be cancelled.
        if (idPrime) _server.AuthorizeCancellable = (request, _) => { _consents++; return _consent(request); };
        using var certificates = JsonDocument.Parse(await _client.GetStringAsync("/certificates?private_only=true"));
        var certificate = certificates.RootElement.GetProperty("certificateModel")[0];
        var challenge = "Synthetic MPass authentication challenge"u8.ToArray();
        var body = JsonSerializer.Serialize(new
        {
            algorithm = "SHA-1", certificate, signatureType = "Embedded", contentType = "Text", signFormat = "XAdES-T",
            data = Convert.ToBase64String(challenge),
        });
        using var created = await PostAsync(body);
        if (option == "off")
        {
            Assert.Equal(HttpStatusCode.BadRequest, created.StatusCode);
            Assert.Equal(0, _consents + primeTokens.Sum(token => token.PinAttempts) + identity.SignCalls + pki.TimestampRequests);
            return;
        }
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        Assert.Empty(await created.Content.ReadAsByteArrayAsync());
        var location = Assert.IsType<Uri>(created.Headers.Location);
        Assert.True(location.IsAbsoluteUri);
        using var polled = await _client.GetAsync(location);
        if (option == "revoked")
        {
            Assert.Equal(HttpStatusCode.BadRequest, polled.StatusCode);
            Assert.Equal(1, _consents);
            Assert.Equal(0, primeTokens.Sum(token => token.PinAttempts) + identity.SignCalls + pki.TimestampRequests);
            return;
        }
        Assert.Equal(HttpStatusCode.OK, polled.StatusCode);
        using var result = JsonDocument.Parse(await polled.Content.ReadAsByteArrayAsync());
        var signed = result.RootElement.GetProperty("base64File").GetBytesFromBase64();
        var report = Assert.Single(Validator.ValidateXades(signed, new Dictionary<string, byte[]>()));
        Assert.Equal("XAdES-T", report.Level);
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        var document = XDocument.Parse(Encoding.UTF8.GetString(signed));
        XNamespace ds = SignedXml.XmlDsigNamespaceUrl;
        Assert.Equal(SignedXml.XmlDsigRSASHA1Url, document.Descendants(ds + "SignatureMethod").Single().Attribute("Algorithm")!.Value);
        Assert.Contains(Convert.ToBase64String(challenge), document.Descendants(ds + "Object").Select(element => element.Value));
        Assert.Equal(1, _consents);
        Assert.Equal(1, epassTokens.Sum(token => token.PinAttempts) + primeTokens.Sum(token => token.PinAttempts));
        Assert.Equal(1, identity.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
    }

    /// <summary>The PIN remembered at an MPass login is the one document signing uses, and each reuse is approved first.</summary>
    [Fact]
    public async Task NativeMPassRemembersThePinAfterAVerifiedSignatureAndReusesItOnlyAfterApproval()
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        using var files = new SigningCoreTests.TestFiles();
        var tokens = new List<SimulatedIDPrime>();
        var service = IDPrimeTests.Service(() => { var token = new SimulatedIDPrime(identity); tokens.Add(token); return token; }, identity, pki);
        service.SafeNetMpassEnabled = true;
        await RestartWithSigningAsync(service);
        var vault = new TokenPinIdentityTests.Vault();
        var pins = new MoldSign.Desktop.TokenPinSession(vault, new MoldSign.Desktop.TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault));
        var selected = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = MoldSign.Desktop.TokenPinIdentity.FromCertificate(selected)!.Account;
        _cards = [new(SimulatedIDPrime.Name, selected)];
        _client.DefaultRequestHeaders.Remove("Origin");
        _client.DefaultRequestHeaders.Add("Origin", "https://mpass.gov.md");
        var approve = true;
        _server.AuthorizeCancellable = (request, _) =>
        {
            Assert.True(request.UsesNativeMpass && !request.UsesMpassSac);
            var approval = pins.BeginApproval(request.Certificate, usesMpassSac: request.UsesMpassSac);
            if (pins.HasSaved(request.Certificate))
                return approval.ReuseSavedAsync("fixture", _ => Task.FromResult(approve)).GetAwaiter().GetResult();
            Assert.Empty(vault.Values); // Typed, not yet accepted by the token.
            return approval.Approve(SimulatedIDPrime.UserPin, remember: true);
        };
        async Task<HttpStatusCode> LoginAsync()
        {
            using var certificates = JsonDocument.Parse(await _client.GetStringAsync("/certificates?private_only=true"));
            using var created = await PostAsync(JsonSerializer.Serialize(new
            {
                algorithm = "SHA-1", certificate = certificates.RootElement.GetProperty("certificateModel")[0], signatureType = "Embedded",
                contentType = "Text", signFormat = "XAdES-T", data = Convert.ToBase64String("Synthetic MPass challenge"u8.ToArray()),
            }));
            using var polled = await _client.GetAsync(created.Headers.Location);
            return polled.StatusCode;
        }
        Assert.Equal(HttpStatusCode.OK, await LoginAsync());
        Assert.Equal([account], vault.Values.Keys);
        Assert.Equal(0, vault.LoadCalls);
        approve = false;
        Assert.NotEqual(HttpStatusCode.OK, await LoginAsync());
        Assert.Equal((0, 1), (vault.LoadCalls, tokens.Sum(token => token.PinAttempts)));
        approve = true;
        Assert.Equal(HttpStatusCode.OK, await LoginAsync());
        Assert.Equal((1, 2, account), (vault.LoadCalls, tokens.Sum(token => token.PinAttempts), vault.LoadedAccount));
    }

    [Theory]
    [InlineData("absent", true)]
    [InlineData("null", false)]
    [InlineData("empty", false)]
    [InlineData("nested", false)]
    public async Task MPassSacUsesOneExplicitManualUserApprovalAndRejectsAnyWebsitePinField(string pinField, bool allowed)
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var service = IDPrimeTests.Service(() => new SimulatedIDPrime(identity), identity, pki);
        var backend = new MpassSacOperationTests.Backend(identity, SimulatedIDPrime.Name);
        service.SafeNetMpassEnabled = true;
        service.PrefersInstalledIDPrimeMPass = true;
        service.SyntheticMpassSac = _ => backend;
        await RestartWithSigningAsync(service);
        var selected = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        _cards = [new(SimulatedIDPrime.Name, selected)];
        _client.DefaultRequestHeaders.Remove("Origin");
        _client.DefaultRequestHeaders.Add("Origin", "https://mpass.gov.md");
        _server.AuthorizeCancellable = (request, _) =>
        {
            _consents++;
            Assert.True(request.UsesMpassSac);
            Assert.Equal("https://mpass.gov.md", request.Requester);
            Assert.Equal("XAdES-T (SHA-1)", request.Format);
            selected.EnsureSameCard(request.Certificate);
            return ConsentResult.WithPin("0000");
        };
        var input = new Dictionary<string, object?>
        {
            ["algorithm"] = "SHA-1", ["certificate"] = new { certificateBase64 = Convert.ToBase64String(identity.Certificate) },
            ["signatureType"] = "Embedded", ["contentType"] = "Text", ["signFormat"] = "XAdES-T", ["data"] = "AQID"
        };
        if (pinField == "null") input["pin"] = null;
        if (pinField == "empty") input["pin"] = "";
        if (pinField == "nested") input["untrusted"] = new { pin = (string?)null };
        using var created = await PostAsync(JsonSerializer.Serialize(input));
        if (!allowed)
        {
            Assert.Equal(HttpStatusCode.BadRequest, created.StatusCode);
            Assert.Equal(0, _consents + backend.NativeReads + backend.ProviderReads + backend.SignCalls);
            return;
        }
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        Assert.Empty(await created.Content.ReadAsByteArrayAsync());
        var location = Assert.IsType<Uri>(created.Headers.Location);
        Assert.True(location.IsAbsoluteUri);
        using var result = await _client.GetAsync(location);
        result.EnsureSuccessStatusCode();
        using var json = JsonDocument.Parse(await result.Content.ReadAsByteArrayAsync());
        var report = Assert.Single(Validator.ValidateXades(json.RootElement.GetProperty("base64File").GetBytesFromBase64(), new Dictionary<string, byte[]>()));
        Assert.True(report.SignatureValid && report.ContentIntact, report.Notes);
        Assert.Equal("XAdES-T", report.Level);
        Assert.Equal(1, _consents);
        Assert.Equal(1, backend.SignCalls);
        Assert.Equal(2, backend.NativeReads);
        Assert.Equal(2, backend.ProviderReads);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task EPass2003SelectorsMustAgreeWithTheExactLiveCertificateOnEveryRoute(bool xml)
    {
        using var pair = new SigningCoreTests.TestIdentity(withSecond: true);
        using var pki = new SigningCoreTests.FakePki(pair);
        var sessions = new List<SimulatedEPass2003>();
        var swapped = false;
        var service = EPass2003Tests.Service(() =>
        {
            var session = new SimulatedEPass2003(pair);
            if (swapped) session.Objects = new EPass2003Files(pair.Certificate);
            sessions.Add(session);
            return session;
        }, pair, pki);
        var signer = new RecordingFileSigner();
        await RestartWithSigningAsync(service, signer);
        _server.AllowsLegacyDesktopClient = true;
        var one = CertificateSummary.FromDer(pair.Certificate) with { IsEPass2003 = true };
        var two = CertificateSummary.FromDer(pair.Second!.Certificate) with { IsEPass2003 = true };
        var selected = Convert.ToBase64String(two.Der);
        var stale = Convert.ToBase64String(one.Der);
        var id = two.Sha1.ToLowerInvariant();
        _consent = request =>
        {
            two.EnsureSameCard(request.Certificate);
            return ConsentResult.WithPin(EPass2003Tests.SyntheticPin);
        };

        foreach (var route in new[] { "/sign/data", "/sign/file", "/sign/pdf" })
        {
            if (route != "/sign/data") _client.DefaultRequestHeaders.Remove("Origin");
            var path = Path.Combine(Path.GetTempPath(), "test-input.pdf");
            Task<HttpResponseMessage> Submit(string? der, string? legacyId, string? flatDer = null, string? flatId = null)
            {
                var fields = new Dictionary<string, object>();
                if (route == "/sign/data")
                {
                    fields["data"] = "PGRvYy8+";
                    fields["contentType"] = "Xml";
                    fields["signFormat"] = "XAdES-BES";
                }
                else if (route == "/sign/file") fields["filesToSign"] = new[] { path };
                else fields["originalFile"] = path;
                if (flatDer != null) fields["certificateBase64"] = flatDer;
                if (flatId != null) fields["certificateId"] = flatId;
                var certificate = new Dictionary<string, string>();
                if (der != null) certificate["certificateBase64"] = der;
                if (legacyId != null) certificate["certificateId"] = legacyId;
                if (xml)
                {
                    var document = new XElement("request", fields.Select(f => new XElement(f.Key, f.Value)),
                        new XElement("certificate", certificate.Select(f => new XElement(f.Key, f.Value))));
                    return _client.PostAsync(route, new StringContent(document.ToString(), Encoding.UTF8, "application/xml"));
                }
                fields["certificate"] = certificate;
                return _client.PostAsync(route, new StringContent(JsonSerializer.Serialize(fields), Encoding.UTF8, "application/json"));
            }
            var opened = sessions.Count;
            // A single available certificate must not become the default for a stale or ID-only selection.
            _cards = [new(SimulatedEPass2003.Name, two)];
            foreach (var (der, selector, flatDer, flatId) in new (string?, string?, string?, string?)[]
            {
                (null, id, null, null), (null, one.Sha1, null, null), (stale, null, null, null),
                ("   ", null, null, null), (null, null, "   ", null),
                (selected, one.Sha1, null, null), (selected, id, stale, null), (selected, id, null, one.Sha1),
            })
            {
                using var rejected = await Submit(der, selector, flatDer, flatId);
                Assert.Equal(HttpStatusCode.BadRequest, rejected.StatusCode);
            }
            _cards = [new(SimulatedEPass2003.Name, one), new(SimulatedEPass2003.Name, two)];
            using var ambiguous = await Submit(null, null);
            Assert.Equal(HttpStatusCode.BadRequest, ambiguous.StatusCode);
            Assert.Equal(opened, sessions.Count);
            using var created = await Submit(selected, id);
            Assert.Equal(HttpStatusCode.Created, created.StatusCode);
            using var result = await _client.GetAsync(created.Headers.Location);
            Assert.Equal(HttpStatusCode.OK, result.StatusCode);

            // The wallet still advertises both identities after the physical token changed.
            swapped = true;
            var prompts = _consents;
            using var outdated = await Submit(selected, id);
            Assert.Equal(HttpStatusCode.Created, outdated.StatusCode);
            using var refused = await _client.GetAsync(outdated.Headers.Location);
            Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
            Assert.Equal(prompts, _consents);
            Assert.Equal(0, sessions[^1].PinAttempts);
            swapped = false;
        }
        Assert.Equal(3, _consents);
        Assert.Equal(2, signer.Calls); // File routes use the recording adapter, data signs the XML in memory.
        Assert.Equal(0, pair.SignCalls);
        Assert.Equal(1, pair.Second.SignCalls);
        Assert.Equal(1, sessions.Sum(s => s.PinAttempts));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task SafeNetRequiresTheLivePinRoleAndFreshConsentEvenForAPortalBatch(bool dedicated)
    {
        using var identity = new SigningCoreTests.TestIdentity(withSecond: true);
        using var pki = new SigningCoreTests.FakePki(identity);
        var service = IDPrimeTests.Service(() => new SimulatedIDPrime(identity), identity, pki);
        var signer = new RecordingFileSigner();
        await RestartWithSigningAsync(service, signer);
        var selected = CertificateSummary.FromDer((dedicated ? identity.Second! : identity).Certificate)
            with { IsIDPrime = true, UsesSignaturePin = dedicated };
        _cards = [new(SimulatedIDPrime.Name, selected)];
        var selector = new { certificateBase64 = Convert.ToBase64String(selected.Der), certificateId = selected.Sha1 };
        _consent = request =>
        {
            selected.EnsureSameCard(request.Certificate);
            return ConsentResult.WithPin(dedicated ? IDPrimeTests.SignaturePin : IDPrimeTests.UserPin);
        };
        string Body(string algorithm, object certificate) => JsonSerializer.Serialize(new
        {
            data = "PGRvYy8+", contentType = "Xml", signFormat = "XAdES-BES", signatureType = "Embedded",
            algorithm, certificate, pin = "ignored",
        });

        using var wrongDigest = await PostAsync(Body("SHA-1", selector));
        using var idOnly = await PostAsync(Body("SHA-256", new { certificateId = selected.Sha1 }));
        Assert.Equal(HttpStatusCode.BadRequest, wrongDigest.StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, idOnly.StatusCode);
        Assert.Equal(0, _consents);

        var body = Body("SHA-256", selector);
        using var first = await PostAsync(body);
        Assert.Equal(HttpStatusCode.Created, first.StatusCode);
        var session = Assert.Single(first.Headers.GetValues("sessionId"));
        using var firstResult = await _client.GetAsync(first.Headers.Location + "?keep_pin_session=1");
        firstResult.EnsureSuccessStatusCode();
        using var next = await _client.PostAsync($"/sign/data?use_pin_session={session}",
            new StringContent(body, Encoding.UTF8, "application/json"));
        using var nextResult = await _client.GetAsync(next.Headers.Location);
        nextResult.EnsureSuccessStatusCode();
        Assert.Equal(2, _consents);
        Assert.Equal(2, (dedicated ? identity.Second! : identity).SignCalls);
        Assert.Equal(0, (dedicated ? identity : identity.Second!).SignCalls);

        // Keep the DER identical but change the role reported by the wallet. Both the portal and
        // native preflight must reject the discrepancy before asking for a PIN or opening the file.
        _cards = [new(SimulatedIDPrime.Name, selected with { UsesSignaturePin = !dedicated })];
        using var stale = await PostAsync(body);
        using var refused = await _client.GetAsync(stale.Headers.Location);
        Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
        _server.AllowsLegacyDesktopClient = true;
        _client.DefaultRequestHeaders.Remove("Origin");
        var file = JsonSerializer.Serialize(new { originalFile = Path.Combine(Path.GetTempPath(), "fixture.pdf"), certificate = selector });
        using var native = await _client.PostAsync("/sign/pdf", new StringContent(file, Encoding.UTF8, "application/json"));
        using var nativeResult = await _client.GetAsync(native.Headers.Location);
        Assert.Equal(HttpStatusCode.BadRequest, nativeResult.StatusCode);
        Assert.Equal(2, _consents);
        Assert.Equal(0, signer.Calls);
    }

    [Theory]
    [InlineData(TokenFamily.SafeNetJava)]
    [InlineData(TokenFamily.CryptoMate64)]
    public async Task InstalledClientNeedsBothOptInsAndANewDecisionForEverySignature(TokenFamily family)
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var acs = family == TokenFamily.CryptoMate64;
        var cryptoMate = new CryptoMateClientTests.Provider(identity);
        var safeNet = new SafeNetClientTests.Provider(identity);
        var service = acs ? CryptoMateClientTests.Service(identity, pki, cryptoMate)
                          : SafeNetClientTests.Service(identity, pki, safeNet);
        var reader = acs ? CryptoMateClientTests.Reader : SafeNetClientTests.Reader;
        var pin = acs ? CryptoMateClientTests.Pin : SafeNetClientTests.Pin;
        int Logins() => acs ? cryptoMate.LoginCount : safeNet.LoginCount;
        void Enable(bool enabled)
        {
            // Leave the other installed client enabled. Neither opt-in authorizes the other.
            service.CryptoMateClientEnabled = !acs || enabled;
            service.SafeNetClientEnabled = acs || enabled;
        }
        await RestartWithSigningAsync(service);
        var selected = CertificateSummary.FromDer(identity.Certificate) with { IsSafeNetClient = !acs, IsCryptoMateClient = acs };
        _cards = [new(reader, selected)];
        var der = Convert.ToBase64String(selected.Der);
        string Body(string algorithm) => JsonSerializer.Serialize(new
        {
            data = "PGRvYy8+", contentType = "Xml", signFormat = "XAdES-BES", signatureType = "Embedded",
            algorithm, certificate = new { certificateBase64 = der, certificateId = selected.Sha1 }, pin = "ignored",
        });
        var body = Body("SHA-256");
        // A stale wallet entry must expire from both discovery and signing when either opt-in changes.
        foreach (var (usb, client) in new[] { (false, true), (true, false) })
        {
            service.ExperimentalTokens = usb;
            Enable(client);
            Assert.DoesNotContain("certificateBase64", await _client.GetStringAsync("/certificates"));
            using var rejected = await PostAsync(body);
            Assert.Equal(HttpStatusCode.BadRequest, rejected.StatusCode);
        }
        Enable(true);
        Assert.Contains("certificateBase64", await _client.GetStringAsync("/certificates"));
        using var sha1 = await PostAsync(Body("SHA-1"));
        using var malformed = await PostAsync(Body("SHA--256"));
        Assert.Equal(HttpStatusCode.BadRequest, sha1.StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, malformed.StatusCode);
        Assert.Equal(0, _consents);
        Assert.Equal(0, Logins());

        _consent = request =>
        {
            selected.EnsureSameCard(request.Certificate);
            return ConsentResult.WithPin(pin);
        };
        using var first = await PostAsync(body);
        Assert.Equal(HttpStatusCode.Created, first.StatusCode);
        var session = Assert.Single(first.Headers.GetValues("sessionId"));
        using var result = await _client.GetAsync(first.Headers.Location + "?keep_pin_session=1");
        result.EnsureSuccessStatusCode();
        using var next = await _client.PostAsync($"/sign/data?use_pin_session={session}",
            new StringContent(body, Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.Created, next.StatusCode);
        using var repeated = await _client.GetAsync(next.Headers.Location);
        repeated.EnsureSuccessStatusCode();
        Assert.Equal(2, _consents);
        Assert.Equal(2, Logins());
        Assert.Equal(2, identity.SignCalls);

        // A matching DER on a different token family cannot authorize a PIN prompt.
        _cards = [new(reader, selected with { IsSafeNetClient = acs, IsCryptoMateClient = !acs })];
        using var swapped = await PostAsync(body);
        Assert.Equal(HttpStatusCode.Created, swapped.StatusCode);
        using var refused = await _client.GetAsync(swapped.Headers.Location);
        Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
        Assert.Equal(2, _consents);
        Assert.Equal(2, Logins());
        _cards = [new(reader, selected)];

        // The authorization can be revoked while the user is deciding.
        _consent = _ =>
        {
            Enable(false);
            return ConsentResult.WithPin(pin);
        };
        using var pending = await PostAsync(body);
        Assert.Equal(HttpStatusCode.Created, pending.StatusCode);
        using var cancelled = await _client.GetAsync(pending.Headers.Location);
        Assert.Equal(HttpStatusCode.BadRequest, cancelled.StatusCode);
        Assert.Equal(3, _consents);
        Assert.Equal(2, Logins());
        Assert.Equal(2, identity.SignCalls);
    }

    [Theory]
    [InlineData(TokenFamily.IdPrime)]
    [InlineData(TokenFamily.SafeNetJava)]
    [InlineData(TokenFamily.CryptoMate64)]
    public async Task PerDocumentConsentRefusesCombinedFilesAndAllowsFixedDigestPdf(TokenFamily family)
    {
        using var identity = new SigningCoreTests.TestIdentity(withSecond: true);
        using var pki = new SigningCoreTests.FakePki(identity);
        var signer = new RecordingFileSigner();
        var (service, reader, pin) = family switch
        {
            TokenFamily.CryptoMate64 => (CryptoMateClientTests.Service(identity, pki, new CryptoMateClientTests.Provider(identity)),
                CryptoMateClientTests.Reader, CryptoMateClientTests.Pin),
            TokenFamily.SafeNetJava => (SafeNetClientTests.Service(identity, pki, new SafeNetClientTests.Provider(identity)),
                SafeNetClientTests.Reader, SafeNetClientTests.Pin),
            TokenFamily.IdPrime => (IDPrimeTests.Service(() => new SimulatedIDPrime(identity), identity, pki),
                SimulatedIDPrime.Name, IDPrimeTests.SignaturePin),
            _ => throw new ArgumentOutOfRangeException(nameof(family)),
        };
        await RestartWithSigningAsync(service, signer);
        _server.AllowsLegacyDesktopClient = true;
        _client.DefaultRequestHeaders.Remove("Origin");
        var der = family == TokenFamily.CryptoMate64 ? identity.Certificate : identity.Second!.Certificate;
        var selected = CertificateSummary.FromDer(der) with
        {
            IsSafeNetClient = family == TokenFamily.SafeNetJava, IsCryptoMateClient = family == TokenFamily.CryptoMate64,
            IsIDPrime = family == TokenFamily.IdPrime, UsesSignaturePin = family == TokenFamily.IdPrime,
        };
        _cards = [new(reader, selected)];
        _consent = request =>
        {
            selected.EnsureSameCard(request.Certificate);
            return ConsentResult.WithPin(pin);
        };
        var certificate = new { certificateBase64 = Convert.ToBase64String(selected.Der) };
        var files = new[] { Path.Combine(Path.GetTempPath(), "fixture.pdf"), Path.Combine(Path.GetTempPath(), "second.pdf") };
        var combined = JsonSerializer.Serialize(new { filesToSign = files, certificate });
        using var rejected = await _client.PostAsync("/sign/file", new StringContent(combined, Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.BadRequest, rejected.StatusCode);
        Assert.Equal(0, _consents);
        Assert.Equal(0, signer.Calls);

        var pdf = JsonSerializer.Serialize(new { originalFile = files[0], certificate, algorithm = "SHA-1" });
        using var accepted = await _client.PostAsync("/sign/pdf", new StringContent(pdf, Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.Created, accepted.StatusCode);
        using var result = await _client.GetAsync(accepted.Headers.Location);
        result.EnsureSuccessStatusCode();
        Assert.Equal(1, _consents);
        Assert.Equal(1, signer.Calls);
        Assert.True(signer.ConsentAccepted);
        Assert.True(signer.LastRequest!.Pdf);
    }

    private sealed class RecordingFileSigner : IBridgeFileSigner
    {
        public int Calls { get; private set; }
        public bool ConsentAccepted { get; private set; }
        public BridgeFileSigningRequest? LastRequest { get; private set; }
        public string Sign(BridgeFileSigningRequest request, CardEntry card, ConsentProvider consent)
        {
            Calls++;
            LastRequest = request;
            ConsentAccepted = !consent(new ConsentRequest { Requester = "MoldSign Desktop Suite", Documents = request.Files,
                Format = request.Format, Certificate = card.Certificate }).IsCancelled;
            return request.Destination;
        }
    }

    [Fact]
    public async Task HttpsListsTheActualWalletCertificates()
    {
        Assert.True(_server.HasTls);
        using var response = await _client.GetAsync("/certificates?private_only=true");
        response.EnsureSuccessStatusCode();
        using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        var certificate = Assert.Single(json.RootElement.GetProperty("certificateModel").EnumerateArray());
        Assert.Equal(Convert.ToBase64String(_certificate.RawData), certificate.GetProperty("certificateBase64").GetString());
        Assert.False(certificate.GetProperty("authority").GetBoolean());
        Assert.True(certificate.GetProperty("privateKeyPresent").GetBoolean());
        var subject = certificate.GetProperty("subjectDN").GetString()!;
        Assert.Contains("CN=localhost.cts.md", subject.Split(','));
        Assert.All(subject.Split(','), attribute => Assert.Equal(attribute.TrimStart(), attribute));
        Assert.DoesNotContain(", ", certificate.GetProperty("issuerDN").GetString()!);
        Assert.Equal(0, _consents);
        using var trailingSlash = await _client.GetAsync("/certificates/");
        trailingSlash.EnsureSuccessStatusCode();
        _cards = [];
        using var empty = JsonDocument.Parse(await _client.GetStringAsync("/certificates"));
        Assert.Empty(empty.RootElement.GetProperty("certificateModel").EnumerateArray());
    }

    [Fact]
    public async Task ARomanianCardIsNeverListedAndARequestNamingItEndsBeforeConsent()
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP384);
        var request = new CertificateRequest("CN=Synthetic CEI", key, HashAlgorithmName.SHA384);
        using var issued = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        var romanian = new CardEntry("Other reader", CertificateSummary.FromDer(issued.RawData));
        Assert.True(romanian.Certificate.IsRomanianCEI);
        var moldovan = _cards[0];
        var connections = 0;
        _connect = () => { connections++; throw new IOException("No card is opened"); };

        // Beside a Moldovan card: the page sees the Moldovan card alone.
        _cards = [romanian, moldovan];
        using (var json = JsonDocument.Parse(await _client.GetStringAsync("/certificates")))
        {
            var listed = Assert.Single(json.RootElement.GetProperty("certificateModel").EnumerateArray());
            Assert.Equal(Convert.ToBase64String(moldovan.Certificate.Der), listed.GetProperty("certificateBase64").GetString());
        }
        var named = Convert.ToBase64String(romanian.Certificate.Der);
        foreach (var body in new[]
                 {
                     """{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","certificate":{"certificateBase64":"NAMED"}}"""
                         .Replace("NAMED", named),
                     """{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","certificate":{"certificateId":"NAMED"}}"""
                         .Replace("NAMED", romanian.Certificate.Sha1),
                 })
        {
            using var refused = await PostAsync(body);
            Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
        }

        // Alone: no identity for the page, and a request without a name finds none either.
        _cards = [romanian];
        using (var json = JsonDocument.Parse(await _client.GetStringAsync("/certificates")))
            Assert.Empty(json.RootElement.GetProperty("certificateModel").EnumerateArray());
        using var unnamed = await PostAsync("""{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES"}""");
        Assert.Equal(HttpStatusCode.BadRequest, unnamed.StatusCode);
        Assert.Equal(0, _consents + connections);
    }

    [Fact]
    public async Task OriginGateAndPrivateNetworkPreflightApplyToHttps()
    {
        using var preflight = new HttpRequestMessage(HttpMethod.Options, "/sign/data");
        using var accepted = await _client.SendAsync(preflight);
        Assert.Equal(HttpStatusCode.OK, accepted.StatusCode);
        Assert.Equal("true", Assert.Single(accepted.Headers.GetValues("Access-Control-Allow-Private-Network")));
        using var request = new HttpRequestMessage(HttpMethod.Get, "/certificates");
        request.Headers.Add("Origin", "https://evil.example");
        request.Headers.Add("moldSign", "DesktopSuiteClient");
        using var rejected = await _client.SendAsync(request);
        Assert.Equal(HttpStatusCode.Forbidden, rejected.StatusCode);
        Assert.False(rejected.Headers.Contains("Access-Control-Allow-Origin"));
    }

    [Fact]
    public async Task PortalGetsEmptyCreatedThenOneLongPollNotRedirects()
    {
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var release = new ManualResetEventSlim();
        _connect = () =>
        {
            entered.TrySetResult();
            // The test controls completion. A separate short deadline here races the
            // HTTP client's continuation under load and changes the expected error.
            release.Wait();
            throw new IOException("Test transport unavailable");
        };
        Task<HttpResponseMessage> poll;
        Uri location;
        try
        {
            using var created = await PostAsync("""{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","certificate":{"certificateBase64":""}}""");
            Assert.Equal(HttpStatusCode.Created, created.StatusCode);
            Assert.Empty(await created.Content.ReadAsByteArrayAsync());
            Assert.NotNull(created.Headers.Location);
            Assert.True(created.Headers.Location.IsAbsoluteUri);
            Assert.Contains("/sign/data/PKCS11/", created.Headers.Location.AbsolutePath);
            location = created.Headers.Location;
            poll = _client.GetAsync(location);
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(30));
            await Task.Delay(100);
            Assert.False(poll.IsCompleted);
        }
        finally { release.Set(); }
        using var result = await poll;
        Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
        Assert.Contains("Test transport unavailable", Assert.Single(result.Headers.GetValues("error")));
        using var repeated = await _client.GetAsync(location);
        Assert.Equal(HttpStatusCode.NotFound, repeated.StatusCode);
    }

    [Fact]
    public async Task MalformedRequestsAndUnavailableCardDoNotKillTheHost()
    {
        foreach (var body in new[] { "{", """{"data":true}""", """{"data":"%%%"}""",
                     """{"data":"PGRvYy8+","certificate":{"certificateBase64":"not-base64"}}""" })
        {
            using var response = await PostAsync(body);
            Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        }
        _cards = [];
        using var missingCard = await PostAsync("""{"data":"PGRvYy8+"}""");
        Assert.Equal(HttpStatusCode.BadRequest, missingCard.StatusCode);
        using var stillRunning = await _client.GetAsync("/certificates");
        Assert.True(stillRunning.IsSuccessStatusCode);
        Assert.Equal(0, _consents);
    }

    [Fact]
    public async Task JerseyXmlRequestUsesTheSameAsyncProtocol()
    {
        using var created = await _client.PostAsync("/sign/data", new StringContent(
            "<input><data>PGRvYy8+</data><contentType>Xml</contentType><signFormat>XAdES-BES</signFormat>" +
            "<certificate><certificateBase64></certificateBase64></certificate></input>", Encoding.UTF8, "application/xml"));
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        using var result = await _client.GetAsync(created.Headers.Location);
        Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
    }

    [Fact]
    public async Task MissingIdentityDoesNotSilentlyStartHttpOnly()
    {
        await using var missing = new BridgeHost(BridgeOriginPolicy.Default, () => _identity + ".missing", () => [],
            new SigningService(() => _connect()), _ => ConsentResult.Cancelled, FreePort(), FreePort());
        await Assert.ThrowsAsync<FileNotFoundException>(() => missing.StartAsync());
        Assert.False(missing.IsRunning);
    }

    [Fact]
    public async Task RealSimulatedSignatureAndBatchReuseAreBoundToOrigin()
    {
        using var identity = new SigningCoreTests.TestIdentity();
        _cards = [new CardEntry("Test reader", CertificateSummary.FromDer(identity.Certificate))];
        _connect = () =>
        {
            var sim = IdentityGuardTests.Simulator(identity.Certificate, CosmoXCardTests.SessionAfterAuthentication());
            sim.InternalAuthenticate = identity.Sign;
            return new IdentityGuardTests.AuthenticatingTransport(sim, "Test reader");
        };
        _consent = _ => ConsentResult.WithPin("1234");
        const string body = """{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded","pin":"9999"}""";
        using var first = await PostAsync(body);
        Assert.Equal(HttpStatusCode.Created, first.StatusCode);
        var id = Assert.Single(first.Headers.GetValues("sessionId"));
        using var firstResult = await _client.GetAsync(first.Headers.Location + "?keep_pin_session=1");
        firstResult.EnsureSuccessStatusCode();
        using (var result = JsonDocument.Parse(await firstResult.Content.ReadAsStringAsync()))
        {
            var document = new XmlDocument { PreserveWhitespace = true, XmlResolver = null };
            document.LoadXml(Encoding.UTF8.GetString(Convert.FromBase64String(
                result.RootElement.GetProperty("base64File").GetString()!)));
            var signature = (XmlElement)document.GetElementsByTagName("Signature", SignedXml.XmlDsigNamespaceUrl)[0]!;
            var verifier = new SignedXml(document);
            verifier.LoadXml(signature);
            using var certificate = X509CertificateLoader.LoadCertificate(identity.Certificate);
            using var publicKey = certificate.GetRSAPublicKey()!;
            Assert.True(verifier.CheckSignature(publicKey));
        }
        using var second = await _client.PostAsync($"/sign/data?use_pin_session={id}",
            new StringContent(body, Encoding.UTF8, "application/json"));
        using var secondResult = await _client.GetAsync(second.Headers.Location);
        secondResult.EnsureSuccessStatusCode();
        Assert.Equal(1, _consents);

        using var foreignRequest = new HttpRequestMessage(HttpMethod.Post, $"/sign/data?use_pin_session={id}");
        foreignRequest.Headers.Add("Origin", "https://mpass.gov.md");
        foreignRequest.Content = new StringContent(body, Encoding.UTF8, "application/json");
        using var foreign = await _client.SendAsync(foreignRequest);
        using var foreignPoll = new HttpRequestMessage(HttpMethod.Get, foreign.Headers.Location);
        foreignPoll.Headers.Add("Origin", "https://mpass.gov.md");
        using var foreignResult = await _client.SendAsync(foreignPoll);
        foreignResult.EnsureSuccessStatusCode();
        Assert.Equal(2, _consents);
    }

    [Fact]
    public async Task SwappedCardCannotReceiveTheSelectedCardsPin()
    {
        using var selected = new SigningCoreTests.TestIdentity();
        using var swapped = new SigningCoreTests.TestIdentity();
        _cards = [new CardEntry("Test reader", CertificateSummary.FromDer(selected.Certificate))];
        var sim = IdentityGuardTests.Simulator(swapped.Certificate, CosmoXCardTests.SessionAfterAuthentication());
        sim.InternalAuthenticate = swapped.Sign;
        _connect = () => new IdentityGuardTests.AuthenticatingTransport(sim, "Test reader");
        _consent = _ => ConsentResult.WithPin("1234");
        using var created = await PostAsync("""{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES"}""");
        using var result = await _client.GetAsync(created.Headers.Location);
        Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
        Assert.Equal(0, _consents);
        Assert.DoesNotContain(sim.Commands, command => command.Length > 1 && command[1] == 0x20);
    }

    // The card at a paired phone (PS-08, spec/phone-signer.md §5).

    [Fact]
    public async Task PhoneCardIsTheOnlyCardAPageSeesAndItSignsWithNothingAskedHere()
    {
        using var phone = new SigningCoreTests.TestIdentity();
        var asked = new List<(byte[] DigestInfo, BridgeRemoteRequest Request)>();
        _server.RemoteCard = () => new BridgeRemoteCard(CertificateSummary.FromDer(phone.Certificate), (digestInfo, request) =>
        {
            lock (asked) asked.Add((digestInfo, request));
            return phone.Sign(digestInfo);
        });
        var (outcomes, reported) = ObserveOutcomes(4);

        // The card in the reader is not offered beside the phone's.
        var listed = await _client.GetStringAsync("/certificates");
        Assert.Contains(Convert.ToBase64String(phone.Certificate), listed);
        Assert.DoesNotContain(Convert.ToBase64String(_certificate.RawData), listed);

        const string body = """{"data":"PGRvYz4xPC9kb2M+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded","algorithm":"SHA-1"}""";
        using var first = await PostAsync(body);
        Assert.Equal(HttpStatusCode.Created, first.StatusCode);
        var id = Assert.Single(first.Headers.GetValues("sessionId"));
        using var firstResult = await _client.GetAsync(first.Headers.Location + "?keep_pin_session=1");
        firstResult.EnsureSuccessStatusCode();
        using (var result = JsonDocument.Parse(await firstResult.Content.ReadAsStringAsync()))
        {
            var xml = Convert.FromBase64String(result.RootElement.GetProperty("base64File").GetString()!);
            var report = Assert.Single(Validator.ValidateXades(xml, new Dictionary<string, byte[]>()));
            Assert.True(report.SignatureValid && report.ContentIntact);
        }
        // The phone hears the site, a name for the unnamed content and the batch; the digest is the SHA-1 form the
        // portal's XAdES needs.
        Assert.Equal(new BridgeRemoteRequest("https://msign.gov.md", "XAdES-BES", id), asked[0].Request);
        Assert.Equal("3021300906052B0E03021A05000414", Convert.ToHexString(asked[0].DigestInfo.AsSpan(0, 15)));

        // The next document of the portal's batch: the same batch, so the phone asks nothing again.
        using var second = await _client.PostAsync($"/sign/data?use_pin_session={id}", new StringContent(body, Encoding.UTF8, "application/json"));
        var secondId = Assert.Single(second.Headers.GetValues("sessionId"));
        using var secondResult = await _client.GetAsync(second.Headers.Location);
        secondResult.EnsureSuccessStatusCode();
        Assert.Equal(id, asked[1].Request.Batch);
        // That poll did not keep the batch: the document after it starts a new one.
        using var third = await _client.PostAsync($"/sign/data?use_pin_session={secondId}", new StringContent(body, Encoding.UTF8, "application/json"));
        using var thirdResult = await _client.GetAsync(third.Headers.Location);
        thirdResult.EnsureSuccessStatusCode();
        Assert.Equal(Assert.Single(third.Headers.GetValues("sessionId")), asked[2].Request.Batch);

        // Another origin cannot ride on the batch with a session id it learned.
        using var foreignRequest = new HttpRequestMessage(HttpMethod.Post, $"/sign/data?use_pin_session={id}");
        foreignRequest.Headers.Add("Origin", "https://mpass.gov.md");
        foreignRequest.Content = new StringContent(body, Encoding.UTF8, "application/json");
        using var foreign = await _client.SendAsync(foreignRequest);
        using var foreignPoll = new HttpRequestMessage(HttpMethod.Get, foreign.Headers.Location);
        foreignPoll.Headers.Add("Origin", "https://mpass.gov.md");
        using var foreignResult = await _client.SendAsync(foreignPoll);
        foreignResult.EnsureSuccessStatusCode();
        Assert.NotEqual(id, asked[3].Request.Batch);
        Assert.Equal("https://mpass.gov.md", asked[3].Request.Origin);

        // Nothing was asked on this computer and no reader was opened (the test transport throws); the app hears
        // whose card signed.
        Assert.Equal(0, _consents);
        await reported.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.Equal(4, outcomes.Count);
        Assert.All(outcomes, outcome => Assert.True(outcome.Remote && outcome.Error is null));
    }

    [Fact]
    public async Task PhoneThatCannotBeAskedIsNamedAndNoReaderCardStandsIn()
    {
        using var phone = new SigningCoreTests.TestIdentity();
        using var other = new SigningCoreTests.TestIdentity();
        Exception? unreachable = new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost);
        Exception? answer = null;
        Func<byte[], byte[]> signer = phone.Sign;
        var asked = 0;
        _server.RemoteErrorMessage = PhoneBridgeCard.Message;
        _server.RemoteCard = () => unreachable is { } away ? throw away
            : new BridgeRemoteCard(CertificateSummary.FromDer(phone.Certificate), (digestInfo, _) =>
            {
                Interlocked.Increment(ref asked);
                return answer is { } failure ? throw failure : signer(digestInfo);
            });
        var (outcomes, reported) = ObserveOutcomes(1);
        const string body = """{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded"}""";

        // The phone is chosen but away: no card is listed, the reader's neither, and a request says why.
        Assert.DoesNotContain("certificateBase64", await _client.GetStringAsync("/certificates"));
        using (var away = await PostAsync(body))
        {
            Assert.Equal(HttpStatusCode.BadRequest, away.StatusCode);
            Assert.Equal("The phone that holds the card is not connected", Assert.Single(away.Headers.GetValues("error")));
        }
        unreachable = null;

        // A PIN mistyped on the phone: the app is told it was the phone's card, so it keeps its own saved PIN.
        answer = new PhoneSignerException(PhoneSignerFailureCode.WrongPin, 2).ToCardError();
        using (var created = await PostAsync(body))
        using (var result = await _client.GetAsync(created.Headers.Location))
        {
            Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
            await reported.WaitAsync(TimeSpan.FromSeconds(10));
            var outcome = Assert.Single(outcomes);
            Assert.True(outcome.Remote);
            Assert.Equal(CardErrorKind.WrongPin, Assert.IsType<CardException>(outcome.Error).Kind);
        }
        answer = new PhoneSignerException(PhoneSignerFailureCode.Busy);
        using (var created = await PostAsync(body))
        using (var result = await _client.GetAsync(created.Headers.Location))
            Assert.Equal("The phone is busy with another card operation", Assert.Single(result.Headers.GetValues("error")));
        answer = null;

        // A signature that is not the announced card's never becomes a document.
        signer = other.Sign;
        using (var created = await PostAsync(body))
        using (var result = await _client.GetAsync(created.Headers.Location))
        {
            Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
            Assert.DoesNotContain("base64File", await result.Content.ReadAsStringAsync());
        }
        signer = phone.Sign;

        // The page names the card in the reader, seen before the owner chose the phone: neither card is asked.
        var before = asked;
        var readerCard = JsonSerializer.Serialize(new
        {
            data = "PGRvYy8+", contentType = "Xml", signFormat = "XAdES-BES",
            certificate = new { certificateBase64 = Convert.ToBase64String(_certificate.RawData) },
        });
        using (var refused = await PostAsync(readerCard))
            Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
        Assert.Equal(before, asked);
        Assert.Equal(0, _consents);
    }

    // The HTTP result is released before the worker notifies the app. The poll can win that race.
    private (ConcurrentQueue<BridgeOutcome> Outcomes, Task Reported) ObserveOutcomes(int expected)
    {
        var outcomes = new ConcurrentQueue<BridgeOutcome>();
        var reported = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _server.Completed += (_, outcome) =>
        {
            outcomes.Enqueue(outcome);
            if (outcomes.Count >= expected) reported.TrySetResult();
        };
        return (outcomes, reported.Task);
    }

    private Task<HttpResponseMessage> PostAsync(string body) =>
        _client.PostAsync("/sign/data", new StringContent(body, Encoding.UTF8, "application/json"));

    private static int FreePort()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port;
    }
}
