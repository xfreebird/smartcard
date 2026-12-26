using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class ParityBridgeTests
{
    [Theory]
    [InlineData("busy")]
    [InlineData("interrupted")]
    [InlineData("switched")]
    public async Task A_refused_or_invalidated_job_does_not_open_the_signing_reader(string reason)
    {
        await Discover(true);
        var opened = _tokens.Count;
        var begun = 0;
        var released = 0;
        var ended = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _host.TryBeginRequest = () =>
        {
            begun++;
            if (reason == "interrupted") throw new OperationCanceledException();
            if (reason == "busy") return false;
            _host.PhoneSource = () => null;
            return true;
        };
        _host.EndRequest = () => { released++; ended.TrySetResult(); };
        using var forbidden = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), Blocked, Pdf(_signer));
        Assert.Equal(HttpStatusCode.Forbidden, forbidden.StatusCode);
        using var wrong = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"),
            content: Pdf(_signer, Id(_signer.Second!)));
        Assert.Equal(HttpStatusCode.BadRequest, wrong.StatusCode);
        Assert.Equal(0, begun);

        var location = await Submit(true, Pdf(_signer));
        using var result = await Send(HttpMethod.Get, location);
        Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
        Assert.Equal(1, begun);
        if (reason == "switched") await ended.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(reason == "switched" ? 1 : 0, released);
        Assert.Equal(opened, _tokens.Count);
        Assert.Equal(0, _approvals + _tokens.Sum(t => t.PinAttempts) + _signer.SignCalls + _pki.TimestampRequests);
    }

    [Theory]
    [InlineData("approved", 1)]
    [InlineData("declined", 0)]
    [InlineData("tsa", 1)]
    public async Task An_acquired_job_releases_once_after_approval_and_timestamp_work(string mode, int requests)
    {
        await Discover(false);
        var events = new List<string>();
        var ended = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _host.TryBeginRequest = () => { events.Add("begin"); return true; };
        _host.EndRequest = () => { events.Add($"end:{_pki.TimestampRequests}"); ended.TrySetResult(); };
        _pki.FailFirstTimestamp = mode == "tsa";
        _approve = (_, _, _) =>
        {
            events.Add("approve");
            return mode == "declined" ? null : SimulatedIDPrime.UserPin;
        };
        var location = await Submit(false, Pdf(_signer));
        using var result = await Send(HttpMethod.Get, location);
        Assert.Equal(mode == "approved" ? HttpStatusCode.OK : HttpStatusCode.BadRequest, result.StatusCode);
        await ended.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(["begin", "approve", $"end:{requests}"], events);
        Assert.Equal(requests, _signer.SignCalls);
    }

    [Fact]
    public async Task A_portal_session_identifier_cannot_approve_another_document()
    {
        await Discover(true);
        _approve = (_, _, _) => _approvals == 1 ? SimulatedIDPrime.UserPin : null;
        var first = await Submit(true, Pdf(_signer));
        var id = first.Segments[^2].TrimEnd('/');
        using var firstResult = await Send(HttpMethod.Get, new Uri(first + "?keep_pin_session=1"));
        Assert.Equal(HttpStatusCode.OK, firstResult.StatusCode);
        using var next = await Send(HttpMethod.Post, Endpoint(true, "/sign/data?use_pin_session=" + id),
            content: Pdf(_signer));
        Assert.Equal(HttpStatusCode.Created, next.StatusCode);
        using var second = await Send(HttpMethod.Get, Assert.IsType<Uri>(next.Headers.Location));
        Assert.Equal(HttpStatusCode.BadRequest, second.StatusCode);
        Assert.Equal(2, _approvals);
        Assert.Equal(1, _tokens.Sum(token => token.PinAttempts));
    }

    [Fact]
    public async Task An_unavailable_phone_never_enumerates_readers_and_switching_invalidates_a_previous_offer()
    {
        await Discover(true);
        _host.PhoneSource = () => null;
        using var stale = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), content: Pdf(_signer));
        Assert.Equal(HttpStatusCode.BadRequest, stale.StatusCode);
        using var empty = await Send(HttpMethod.Get, Endpoint(true, "/certificates"));
        using var list = JsonDocument.Parse(await empty.Content.ReadAsByteArrayAsync());
        Assert.Equal(0, list.RootElement.GetProperty("certificateModel").GetArrayLength());
        _host.PhoneSource = null;
        using var refused = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), content: Pdf(_signer));
        Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
        Assert.Equal(1, _discoveries);
        Assert.Equal(0, _approvals + _signer.SignCalls);
    }

    [Fact]
    public async Task A_revocation_after_reader_consent_still_stops_the_final_PIN_command()
    {
        await Discover(false);
        _approve = (_, _, _) => SimulatedIDPrime.UserPin;
        var reached = false;
        _onStep = step =>
        {
            if (step != SigningStep.VerifyingPin) return;
            reached = true;
            _host.PhoneSource = () => null;
        };
        var location = await Submit(false, Pdf(_signer));
        using var result = await Send(HttpMethod.Get, location);
        Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
        Assert.True(reached);
        Assert.Equal(1, _approvals);
        Assert.Equal(0, _tokens.Sum(token => token.PinAttempts) + _signer.SignCalls + _pki.TimestampRequests);
    }

    [Fact]
    public async Task A_source_change_during_approval_prevents_the_PIN_and_signature()
    {
        await Discover(false);
        _approve = (_, _, _) =>
        {
            _host.PhoneSource = () => null;
            _host.PhoneSource = null;
            return SimulatedIDPrime.UserPin;
        };
        var location = await Submit(false, Pdf(_signer));
        using var result = await Send(HttpMethod.Get, location);
        Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
        Assert.Equal(1, _approvals);
        Assert.Equal(0, _tokens.Sum(token => token.PinAttempts) + _signer.SignCalls);
    }

    private async Task<(PhoneSignerComputerSession Session, TestPhoneSession Phone)> ConnectPhone()
    {
        var identity = new PhoneSignerIdentityKey();
        var (computer, radio) = MemoryLink.Pair();
        var testPhone = new TestPhone();
        var phone = new TestPhoneSession(radio, testPhone, [identity.PublicKey], _signer.Certificate);
        var peer = new PhoneSignerPeer(testPhone.Identity.PublicPoint, testPhone.Name, DateTimeOffset.UtcNow);
        var session = await PhoneSignerComputerSession.OpenAsync(computer, identity, peer, "Test PC", TestTimeouts.Patient);
        return (session, phone);
    }

    [Fact]
    public async Task Same_DER_does_not_authorize_a_different_phone_session_or_a_local_reader()
    {
        var first = await ConnectPhone();
        var second = await ConnectPhone();
        try
        {
            var current = first.Session;
            var activity = new List<bool>();
            _host.PhoneRequestActivity = activity.Add;
            _host.ApprovePhone = (_, _, _, _) => true;
            _host.PhoneSource = () => LegacyPhoneSigner.Capture(current);
            using var list = await Send(HttpMethod.Get, Endpoint(true, "/certificates"));
            Assert.Equal(HttpStatusCode.OK, list.StatusCode);
            current = second.Session;
            using var replaced = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), content: Pdf(_signer));
            Assert.Equal(HttpStatusCode.BadRequest, replaced.StatusCode);
            _host.PhoneSource = null;
            using var local = await Send(HttpMethod.Post, Endpoint(true, "/sign/data"), content: Pdf(_signer));
            Assert.Equal(HttpStatusCode.BadRequest, local.StatusCode);
            Assert.Empty(activity);
            Assert.Equal(0, _discoveries + _approvals + _signer.SignCalls);
        }
        finally { first.Session.Close(); second.Session.Close(); }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Revocation_cancels_an_open_phone_approval_and_a_late_yes_cannot_sign(bool native)
    {
        var (session, phone) = await ConnectPhone();
        using var files = new TestFiles();
        var shown = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
        var released = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var legacyCalls = 0;
        var signRequests = 0;
        try
        {
            _host.PhoneSource = () => LegacyPhoneSigner.Capture(session);
            _host.TryBeginRequest = () => true;
            _host.EndRequest = () => released.TrySetResult();
            _host.ApprovePhone = (_, _, _, _) => { legacyCalls++; return true; };
            _host.ApprovePhoneCancellable = (_, _, _, _, token) =>
            {
                shown.TrySetResult(token);
                return token.WaitHandle.WaitOne(TimeSpan.FromSeconds(10));
            };
            phone.OnMessage = (message, _) =>
            {
                if (message is PhoneSignerMessage.Sign) Interlocked.Increment(ref signRequests);
                return Task.CompletedTask;
            };
            var path = files.Write("source.pdf", _document);
            if (native) _host.AllowNativeFolder(files.DirectoryPath, selected => selected == path);
            var origin = native ? null : Portal;
            using var list = await Send(HttpMethod.Get, Endpoint(true, "/certificates"), origin);
            Assert.Equal(HttpStatusCode.OK, list.StatusCode);
            using var body = native ? new StringContent(JsonSerializer.Serialize(new
            {
                originalFile = path, certificateBase64 = _signer.Certificate
            }), Encoding.UTF8, "application/json") : Pdf(_signer);
            using var created = await Send(HttpMethod.Post, Endpoint(true, native ? "/sign/pdf" : "/sign/data"),
                origin, body);
            Assert.Equal(HttpStatusCode.Created, created.StatusCode);
            var token = await shown.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(token.CanBeCanceled);
            Assert.False(token.IsCancellationRequested);
            if (native) _host.RevokeNativeFolder();
            else _host.PhoneSource = null;
            await released.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(token.IsCancellationRequested);
            Assert.Equal(0, legacyCalls + signRequests + _approvals + _signer.SignCalls + _pki.TimestampRequests);
            Assert.Single(Directory.GetFiles(files.DirectoryPath));
        }
        finally { session.Close(); }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Phone_activity_is_released_after_declined_or_interrupted_approval(bool interrupted)
    {
        var (session, _) = await ConnectPhone();
        try
        {
            var activity = new List<bool>();
            _host.PhoneRequestActivity = activity.Add;
            _host.PhoneSource = () => LegacyPhoneSigner.Capture(session);
            _host.ApprovePhone = (_, _, _, _) => interrupted ? throw new OperationCanceledException() : false;
            using var list = await Send(HttpMethod.Get, Endpoint(true, "/certificates"));
            Assert.Equal(HttpStatusCode.OK, list.StatusCode);
            var location = await Submit(true, Pdf(_signer));
            using var result = await Send(HttpMethod.Get, location);
            Assert.Equal(HttpStatusCode.BadRequest, result.StatusCode);
            Assert.Equal([true, false], activity);
            Assert.Equal(0, _approvals + _discoveries + _signer.SignCalls);
        }
        finally { session.Close(); }
    }

    [Theory]
    [InlineData("SHA-1")]
    [InlineData("SHA-256")]
    public async Task A_phone_result_survives_source_change_on_release_and_is_returned_once(string algorithm)
    {
        var (session, phone) = await ConnectPhone();
        var data = "Document bytes"u8.ToArray();
        try
        {
            PhoneSignerSignRequest? received = null;
            string? summary = null;
            var events = new System.Collections.Concurrent.ConcurrentQueue<string>();
            var ended = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            _host.TryBeginRequest = () => { events.Enqueue("acquire"); return true; };
            _host.EndRequest = () =>
            {
                // Hiding the application can disconnect the phone once the active request ends.
                _host.PhoneSource = null;
                events.Enqueue("release");
                ended.TrySetResult();
            };
            _host.PhoneRequestActivity = active => events.Enqueue(active ? "start" : "stop");
            _host.PhoneSource = () => LegacyPhoneSigner.Capture(session);
            _host.ApprovePhone = (details, origin, description, options) =>
            {
                events.Enqueue("approve");
                summary = description;
                return origin == Portal && options.Format == LegacySignatureFormat.XadesBes &&
                    details.ExportDer().AsSpan().SequenceEqual(_signer.Certificate);
            };
            phone.OnMessage = async (message, responder) =>
            {
                var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
                events.Enqueue("sign");
                received = request;
                await responder.SendAsync(new PhoneSignerMessage.Signature(request.Id,
                    _signer.Sign(request.DigestInfo), _signer.Certificate));
            };
            using var list = await Send(HttpMethod.Get, Endpoint(true, "/certificates"));
            using var offered = JsonDocument.Parse(await list.Content.ReadAsByteArrayAsync());
            var card = Assert.Single(offered.RootElement.GetProperty("certificateModel").EnumerateArray());
            Assert.Equal(_signer.Certificate, card.GetProperty("certificateBase64").GetBytesFromBase64());
            using var input = new StringContent(JsonSerializer.Serialize(new
            {
                contentType = "Text", data, signFormat = "XAdES-BES", signatureType = "Embedded", algorithm,
                certificateSha256 = Convert.ToHexString(SHA256.HashData(_signer.Certificate))
            }), Encoding.UTF8, "application/json");
            var location = await Submit(true, input);
            await ended.Task.WaitAsync(TimeSpan.FromSeconds(10));
            using var result = await Send(HttpMethod.Get, location);
            Assert.Equal(HttpStatusCode.OK, result.StatusCode);
            using var replay = await Send(HttpMethod.Get, location);
            Assert.Equal(HttpStatusCode.NotFound, replay.StatusCode);
            Assert.Equal(["acquire", "start", "approve", "sign", "stop", "release"], events.ToArray());
            Assert.NotNull(received);
            Assert.Equal(Portal, received.Origin);
            Assert.Contains(received.Batch, location.AbsolutePath);
            Assert.Equal(algorithm == "SHA-1" ? HashAlgorithmName.SHA1 : HashAlgorithmName.SHA256,
                PhoneSignerDigestPolicy.Algorithm(received.DigestInfo));
            Assert.NotNull(summary);
            Assert.Contains(Convert.ToHexString(SHA256.HashData(data)), summary);
            if (algorithm == "SHA-1") Assert.Contains("(SHA-1)", summary);
            using var output = JsonDocument.Parse(await result.Content.ReadAsByteArrayAsync());
            var signed = output.RootElement.GetProperty("base64File").GetBytesFromBase64();
            var report = Assert.Single(Validator.ValidateXades(signed, new Dictionary<string, byte[]>()));
            Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
            Assert.Equal(0, _discoveries + _approvals);
            Assert.Equal(1, _signer.SignCalls);
        }
        finally { session.Close(); }
    }
}

