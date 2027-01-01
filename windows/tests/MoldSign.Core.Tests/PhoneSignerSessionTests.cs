using System.Text;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core.Tests;

/// <summary>
/// The computer's end of a phone-signer link (spec/phone-signer.md §5–§7) against a test phone: no Bluetooth,
/// no physical card. What the phone would decide with its owner is scripted per test.
/// </summary>
public class PhoneSignerSessionTests
{
    private static readonly PhoneSignerTimeouts s_quick =
        new(TimeSpan.FromMilliseconds(300), TimeSpan.FromMilliseconds(300), TimeSpan.FromMilliseconds(300));

    private sealed record Rig(PhoneSignerComputerSession Session, TestPhoneSession Phone, TestCard Card, MemoryLink Link);

    private static async Task<Rig> ConnectAsync(PhoneSignerTimeouts? timeouts = null)
    {
        var identity = new PhoneSignerIdentityKey();
        var card = new TestCard();
        var (computer, phone) = MemoryLink.Pair();
        var testPhone = new TestPhone();
        var served = new TestPhoneSession(phone, testPhone, [identity.PublicKey], card.Certificate);
        var peer = new PhoneSignerPeer(testPhone.Identity.PublicPoint, testPhone.Name, DateTimeOffset.UtcNow);
        var session = await PhoneSignerComputerSession.OpenAsync(computer, identity, peer, "Test PC", timeouts ?? TestTimeouts.Patient);
        return new Rig(session, served, card, computer);
    }

