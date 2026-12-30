using System.Security.Cryptography;
using System.Text;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core.Tests;

/// <summary>The computer's side of spec/phone-signer.md §4.1. The transport handles opaque bytes; the app decodes them.</summary>
public class PhoneSignerPreviewTests
{
    private sealed record Rig(PhoneSignerComputerSession Session, TestPhoneSession Phone, TestCard Card, MemoryLink Link);

    private static async Task<Rig> ConnectAsync(bool supports = true, bool noCard = false, TimeSpan? limit = null)
    {
        var identity = new PhoneSignerIdentityKey();
        var card = new TestCard();
        var (computer, phone) = MemoryLink.Pair();
        var testPhone = new TestPhone();
        var served = new TestPhoneSession(phone, testPhone, [identity.PublicKey], noCard ? null : card.Certificate, supports);
        var timeouts = limit is { } request ? TestTimeouts.Patient with { Request = request } : TestTimeouts.Patient;
        var session = await PhoneSignerComputerSession.OpenAsync(computer, identity,
            new PhoneSignerPeer(testPhone.Identity.PublicPoint, testPhone.Name, DateTimeOffset.UtcNow), "Test PC", timeouts);
        return new Rig(session, served, card, computer);
    }

    private static async Task Expect(PhoneSignerFailureCode code, Task<byte[]> request) =>
        Assert.Equal(code, (await Assert.ThrowsAsync<PhoneSignerException>(() => request)).Code);

    private static async Task<T> Next<T>(Rig rig) where T : PhoneSignerMessage =>
        Assert.IsType<T>(await rig.Phone.Received.Reader.ReadAsync().AsTask().WaitAsync(TimeSpan.FromSeconds(10)));

    [Fact]
    public async Task The_largest_preview_arrives_in_bounded_messages_only_after_a_request()
    {
        var rig = await ConnectAsync();
        // All 0xFF is the worst case for an encoder that escapes slashes.
        var bytes = Enumerable.Repeat((byte)0xFF, PhoneSignerContract.MaxPreviewBytes).ToArray();
        var chunks = 0;
        rig.Phone.OnMessage = async (message, phone) =>
        {
            var request = Assert.IsType<PhoneSignerMessage.PreviewRequest>(message);
            Assert.Equal(rig.Card.Sha256, request.CertificateSha256);
            for (var offset = 0; offset < bytes.Length; offset += PhoneSignerContract.PreviewChunkBytes, chunks++)
                await phone.SendAsync(new PhoneSignerMessage.PreviewChunk(request.Id, request.CertificateSha256, offset, bytes.Length,
                    bytes[offset..Math.Min(bytes.Length, offset + PhoneSignerContract.PreviewChunkBytes)]));
        };
        Assert.True(rig.Session.SupportsPreview);
        Assert.False(rig.Phone.Received.Reader.TryPeek(out _));
        Assert.Equal(bytes, await rig.Session.RequestPreviewAsync(rig.Card.Certificate));
        Assert.Equal(29, chunks);
        Assert.Equal(bytes, await rig.Session.RequestPreviewAsync(rig.Card.Certificate)); // the slot is free again
    }