public sealed partial class LegacySigningTests
{
    [Fact]
    public void Only_explicit_eID_XAdES_can_use_the_compatible_SHA1_algorithm()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        var service = Service(signer, pki, () => new Eid(signer));
        var selected = Assert.Single(service.Certificates(EidReader));
        var data = "Synthetic document"u8.ToArray();
        var xml = new LegacySigningOptions(LegacySignatureFormat.XadesBes, XadesPackaging.Enveloping);
        var approvals = 0;
        string? Approve(LegacyCertificate _) { approvals++; return new string('0', 4); }
        Assert.Throws<CardException>(() => service.SignSnapshot("a.pdf", MinimalPdf(), selected,
            Approve, new LegacySigningOptions(), "SHA-1"));
        Assert.Throws<CardException>(() => service.SignSnapshot("a.xml", data, selected, Approve, xml, "SHA--1"));
        Assert.Equal(0, approvals);
        var bytes = service.SignSnapshot("a.xml", data, selected, Approve, xml, "SHA-1");
        Assert.Contains("rsa-sha1", Encoding.UTF8.GetString(bytes));
        var report = Assert.Single(Validator.ValidateXades(bytes, new Dictionary<string, byte[]>()));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        Assert.Equal(1, approvals);
        Assert.Equal(1, signer.SignCalls);
    }
}