    [Fact]
    public async Task Hub_requires_capability_and_ignores_a_cancelled_requests_reply()
    {
        var rig = await ConnectAsync();
        await Assert.ThrowsAsync<PhoneSignerException>(() => rig.Session.RequestHubLoginAsync(default));
        var changed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        rig.Session.Observe(_ => changed.TrySetResult(), () => { });
        await rig.Phone.SendAsync(new PhoneSignerMessage.Identity(null, "Phone", SupportsHUB: true));
        await changed.Task.WaitAsync(TimeSpan.FromSeconds(5));
        using var cancel = new CancellationTokenSource();
        var first = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        rig.Phone.OnMessage = async (message, phone) =>
        {
            if (message is not PhoneSignerMessage.HubLogin login || first.TrySetResult(login.Id)) return;
            await phone.SendAsync(new PhoneSignerMessage.HubRedirect(await first.Task, "https://hub.mai.gov.ro/old"));
            await phone.SendAsync(new PhoneSignerMessage.HubRedirect(login.Id, "https://hub.mai.gov.ro/return"));
        };
        var pending = rig.Session.RequestHubLoginAsync(cancel.Token);
        await first.Task.WaitAsync(TimeSpan.FromSeconds(5));
        cancel.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => pending);
        var result = await rig.Session.RequestHubLoginAsync(default).WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal("https://hub.mai.gov.ro/return", result.AbsoluteUri);
        rig.Session.Close();
    }

    [Fact]
    public async Task A_paired_phone_signs_and_the_signature_is_checked()
    {
        var rig = await ConnectAsync();
        Assert.Equal("Test phone", rig.Session.PhoneName);
        Assert.Equal(rig.Card.Certificate, rig.Session.Certificate);
        rig.Phone.OnMessage = async (message, phone) =>
        {
            var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
            Assert.True(request.IsWellFormed);
            Assert.Equal(rig.Card.Sha256, request.CertificateSha256);
            await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForApproval));
            await phone.SendAsync(new PhoneSignerMessage.Progress("another request", PhoneSignerStage.Signing));
            await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForCard));
            await phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, rig.Card.Sign(request.DigestInfo), rig.Card.Certificate));
        };
        var stages = new List<PhoneSignerStage>();
        var request = rig.Card.Request();
        var signature = await rig.Session.SignAsync(request, rig.Card.Certificate, stages.Add);
        Assert.True(PhoneSignerDigestPolicy.Verify(signature, request.DigestInfo, rig.Card.Certificate));
        Assert.Equal([PhoneSignerStage.WaitingForApproval, PhoneSignerStage.WaitingForCard], stages);
        // The blocking form the document builders use gives the same result from a worker thread.
        var again = await Task.Run(() => rig.Session.SignAndWait(rig.Card.Request("b.pdf"), rig.Card.Certificate));
        Assert.Equal(256, again.Length);
    }

    /// <summary>PS-08: a page asks the computer's bridge, and the phone hears which site, what and which batch.</summary>
    [Fact]
    public async Task A_page_request_reaches_the_phone_with_its_site_and_batch()
    {
        var rig = await ConnectAsync();
        var seen = new List<PhoneSignerSignRequest>();
        rig.Phone.OnMessage = async (message, phone) =>
        {
            var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
            lock (seen) seen.Add(request);
            await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForCard));
            await phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, rig.Card.Sign(request.DigestInfo), rig.Card.Certificate));
        };
        var stages = new List<PhoneSignerStage?>();
        var card = PhoneBridgeCard.For(rig.Session, CertificateSummary.FromDer(rig.Card.Certificate), stage => { lock (stages) stages.Add(stage); });
        var digestInfo = DigestInfo.Sha256(Encoding.UTF8.GetBytes("page"));
        var signature = await Task.Run(() => card.Sign(digestInfo, new BridgeRemoteRequest("https://msign.gov.md", "XAdES-T", "session-1")));
        Assert.True(PhoneSignerDigestPolicy.Verify(signature, digestInfo, rig.Card.Certificate));
        var request = Assert.Single(seen);
        Assert.Equal("https://msign.gov.md", request.Origin);
        Assert.Equal(["XAdES-T"], request.Documents);
        Assert.Equal(("session-1", 0), (request.Batch, request.Index));
        // The computer mirrored the phone's stage and cleared it once the phone had answered.
        Assert.Equal([PhoneSignerStage.WaitingForCard, null], stages);

        // What a page is told is plain; what the card reported keeps its own words.
        Assert.Equal("The phone that holds the card is not connected", PhoneBridgeCard.Message(new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost)));
        Assert.Equal("Signing cancelled", PhoneBridgeCard.Message(new PhoneSignerException(PhoneSignerFailureCode.Declined)));
        Assert.Equal("Wrong PIN entered on the phone", PhoneBridgeCard.Message(new PhoneSignerException(PhoneSignerFailureCode.WrongPin, 2).ToCardError()));
    }

    /// <summary>PS-13: an agent's PDF, already reviewed on the computer, is signed by the phone's card.</summary>
    [Fact]
    public async Task An_agents_PDF_is_signed_by_the_phone_and_reported_as_signing_once_its_owner_approved()
    {
        var rig = await ConnectAsync();
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var service = new SigningService(() => throw new InvalidOperationException("no local card is opened"), pki.Trust);
        var seen = new List<PhoneSignerSignRequest>();
        rig.Phone.OnMessage = async (message, phone) =>
        {
            var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
            lock (seen) seen.Add(request);
            await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForApproval));
            await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForCard));
            await phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, rig.Card.Sign(request.DigestInfo), rig.Card.Certificate));
        };
        var events = new List<string>();
        var agent = new PhoneAgentRequest(service, rig.Session, rig.Card.Certificate);
        var signed = await Task.Run(() => agent.SignPdf(SigningCoreTests.MinimalPdf(), "contract.pdf",
            stage => { lock (events) events.Add(stage?.ToString() ?? "done"); },
            () => { lock (events) events.Add("approved"); }));
        Assert.Equal(["contract.pdf"], Assert.Single(seen).Documents);
        // Signing is reported when the phone asks for the card, not while its owner still decides, and once.
        Assert.Equal(["WaitingForApproval", "WaitingForCard", "approved", "done"], events);
        Assert.Equal(1, pki.TimestampRequests);
        Assert.True(SignatureValid(service, signed));
    }

    private static bool SignatureValid(SigningService service, byte[] pdf)
    {
        var folder = Directory.CreateTempSubdirectory("esemnbun-agent-phone-");
        try
        {
            var file = Path.Combine(folder.FullName, "signed.pdf");
            File.WriteAllBytes(file, pdf);
            return Assert.Single(service.Verify(file)).SignatureValid;
        }
        finally
        {
            folder.Delete(recursive: true);
        }
    }

    /// <summary>
    /// An agent's request names no reason, and the call it makes keeps its form: nothing, a token or <c>default</c>
    /// as the fifth argument. The form with a reason takes the token after it.
    /// </summary>
    [Fact]
    public async Task An_agents_request_keeps_the_standard_reason_unless_one_is_named()
    {
        var rig = await ConnectAsync();
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var service = new SigningService(() => throw new InvalidOperationException("no local card is opened"), pki.Trust);
        rig.Phone.OnMessage = async (message, phone) =>
        {
            if (message is not PhoneSignerMessage.Sign { Request: var request }) return;
            await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForCard));
            await phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, rig.Card.Sign(request.DigestInfo), rig.Card.Certificate));
        };
        var agent = new PhoneAgentRequest(service, rig.Session, rig.Card.Certificate);
        var pdf = SigningCoreTests.MinimalPdf();
        using var token = new CancellationTokenSource();
        async Task<string> Signed(Func<byte[]> sign)
        {
            var signed = await Task.Run(sign);
            Assert.True(SignatureValid(service, signed));
            return TestPdf.Update(signed, pdf);
        }
        const string standard = "/Reason(MoldSign Signature) /Location(Moldova)";
        Assert.Contains(standard, await Signed(() => agent.SignPdf(pdf, "contract.pdf", _ => { }, () => { })));
        Assert.Contains(standard, await Signed(() => agent.SignPdf(pdf, "contract.pdf", _ => { }, () => { }, default)));
        Assert.Contains(standard, await Signed(() => agent.SignPdf(pdf, "contract.pdf", _ => { }, () => { }, token.Token)));
        Assert.Contains(standard, await Signed(() => agent.SignPdf(pdf, "contract.pdf", _ => { }, () => { }, withdraw: token.Token)));
        Assert.Contains(standard, await Signed(() => agent.SignPdf(pdf, "contract.pdf", _ => { }, () => { }, null, token.Token)));
        Assert.Contains("/Reason(Verificat \\(juridic\\)) /Location(Moldova)", await Signed(() =>
            agent.SignPdf(pdf, "contract.pdf", _ => { }, () => { }, PdfSignatureReason.Custom("Verificat (juridic)"), token.Token)));
        Assert.Equal(6, pki.TimestampRequests);
    }

    [Fact]
    public async Task An_agents_request_is_withdrawn_from_the_phone_only_before_its_owner_approved()
    {
        var rig = await ConnectAsync();
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var service = new SigningService(() => throw new InvalidOperationException("no local card is opened"), pki.Trust);
        var agent = new PhoneAgentRequest(service, rig.Session, rig.Card.Certificate);

        // Still on the phone's screen: the agent cancels, the phone is told and nothing is signed.
        var asked = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        rig.Phone.OnMessage = (message, _) =>
        {
            if (message is PhoneSignerMessage.Sign) asked.TrySetResult();
            return Task.CompletedTask;
        };
        using (var withdraw = new CancellationTokenSource())
        {
            var approvals = 0;
            var pending = Task.Run(() => agent.SignPdf(SigningCoreTests.MinimalPdf(), "contract.pdf", _ => { },
                () => Interlocked.Increment(ref approvals), withdraw.Token));
            await asked.Task.WaitAsync(TimeSpan.FromSeconds(10));
            withdraw.Cancel();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => pending);
            Assert.Equal(0, approvals);
            Assert.Equal(0, pki.TimestampRequests);
        }

        // Approved on the phone: a cancellation that arrives now changes nothing, the signature is kept.
        using (var late = new CancellationTokenSource())
        {
            rig.Phone.OnMessage = async (message, phone) =>
            {
                if (message is not PhoneSignerMessage.Sign { Request: var request }) return;
                await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForCard));
                await Task.Delay(150);
                await phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, rig.Card.Sign(request.DigestInfo), rig.Card.Certificate));
            };
            var signed = await Task.Run(() => agent.SignPdf(SigningCoreTests.MinimalPdf(), "contract.pdf", _ => { },
                late.Cancel, late.Token));
            Assert.True(SignatureValid(service, signed));
        }
    }

    [Fact]
    public void The_phones_answers_become_the_brokers_codes()
    {
        static string Code(PhoneSignerFailureCode code) => PhoneSignerAgentFailure.Code(new PhoneSignerException(code));
        Assert.Equal("USER_CANCELLED", Code(PhoneSignerFailureCode.Declined));
        Assert.Equal("USER_CANCELLED", Code(PhoneSignerFailureCode.Cancelled));
        Assert.Equal("BUSY", Code(PhoneSignerFailureCode.Busy));
        Assert.Equal("NO_CARD", Code(PhoneSignerFailureCode.NoCard));
        Assert.Equal("CARD_CHANGED", Code(PhoneSignerFailureCode.CardChanged));
        Assert.Equal("PIN_INCORRECT", Code(PhoneSignerFailureCode.WrongPin));
        Assert.Equal("PIN_BLOCKED", Code(PhoneSignerFailureCode.PinBlocked));
        Assert.Equal("SIGNING_FAILED", Code(PhoneSignerFailureCode.InvalidRequest));
        Assert.Equal("SIGNING_FAILED", Code(PhoneSignerFailureCode.Unsupported));
        Assert.Equal("SIGNING_FAILED", Code(PhoneSignerFailureCode.WrongCode));
        // Nothing says whether the card was used: an agent must not repeat such a request by itself.
        Assert.Equal("OUTCOME_UNKNOWN", Code(PhoneSignerFailureCode.CardError));
        Assert.Equal("OUTCOME_UNKNOWN", Code(PhoneSignerFailureCode.ConnectionLost));
        Assert.Equal(12, Enum.GetValues<PhoneSignerFailureCode>().Length);
    }

    [Fact]
    public async Task A_signature_from_another_card_or_one_that_does_not_verify_is_refused()
    {
        var rig = await ConnectAsync();
        using var other = new TestCard("CN=ALT TITULAR");
        rig.Phone.OnMessage = (message, phone) =>
        {
            var request = ((PhoneSignerMessage.Sign)message).Request;
            return request.Documents[0] == "swapped.pdf"
                ? phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, other.Sign(request.DigestInfo), other.Certificate))
                : phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, other.Sign(request.DigestInfo), rig.Card.Certificate));
        };
        var changed = await Assert.ThrowsAsync<PhoneSignerException>(
            () => rig.Session.SignAsync(rig.Card.Request("swapped.pdf"), rig.Card.Certificate));
        Assert.Equal(PhoneSignerFailureCode.CardChanged, changed.Code);
        var forged = await Assert.ThrowsAsync<PhoneSignerException>(
            () => rig.Session.SignAsync(rig.Card.Request("forged.pdf"), rig.Card.Certificate));
        Assert.Equal(PhoneSignerFailureCode.CardError, forged.Code);
    }

    [Fact]
    public async Task Failures_from_the_phone_read_like_local_card_errors()
    {
        var rig = await ConnectAsync();
        var answers = new Queue<PhoneSignerMessage.Failure>([
            new("", PhoneSignerFailureCode.WrongPin, 2), new("", PhoneSignerFailureCode.PinBlocked),
            new("", PhoneSignerFailureCode.CardChanged), new("", PhoneSignerFailureCode.Declined),
            new("", PhoneSignerFailureCode.NoCard)]);
        rig.Phone.OnMessage = (message, phone) =>
            phone.SendAsync(answers.Dequeue() with { Id = ((PhoneSignerMessage.Sign)message).Request.Id });
        Task<byte[]> Ask() => rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate);

        var wrongPin = await Assert.ThrowsAsync<CardException>(Ask);
        Assert.Equal((CardErrorKind.WrongPin, 2), (wrongPin.Kind, wrongPin.RemainingAttempts));
        Assert.Equal(CardErrorKind.PinBlocked, (await Assert.ThrowsAsync<CardException>(Ask)).Kind);
        Assert.Equal(CardErrorKind.CardChanged, (await Assert.ThrowsAsync<CardException>(Ask)).Kind);
        Assert.Equal(CardErrorKind.Cancelled, (await Assert.ThrowsAsync<CardException>(Ask)).Kind);
        Assert.Equal(PhoneSignerFailureCode.NoCard, (await Assert.ThrowsAsync<PhoneSignerException>(Ask)).Code);
        // One request reached the phone per ask: nothing is repeated on its own.
        Assert.Empty(answers);
        Assert.True(rig.Session.IsOpen);
    }

    [Fact]
    public async Task Requests_outside_the_contract_never_reach_the_phone()
    {
        var rig = await ConnectAsync();
        using var other = new TestCard();
        var sent = rig.Link.Sent.Count;
        async Task Refused(PhoneSignerSignRequest request, byte[] certificate) => Assert.Equal(
            PhoneSignerFailureCode.InvalidRequest,
            (await Assert.ThrowsAsync<PhoneSignerException>(() => rig.Session.SignAsync(request, certificate))).Code);
        await Refused(rig.Card.Request(), other.Certificate);   // built for another certificate
        await Refused(new PhoneSignerSignRequest("b", 0, ["a.pdf"], rig.Card.Sha256, new byte[32]), rig.Card.Certificate);   // a bare hash
        await Refused(new PhoneSignerSignRequest("b", 3, ["a.pdf"], rig.Card.Sha256, DigestInfo.Sha256("x"u8)), rig.Card.Certificate);
        Assert.Equal(sent, rig.Link.Sent.Count);
    }

    [Fact]
    public async Task One_request_at_a_time_and_cancelling_tells_the_phone()
    {
        var rig = await ConnectAsync();
        using var cancel = new CancellationTokenSource();
        var first = rig.Card.Request(id: "first");
        var waiting = rig.Session.SignAsync(first, rig.Card.Certificate, cancellation: cancel.Token);
        Assert.Equal("first", Assert.IsType<PhoneSignerMessage.Sign>(await rig.Phone.Received.Reader.ReadAsync()).Request.Id);
        var busy = await Assert.ThrowsAsync<PhoneSignerException>(() => rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate));
        Assert.Equal(PhoneSignerFailureCode.Busy, busy.Code);

        cancel.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => waiting);
        Assert.Equal("first", Assert.IsType<PhoneSignerMessage.Cancel>(await rig.Phone.Received.Reader.ReadAsync()).Id);
        // A late answer for the withdrawn request is ignored and the next request works.
        await rig.Phone.SendAsync(new PhoneSignerMessage.Signature("first", [1], rig.Card.Certificate));
        rig.Phone.OnMessage = (message, phone) => message is PhoneSignerMessage.Sign { Request: var request }
            ? phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, rig.Card.Sign(request.DigestInfo), rig.Card.Certificate))
            : Task.CompletedTask;
        Assert.Equal(256, (await rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate)).Length);

        // CancelPending is what the app's Cancel button calls.
        rig.Phone.OnMessage = null;
        var second = rig.Session.SignAsync(rig.Card.Request(id: "second"), rig.Card.Certificate);
        while (await rig.Phone.Received.Reader.ReadAsync() is not PhoneSignerMessage.Sign { Request.Id: "second" }) { }
        rig.Session.CancelPending();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => second);
        using var already = new CancellationTokenSource();
        already.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(
            () => rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate, cancellation: already.Token));
    }

    [Fact]
    public async Task Losing_the_link_fails_the_waiting_request_and_nothing_is_sent_again()
    {
        var rig = await ConnectAsync();
        var ended = new TaskCompletionSource();
        rig.Session.Observe(_ => { }, () => ended.TrySetResult());
        var waiting = rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate);
        await rig.Phone.Received.Reader.ReadAsync();
        var sent = rig.Link.Sent.Count;
        rig.Phone.Drop();
        Assert.Equal(PhoneSignerFailureCode.ConnectionLost, (await Assert.ThrowsAsync<PhoneSignerException>(() => waiting)).Code);
        await ended.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.False(rig.Session.IsOpen);
        Assert.Equal(sent, rig.Link.Sent.Count);
        var after = await Assert.ThrowsAsync<PhoneSignerException>(() => rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate));
        Assert.Equal(PhoneSignerFailureCode.ConnectionLost, after.Code);
        // Observing a session that already ended reports it at once.
        var late = false;
        rig.Session.Observe(_ => { }, () => late = true);
        Assert.True(late);
    }

    [Fact]
    public async Task A_request_the_owner_never_answers_is_withdrawn()
    {
        // Only the wait for the owner is short: a short handshake limit failed the connection on a busy runner.
        var rig = await ConnectAsync(TestTimeouts.Patient with { Request = TimeSpan.FromMilliseconds(300) });
        var failure = await Assert.ThrowsAsync<PhoneSignerException>(
            () => rig.Session.SignAsync(rig.Card.Request(id: "slow"), rig.Card.Certificate));
        Assert.Equal(PhoneSignerFailureCode.Cancelled, failure.Code);
        Assert.IsType<PhoneSignerMessage.Sign>(await rig.Phone.Received.Reader.ReadAsync());
        Assert.Equal("slow", Assert.IsType<PhoneSignerMessage.Cancel>(await rig.Phone.Received.Reader.ReadAsync()).Id);
        Assert.True(rig.Session.IsOpen);
    }

    [Fact]
    public async Task The_phone_announces_another_card_over_the_same_link()
    {
        var rig = await ConnectAsync();
        using var other = new TestCard("CN=ALT TITULAR");
        var seen = System.Threading.Channels.Channel.CreateUnbounded<byte[]?>();
        rig.Session.Observe(certificate => seen.Writer.TryWrite(certificate), () => { });
        await rig.Phone.SendAsync(new PhoneSignerMessage.Identity(other.Certificate, "Renamed phone"));
        Assert.Equal(other.Certificate, await seen.Reader.ReadAsync());
        Assert.Equal("Renamed phone", rig.Session.PhoneName);
        await rig.Phone.SendAsync(new PhoneSignerMessage.Identity(null, "Renamed phone"));
        Assert.Null(await seen.Reader.ReadAsync());
        Assert.Null(rig.Session.Certificate);
    }

    [Fact]
    public async Task A_phone_that_is_not_the_paired_one_or_never_answers_is_left()
    {
        var identity = new PhoneSignerIdentityKey();
        var stranger = new TestPhone();
        var peer = new PhoneSignerPeer(PhoneSignerEcKey.Create().PublicPoint, "My phone", DateTimeOffset.UtcNow);

        var (computer, phone) = MemoryLink.Pair();
        _ = new TestPhoneSession(phone, stranger, [], null);
        var refused = await Assert.ThrowsAsync<PhoneSignerHandshakeException>(
            () => PhoneSignerComputerSession.OpenAsync(computer, identity, peer, "Test PC", TestTimeouts.Patient));
        Assert.Equal(PhoneSignerHandshakeFailure.UnknownPeer, refused.Failure);

        // It knows this computer, but the offer is sealed for the stored phone's key: another phone cannot even
        // read who is asking, so it answers like any stranger.
        (computer, phone) = MemoryLink.Pair();
        _ = new TestPhoneSession(phone, stranger, [identity.PublicKey], null);
        var other = await Assert.ThrowsAsync<PhoneSignerHandshakeException>(
            () => PhoneSignerComputerSession.OpenAsync(computer, identity, peer, "Test PC", TestTimeouts.Patient));
        Assert.Equal(PhoneSignerHandshakeFailure.UnknownPeer, other.Failure);

        (computer, _) = MemoryLink.Pair();
        await Assert.ThrowsAsync<PhoneSignerLinkException>(
            () => PhoneSignerComputerSession.OpenAsync(computer, identity, peer, "Test PC", s_quick));
        Assert.False(computer.IsOpen);
    }

    /// <summary>The phone's side of a pairing: scans the link, answers, and "types" what <paramref name="codes"/> yields.</summary>
    private static async Task<(bool Stored, PhoneSignerChannel Channel)> PairPhoneAsync(
        MemoryLink link, TestPhone phone, PhoneSignerPairingOffer scanned, Func<int, Task<string>> codes)
    {
        var (answer, channel, accepts) = phone.AnswerPairing(await link.ReceiveAsync(), scanned.ComputerKey, scanned.Secret);
        await link.SendAsync(answer);
        Assert.Equal("Test PC", Assert.IsType<PhoneSignerMessage.Pair>(channel.Open(await link.ReceiveAsync())).Name);
        for (var attempt = 0; ; attempt++)
        {
            var typed = await codes(attempt);
            await link.SendAsync(channel.Seal(new PhoneSignerMessage.PairingCode(typed)));
            switch (channel.Open(await link.ReceiveAsync()))
            {
                case PhoneSignerMessage.Paired { Nonce: { } nonce }:
                    // The phone stores the computer only when the revealed nonce matches the commitment and the code.
                    if (!accepts(typed, nonce)) return (false, channel);
                    await link.SendAsync(channel.Seal(new PhoneSignerMessage.Paired(null)));
                    Assert.IsType<PhoneSignerMessage.Hello>(channel.Open(await link.ReceiveAsync()));
                    await link.SendAsync(channel.Seal(new PhoneSignerMessage.Identity(null, phone.Name)));
                    return (true, channel);
                case PhoneSignerMessage.Failure { Code: PhoneSignerFailureCode.WrongCode, AttemptsLeft: > 0 }:
                    continue;
                default:
                    return (false, channel);
            }
        }
    }

    [Fact]
    public async Task Pairing_completes_only_with_the_code_typed_on_the_phone()
    {
        var identity = new PhoneSignerIdentityKey();
        var pairing = new PhoneSignerComputerPairing(identity, "Test PC");
        var (computer, phoneLink) = MemoryLink.Pair();
        var phone = new TestPhone { Name = "Telefonul Anei" };
        var shown = System.Threading.Channels.Channel.CreateUnbounded<(string Phone, string Code, int? Left)>();
        var phoneSide = PairPhoneAsync(phoneLink, phone, pairing.Pairing, async attempt =>
        {
            var screen = await shown.Reader.ReadAsync();
            Assert.Equal("Telefonul Anei", screen.Phone);
            Assert.Equal(attempt == 0 ? null : 2, screen.Left);
            return attempt == 0 ? (screen.Code == "000000" ? "000001" : "000000") : screen.Code;
        });
        var session = await PhoneSignerComputerSession.PairAsync(computer, pairing, "Test PC", (name, code, left) =>
        {
            shown.Writer.TryWrite((name, code, left));
            return Task.CompletedTask;
        }, TestTimeouts.Patient);
        Assert.True((await phoneSide).Stored);
        Assert.Equal(phone.Identity.PublicPoint, session.PhoneKey);
        Assert.Equal("Telefonul Anei", session.PhoneName);
        Assert.Null(session.Certificate);
        Assert.Matches("^[0-9]{6}$", (await PairedCode(pairing, phone)));
    }

    /// <summary>The code of a fresh run of the same pairing: always six digits.</summary>
    private static async Task<string> PairedCode(PhoneSignerComputerPairing pairing, TestPhone phone)
    {
        var (computer, phoneLink) = MemoryLink.Pair();
        await computer.SendAsync(pairing.Offer);
        var (answer, _, _) = phone.AnswerPairing(await phoneLink.ReceiveAsync(), pairing.Pairing.ComputerKey, pairing.Pairing.Secret);
        return pairing.Finish(answer).Code;
    }

    [Fact]
    public async Task Three_wrong_codes_end_the_pairing()
    {
        var pairing = new PhoneSignerComputerPairing(new PhoneSignerIdentityKey(), "Test PC");
        var (computer, phoneLink) = MemoryLink.Pair();
        var shown = new List<int?>();
        var phoneSide = PairPhoneAsync(phoneLink, new TestPhone(), pairing.Pairing, _ => Task.FromResult("12345x"[..5] + "0"));
        var screenCode = "";
        var failure = await Assert.ThrowsAsync<PhoneSignerException>(() =>
            PhoneSignerComputerSession.PairAsync(computer, pairing, "Test PC", (_, code, left) =>
            {
                screenCode = code;
                lock (shown) shown.Add(left);
                return Task.CompletedTask;
            }, TestTimeouts.Patient));
        if (screenCode == "123450") return;   // one in a million: the scripted wrong code was the right one
        Assert.Equal((PhoneSignerFailureCode.WrongCode, 0), (failure.Code, failure.AttemptsLeft));
        Assert.Equal([null, 2, 1], shown);
        Assert.False((await phoneSide).Stored);
        Assert.False(computer.IsOpen);
    }

    [Fact]
    public async Task A_phone_without_the_scanned_secret_or_one_that_gives_up_does_not_pair()
    {
        var pairing = new PhoneSignerComputerPairing(new PhoneSignerIdentityKey(), "Test PC");
        var codeShown = false;
        Task Show(string name, string code, int? left)
        {
            codeShown = true;
            return Task.CompletedTask;
        }

        // A bystander's phone that saw the advertisement but not the code on the screen.
        var (computer, phoneLink) = MemoryLink.Pair();
        var bystander = Task.Run(async () =>
        {
            var (answer, _, _) = new TestPhone().AnswerPairing(await phoneLink.ReceiveAsync(), pairing.Pairing.ComputerKey, new byte[16]);
            await phoneLink.SendAsync(answer);
        });
        var refused = await Assert.ThrowsAsync<PhoneSignerHandshakeException>(
            () => PhoneSignerComputerSession.PairAsync(computer, pairing, "Test PC", Show, TestTimeouts.Patient));
        Assert.Equal(PhoneSignerHandshakeFailure.AuthenticationFailed, refused.Failure);
        await bystander;
        Assert.False(codeShown);

        // The owner closes the sheet on the phone instead of typing the code.
        (computer, phoneLink) = MemoryLink.Pair();
        var quitter = Task.Run(async () =>
        {
            var (answer, channel, _) = new TestPhone().AnswerPairing(await phoneLink.ReceiveAsync(), pairing.Pairing.ComputerKey, pairing.Pairing.Secret);
            await phoneLink.SendAsync(answer);
            channel.Open(await phoneLink.ReceiveAsync());
            await phoneLink.SendAsync(channel.Seal(new PhoneSignerMessage.Failure("pair", PhoneSignerFailureCode.Cancelled)));
        });
        var gaveUp = await Assert.ThrowsAsync<PhoneSignerException>(
            () => PhoneSignerComputerSession.PairAsync(computer, pairing, "Test PC", Show, TestTimeouts.Patient));
        Assert.Equal(PhoneSignerFailureCode.Cancelled, gaveUp.Code);
        await quitter;
        Assert.True(codeShown);

        // Nobody types anything: the computer stops waiting.
        (computer, phoneLink) = MemoryLink.Pair();
        var silent = Task.Run(async () =>
        {
            var (answer, _, _) = new TestPhone().AnswerPairing(await phoneLink.ReceiveAsync(), pairing.Pairing.ComputerKey, pairing.Pairing.Secret);
            await phoneLink.SendAsync(answer);
        });
        await Assert.ThrowsAsync<PhoneSignerLinkException>(
            () => PhoneSignerComputerSession.PairAsync(computer, pairing, "Test PC", Show, s_quick));
        await silent;
        Assert.False(computer.IsOpen);
    }

    [Fact]
    public async Task A_record_link_reassembles_pieces_and_closes_on_a_bad_length()
    {
        var written = new List<byte[]>();
        var closings = 0;
        var link = new PhoneSignerRecordLink(framed => { written.Add(framed); return Task.CompletedTask; }, () => closings++);
        await link.SendAsync([0x20, 1, 2, 3]);
        Assert.Equal([0, 4, 0x20, 1, 2, 3], Assert.Single(written));

        var record = Encoding.ASCII.GetBytes("a whole record");
        foreach (var piece in PhoneSignerRecordStream.Pieces(PhoneSignerRecordStream.Frame(record), 5)) link.Received(piece);
        Assert.Equal(record, await link.ReceiveAsync());

        link.Received(PhoneSignerRecordStream.Frame([7]));
        link.Received([0x00, 0x00, 0x01]);   // a zero length: nothing after it can be trusted
        Assert.False(link.IsOpen);
        Assert.Equal(1, closings);
        Assert.Equal([7], await link.ReceiveAsync());   // what arrived before is still delivered
        await Assert.ThrowsAsync<PhoneSignerLinkException>(link.ReceiveAsync);
        await Assert.ThrowsAsync<PhoneSignerLinkException>(() => link.SendAsync([1]));
        link.Close();
        Assert.Equal(1, closings);
    }
}