    [Fact]
    public async Task Refusals_that_need_no_message_send_none()
    {
        var older = await ConnectAsync(supports: false);
        await Expect(PhoneSignerFailureCode.Unsupported, older.Session.RequestPreviewAsync(older.Card.Certificate));
        var empty = await ConnectAsync(noCard: true);
        await Expect(PhoneSignerFailureCode.NoCard, empty.Session.RequestPreviewAsync(empty.Card.Certificate));
        var other = await ConnectAsync();
        await Expect(PhoneSignerFailureCode.CardChanged, other.Session.RequestPreviewAsync([0]));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => other.Session.RequestPreviewAsync(other.Card.Certificate, new CancellationToken(true)));
        foreach (var rig in (Rig[])[older, empty, other]) Assert.False(rig.Phone.Received.Reader.TryPeek(out _));
        other.Session.Close();
        Assert.False(other.Session.SupportsPreview);
        await Expect(PhoneSignerFailureCode.ConnectionLost, other.Session.RequestPreviewAsync(other.Card.Certificate));
    }

    [Fact]
    public async Task What_the_phone_answers_is_reported_once_and_frees_the_slot()
    {
        var rig = await ConnectAsync();
        foreach (var code in (PhoneSignerFailureCode[])[PhoneSignerFailureCode.Declined, PhoneSignerFailureCode.InvalidRequest, PhoneSignerFailureCode.CardChanged])
        {
            var request = rig.Session.RequestPreviewAsync(rig.Card.Certificate);
            var id = (await Next<PhoneSignerMessage.PreviewRequest>(rig)).Id;
            await rig.Phone.SendAsync(new PhoneSignerMessage.Failure("stale", PhoneSignerFailureCode.Busy));
            await rig.Phone.SendAsync(new PhoneSignerMessage.Failure(id, code));
            await Expect(code, request);
        }
        Assert.True(rig.Session.IsOpen);
        Assert.False(rig.Phone.Received.Reader.TryPeek(out _)); // no retry
    }

    [Fact]
    public async Task Invalid_chunks_end_the_request_and_another_requests_bytes_are_ignored()
    {
        var rig = await ConnectAsync();
        const int size = PhoneSignerContract.PreviewChunkBytes;
        string hash = rig.Card.Sha256, other = Convert.ToHexStringLower(SHA256.HashData([]));
        foreach (var (digest, offset, total, count) in ((string, long, long, int)[])[
                     (other, 0, 1, 1), (hash, long.MinValue, 1, 1), (hash, 0, long.MaxValue, 1), (hash, 0, 0, 0),
                     (hash, 1, 2, 1), (hash, 0, 3, 2), (hash, 0, size + 1, size + 1), (hash, size, size + 2, 2), (hash, size, size + 1, 0)])
        {
            var request = rig.Session.RequestPreviewAsync(rig.Card.Certificate);
            var id = (await Next<PhoneSignerMessage.PreviewRequest>(rig)).Id;
            await rig.Phone.SendAsync(new PhoneSignerMessage.PreviewChunk("stale", hash, 0, 1, [1]));
            if (offset == size) await rig.Phone.SendAsync(new PhoneSignerMessage.PreviewChunk(id, hash, 0, size + 1, new byte[size]));
            await rig.Phone.SendAsync(new PhoneSignerMessage.PreviewChunk(id, digest, offset, total, new byte[count]));
            await Expect(digest == hash ? PhoneSignerFailureCode.InvalidRequest : PhoneSignerFailureCode.CardChanged, request);
            Assert.Equal(id, (await Next<PhoneSignerMessage.Cancel>(rig)).Id);
        }
        Assert.True(rig.Session.IsOpen);
    }

    [Fact]
    public async Task Cancelling_withdraws_it_and_signing_waits_its_turn()
    {
        var rig = await ConnectAsync();
        using var source = new CancellationTokenSource();
        var request = rig.Session.RequestPreviewAsync(rig.Card.Certificate, source.Token);
        var id = (await Next<PhoneSignerMessage.PreviewRequest>(rig)).Id;
        await Expect(PhoneSignerFailureCode.Busy, rig.Session.RequestPreviewAsync(rig.Card.Certificate));
        await Expect(PhoneSignerFailureCode.Busy, rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate));
        source.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => request);
        Assert.Equal(id, (await Next<PhoneSignerMessage.Cancel>(rig)).Id);

        // And the other way round.
        using var signing = new CancellationTokenSource();
        var signature = rig.Session.SignAsync(rig.Card.Request(), rig.Card.Certificate, cancellation: signing.Token);
        await Next<PhoneSignerMessage.Sign>(rig);
        await Expect(PhoneSignerFailureCode.Busy, rig.Session.RequestPreviewAsync(rig.Card.Certificate));
        signing.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => signature);
    }

    [Fact]
    public async Task A_timeout_another_card_and_a_lost_link_end_the_request()
    {
        var slow = await ConnectAsync(limit: TimeSpan.FromMilliseconds(200));
        await Expect(PhoneSignerFailureCode.Cancelled, slow.Session.RequestPreviewAsync(slow.Card.Certificate));
        var asked = await Next<PhoneSignerMessage.PreviewRequest>(slow);
        Assert.Equal(asked.Id, (await Next<PhoneSignerMessage.Cancel>(slow)).Id);

        foreach (var (certificate, supports) in ((bool, bool)[])[(false, true), (true, false)])
        {
            var rig = await ConnectAsync();
            var request = rig.Session.RequestPreviewAsync(rig.Card.Certificate);
            var id = (await Next<PhoneSignerMessage.PreviewRequest>(rig)).Id;
            await rig.Phone.SendAsync(new PhoneSignerMessage.Identity(certificate ? rig.Card.Certificate : null, "Phone", supports));
            await Expect(PhoneSignerFailureCode.CardChanged, request);
            Assert.Equal(id, (await Next<PhoneSignerMessage.Cancel>(rig)).Id);
        }

        var lost = await ConnectAsync();
        var last = lost.Session.RequestPreviewAsync(lost.Card.Certificate);
        await Next<PhoneSignerMessage.PreviewRequest>(lost);
        lost.Phone.Drop();
        await Expect(PhoneSignerFailureCode.ConnectionLost, last);
    }

    [Fact]
    public void Messages_have_one_spelling_and_refuse_anything_else()
    {
        var hash = new string('a', 64);
        string Text(PhoneSignerMessage message) => Encoding.UTF8.GetString(message.Encode());
        Assert.Equal("{\"name\":\"P\",\"type\":\"identity\"}", Text(new PhoneSignerMessage.Identity(null, "P")));
        Assert.Equal("{\"certificate\":\"AQID\",\"name\":\"P\",\"token\":\"epass2003\",\"type\":\"identity\"}",
            Text(new PhoneSignerMessage.Identity([1, 2, 3], "P", Token: TokenFamily.EPass2003)));
        Assert.Equal("{\"name\":\"P\",\"type\":\"identity\"}", Text(new PhoneSignerMessage.Identity(null, "P", Token: TokenFamily.EPass2003)));
        Assert.Equal("{\"name\":\"P\",\"supportsPreview\":true,\"type\":\"identity\"}", Text(new PhoneSignerMessage.Identity(null, "P", true)));
        Assert.Equal($"{{\"certificateSHA256\":\"{hash}\",\"id\":\"1\",\"type\":\"previewRequest\"}}", Text(new PhoneSignerMessage.PreviewRequest("1", hash)));
        Assert.Equal($"{{\"certificateSHA256\":\"{hash}\",\"chunk\":\"////\",\"id\":\"1\",\"offset\":0,\"total\":3,\"type\":\"previewChunk\"}}",
                     Text(new PhoneSignerMessage.PreviewChunk("1", hash, 0, 3, [255, 255, 255])));

        PhoneSignerMessage Decode(string text) => PhoneSignerMessage.Decode(Encoding.UTF8.GetBytes(text));
        Assert.Equal(new PhoneSignerMessage.PreviewRequest("1", hash), Decode($"{{\"type\":\"previewRequest\",\"id\":\"1\",\"certificateSHA256\":\"{hash}\"}}"));
        Assert.False(Assert.IsType<PhoneSignerMessage.Identity>(Decode("{\"type\":\"identity\",\"name\":\"P\",\"supportsPreview\":null}")).SupportsPreview);
        foreach (var bad in (string[])[
                     "{\"type\":\"identity\",\"name\":\"P\",\"supportsPreview\":1}",
                     $"{{\"type\":\"previewRequest\",\"id\":\"\",\"certificateSHA256\":\"{hash}\"}}",
                     $"{{\"type\":\"previewRequest\",\"id\":\"{new string('x', 65)}\",\"certificateSHA256\":\"{hash}\"}}",
                     $"{{\"type\":\"previewRequest\",\"id\":\"1\",\"certificateSHA256\":\"{hash.ToUpperInvariant()}\"}}",
                     "{\"type\":\"previewRequest\",\"id\":\"1\"}",
                     $"{{\"type\":\"previewChunk\",\"id\":\"1\",\"certificateSHA256\":\"{hash}\",\"total\":1,\"chunk\":\"AA==\"}}",
                     $"{{\"type\":\"previewChunk\",\"id\":\"1\",\"certificateSHA256\":\"{hash}\",\"offset\":0.5,\"total\":1,\"chunk\":\"AA==\"}}",
                     $"{{\"type\":\"previewChunk\",\"id\":\"1\",\"certificateSHA256\":\"{hash}\",\"offset\":0,\"total\":1,\"chunk\":1}}"])
            Assert.Throws<PhoneSignerMessageException>(() => Decode(bad));
    }
}
