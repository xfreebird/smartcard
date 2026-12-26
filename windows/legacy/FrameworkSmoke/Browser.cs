using System.Globalization;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using MoldSign.Core;
using Org.BouncyCastle.Pkcs;
using Org.BouncyCastle.Security;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // --browser bypasses all the other smoke checks and the installed user's
    // settings. In particular, the public host constructor discovers PC/SC
    // readers and must never be used in this fixture, even with a fake service.
    private static int CheckBrowser()
    {
        try
        {
            TextCatalog.Use("en");
            CheckPdf(desktop: false, browser: true);
            Console.WriteLine("BROWSER PASS CORS REFUSALS ABSOLUTE_201 HELD_POLL CANCEL MANUAL FRESH_CONSENT REPLAY_DENIED PDF_CMS TIMESTAMP_IMPRINT");
            return 0;
        }
        catch (Exception)
        {
            Console.Error.WriteLine("BROWSER FAIL");
            return 1;
        }
    }

    private static void RunBrowser(LegacySigningService service, byte[] pdf, Action<byte[]> verify)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        var title = "eSemnBun · Offline browser check";
        var status = Ui.Text("Open http://localhost/esemnbun in Firefox and choose Run check.", 15);
        var owner = new Window
        {
            Title = title, Width = 540, SizeToContent = SizeToContent.Height,
            Background = Ui.Canvas, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Content = new Border { Padding = new Thickness(24), Child = Ui.Stack(
                Ui.Text(title, 20, bold: true), status,
                Ui.Text("Only a simulated signer and PDF are available. Never use a personal PIN.", 14, Ui.Muted)) }
        };
        var check = new BrowserCheck(owner, status, pdf, verify);
        using var bridge = check.StartBridge(service);
        // The vendor allows the exact origin http://localhost, with no custom
        // port. Bind IPv4 loopback only. Never take over another server's port.
        var page = new TcpListener(IPAddress.Loopback, 80) { ExclusiveAddressUse = true };
        try
        {
            page.Start(4);
            var endpoint = "http://127.0.0.1:" + bridge.HttpPort.ToString(CultureInfo.InvariantCulture);
            check.ProbeRefusals(endpoint);
            using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(8));
            using var registration = deadline.Token.Register(() => check.End(false));
            owner.Loaded += (_, _) =>
            {
                Console.WriteLine("BROWSER READY http://localhost/esemnbun");
                _ = Task.Run(() => check.ServeAsync(page, endpoint));
            };
            app.Run(owner);
            Require(check.Passed, "browser completion");
        }
        finally
        {
            page.Stop();
            bridge.Stop();
        }
    }

    private sealed class BrowserCheck(Window owner, TextBlock status, byte[] pdf, Action<byte[]> verify)
    {
        private const string Origin = "http://localhost";
        private readonly string _nonce = Guid.NewGuid().ToString("N");
        private readonly ManualResetEventSlim[] _polls = [new(), new(), new()];
        private int _approvals, _completed, _ended, _served;
        internal bool Passed { get; private set; }

        internal void End(bool passed)
        {
            if (Interlocked.Exchange(ref _ended, 1) != 0 || owner.Dispatcher.HasShutdownStarted) return;
            owner.Dispatcher.BeginInvoke(new Action(() =>
            {
                Passed = passed;
                owner.Close();
            }));
        }

        internal LegacyBridgeHost StartBridge(LegacySigningService service)
        {
            // Generate a disposable TLS identity. Firefox exercises HTTP on a
            // separate random loopback port. No trust exception or TLS override.
            var identity = Issue(11, "Loopback", false, dns: LegacyBridgeIdentity.Host);
            var store = new Pkcs12StoreBuilder().Build();
            store.SetKeyEntry("loopback", new AsymmetricKeyEntry(identity.Key.Private),
                [new X509CertificateEntry(identity.Cert)]);
            var password = Guid.NewGuid().ToString("N");
            var path = Path.Combine(Path.GetTempPath(), Path.GetRandomFileName());
            var created = false;
            var selected = service.Certificates(Reader.Name).Single();
            Require(service.PinVault == null && selected.Reader == Reader.Name, "fixture signer");
            using var sha = System.Security.Cryptography.SHA256.Create();
            var expected = $"PAdES-T · {pdf.Length} B · SHA-256 " + Hex.Encode(sha.ComputeHash(pdf));
            var bridge = new LegacyBridgeHost(service, (_, _, _, _) => null, () => [selected], path, password);
            bridge.ApproveCancellable = (card, origin, description, options, token) =>
            {
                if (origin != Origin || card.Sha256 != selected.Sha256 || card.Reader != Reader.Name ||
                    options.Format != LegacySignatureFormat.PadesT || description != expected) return null;
                var step = Interlocked.Increment(ref _approvals);
                if (step > 3 || !_polls[step - 1].Wait(TimeSpan.FromSeconds(45), token)) return null;
                return owner.Dispatcher.Invoke(() =>
                {
                    if (token.IsCancellationRequested || !owner.IsVisible) return null;
                    status.Text = step == 2 ? "Enter the test word demo, then sign." : "Cancel this request.";
                    Console.WriteLine(step == 2 ? "BROWSER APPROVAL 2 MANUAL" :
                        step == 1 ? "BROWSER APPROVAL 1 CANCEL" : "BROWSER APPROVAL 3 CANCEL");
                    owner.Activate();
                    var result = ApprovalWindow.Request(owner, card, [new LegacyBatchItem(description, options)],
                        $"Offline test {step}/3. {status.Text} Never use a personal PIN.", origin,
                        vault: null, cancellation: token);
                    status.Text = "Waiting for the browser to check the response…";
                    if (step != 2 && result != null) { End(false); return null; }
                    if (step == 2 && result != "demo") { End(false); return null; }
                    Interlocked.Increment(ref _completed);
                    return result;
                });
            };
            try
            {
                using (var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    created = true;
                    store.Save(stream, password.ToCharArray(), new SecureRandom());
                }
                bridge.Start();
                Require(bridge.IsRunning && bridge.HasTls && bridge.NativeFolder == null, "private bridge");
                return bridge;
            }
            catch { bridge.Dispose(); throw; }
            finally { if (created) File.Delete(path); }
        }

        internal void ProbeRefusals(string endpoint)
        {
            // No system proxy, DNS, redirects, or web traffic outside loopback.
            using var client = new HttpClient(new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false })
                { Timeout = TimeSpan.FromSeconds(20) };
            using var denied = new HttpRequestMessage(HttpMethod.Get, endpoint + "/certificates");
            denied.Headers.Add("Origin", "https://blocked.invalid");
            denied.Headers.Add("moldSign", "DesktopSuiteClient");
            using var blocked = client.SendAsync(denied).GetAwaiter().GetResult();
            Require(blocked.StatusCode == HttpStatusCode.Forbidden &&
                !blocked.Headers.Contains("Access-Control-Allow-Origin"), "origin refusal");
            using var probe = new HttpRequestMessage(HttpMethod.Options, endpoint + "/sign/data");
            probe.Headers.Add("Origin", Origin);
            probe.Headers.Add("Access-Control-Request-Method", "POST");
            probe.Headers.Add("Access-Control-Request-Private-Network", "true");
            using var allowed = client.SendAsync(probe).GetAwaiter().GetResult();
            Require(allowed.StatusCode == HttpStatusCode.OK &&
                allowed.Headers.GetValues("Access-Control-Allow-Origin").Single() == Origin &&
                allowed.Headers.GetValues("Access-Control-Allow-Private-Network").Single() == "true",
                "browser preflight");
        }

        internal async Task ServeAsync(TcpListener page, string endpoint)
        {
            var slots = new SemaphoreSlim(6);
            try
            {
                while (Volatile.Read(ref _ended) == 0)
                {
                    await slots.WaitAsync();
                    var incoming = await page.AcceptTcpClientAsync();
                    _ = Task.Run(() =>
                    {
                        using var client = incoming;
                        try
                        {
                            client.ReceiveTimeout = client.SendTimeout = 10000;
                            using var stream = client.GetStream();
                            Handle(stream, endpoint);
                        }
                        catch (Exception) { /* Ignore abandoned speculative browser connections. */ }
                        finally { slots.Release(); }
                    });
                }
            }
            catch (Exception) { End(false); }
        }

        private void Handle(NetworkStream stream, string endpoint)
        {
            var request = BridgeWire.ReadHead(stream);
            var headers = request.Headers;
            if (!headers.TryGetValue("Host", out var host) || host is not ("localhost" or "localhost:80"))
            {
                BridgeWire.Write(stream, 403, []);
                return;
            }
            if (request.Method == "GET" && request.Path == "/esemnbun" && !headers.ContainsKey("Referer") &&
                !headers.ContainsKey("Origin") && Interlocked.Exchange(ref _served, 1) == 0)
            {
                var bytes = Encoding.UTF8.GetBytes(Html.Replace("$ENDPOINT", endpoint).Replace("$NONCE", _nonce)
                    .Replace("$PDF", Convert.ToBase64String(pdf)));
                var head = Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nConnection: close\r\nCache-Control: no-store\r\n" +
                    "Content-Type: text/html; charset=utf-8\r\nX-Content-Type-Options: nosniff\r\n" +
                    "Content-Security-Policy: default-src 'none'; base-uri 'none'; frame-ancestors 'none'; " +
                    $"connect-src 'self' {endpoint}; style-src 'unsafe-inline'; script-src 'nonce-{_nonce}'\r\n" +
                    "Content-Length: " + bytes.Length.ToString(CultureInfo.InvariantCulture) + "\r\n\r\n");
                stream.Write(head, 0, head.Length);
                stream.Write(bytes, 0, bytes.Length);
                return;
            }
            if (request.Method != "POST" || !headers.TryGetValue("Origin", out var origin) || origin != Origin ||
                !headers.TryGetValue("X-Fixture", out var secret) || secret != _nonce)
            {
                BridgeWire.Write(stream, 403, []);
                return;
            }

            try
            {
                var completed = Volatile.Read(ref _completed);
                if (completed < 3 && request.Path == "/held/" + (completed + 1) && request.BodyLength == 0 &&
                    !_polls[completed].IsSet)
                {
                    // The first GET is held while a simultaneous GET receives
                    // 404. Only now may the worker show its approval dialog.
                    _polls[completed].Set();
                    BridgeWire.Write(stream, 204, []);
                    return;
                }
                if (request.Path != "/verify" || completed != 3 || Volatile.Read(ref _approvals) != 3 ||
                    request.BodyLength < pdf.Length || request.BodyLength > pdf.Length + 128 * 1024)
                    throw new InvalidDataException();
                using var input = new BinaryReader(stream, Encoding.UTF8, leaveOpen: true);
                var signed = input.ReadBytes(request.BodyLength);
                if (signed.Length != request.BodyLength) throw new EndOfStreamException();
                verify(signed);
                BridgeWire.Write(stream, 204, []);
                End(true);
            }
            catch (Exception)
            {
                End(false);
                BridgeWire.Write(stream, 400, []);
            }
        }

        // The browser sends synthetic bytes only. It never sees a PIN or a user
        // file. Two distinct URLs prevent browsers from coalescing the poll.
        private const string Html = """
            <!doctype html>
            <html lang="en"><meta charset="utf-8">
            <title>eSemnBun browser check</title>
            <style>
              body{max-width:38rem;margin:3rem auto;padding:1rem;background:#f3f6fb;color:#122442;font:17px/1.5 "Segoe UI",sans-serif}
              button{padding:.65em 1.3em;border:0;border-radius:8px;background:#174895;color:white;font:inherit}
              button:disabled{opacity:.65} #state{font-weight:600}
            </style>
            <h1>eSemnBun · Offline browser check</h1>
            <p>Only a simulated signer and sample PDF are used. Never enter a personal PIN.</p>
            <ol><li>Cancel the first request.</li><li>Enter the test word <b>demo</b> and sign.</li>
              <li>Cancel the final request to confirm that another approval is required.</li></ol>
            <button id="run" autofocus>Run check</button>
            <p role="status" id="state">Ready</p>
            <script nonce="$NONCE">
              const bridge = "$ENDPOINT", state = document.getElementById("state");
              function assert(ok) { if (!ok) throw Error(); }
              const fixture = (path, body = "") => fetch(path, {
                method:"POST", headers:{"X-Fixture":"$NONCE"}, body
              });
              const send = (query, certificate) => fetch(bridge + "/sign/data" + query, {
                method:"POST", headers:{"Content-Type":"application/json"}, redirect:"error",
                body:JSON.stringify({contentType:"Pdf", signFormat:"PAdES-T", algorithm:"SHA-1",
                  data:"$PDF", certificate, pin:"ignored-fixture-value"})
              });
              async function run() {
                state.textContent = "Checking certificate discovery and refusal of incomplete selectors…";
                const list = await fetch(bridge + "/certificates?private_only=true", {redirect:"error"});
                assert(list.status === 200 && list.headers.get("Cache-Control") === "no-store");
                const cards = (await list.json()).certificateModel;
                assert(cards.length === 1 && cards[0].certificateBase64 && cards[0].certificateId);
                const weak = await send("", {certificateId:cards[0].certificateId});
                assert(weak.status === 400 && !weak.headers.has("Location"));
                let session, signed;
                for (let step = 1; step <= 3; step++) {
                  state.textContent = step === 2 ? "2 of 3 · Enter demo in the app and sign." :
                    step + " of 3 · Cancel this request in the app.";
                  const query = step === 3 ? "?use_pin_session=" + encodeURIComponent(session) : "";
                  const submitted = await send(query, cards[0]);
                  const id = submitted.headers.get("sessionId"), location = submitted.headers.get("Location");
                  assert(submitted.status === 201 && id && await submitted.text() === "");
                  assert(location === bridge + "/sign/data/PKCS11/" + id + "/Any");
                  const poll = n => fetch(location + "?keep_pin_session=1&probe=" + n, {redirect:"error"})
                    .then(response => ({n, response}));
                  const pending = [poll(0), poll(1)];
                  const duplicate = await Promise.race(pending);
                  assert(duplicate.response.status === 404);
                  assert((await fixture("/held/" + step)).status === 204);
                  const result = (await pending[1 - duplicate.n]).response;
                  if (step === 2) {
                    assert(result.status === 200);
                    session = id;
                    signed = Uint8Array.from(atob((await result.json()).base64File), c => c.charCodeAt(0));
                  } else {
                    assert(result.status === 400 && result.headers.has("error") && await result.text() === "");
                  }
                  assert((await fetch(location, {redirect:"error"})).status === 404);
                }
                state.textContent = "Checking the signed PDF and timestamp imprint…";
                assert((await fixture("/verify", signed)).status === 204);
                state.textContent = "PASS · The PDF signature and timestamp imprint match. Both cancellations were respected.";
              }
              document.getElementById("run").onclick = async function() {
                this.disabled = true;
                try { await run(); }
                catch {
                  state.textContent = "FAIL · " + state.textContent;
                  try { await fixture("/failed"); } catch {}
                }
              };
            </script></html>
            """;
    }
}
