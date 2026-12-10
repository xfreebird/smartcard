using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.PhoneSignerVectors;

namespace MoldSign.Core.Tests;

/// <summary>
/// spec/vectors/phone-signer.json (PS-11): the C# port must produce the bytes of the Swift reference for the
/// handshakes, the connection code, channel records and messages.
/// </summary>
public class PhoneSignerVectorTests
{
    private static PhoneSignerIdentityKey ComputerIdentity => new(Key("computerIdentity"));

    [Fact]
    public void Compressed_points_and_key_agreement_match()
    {
        var keys = Root.GetProperty("keys");
        foreach (var name in (string[])["computerIdentity", "phoneIdentity", "computerEphemeral", "phoneEphemeral"])
        {
            var point = keys.GetProperty(name).Bytes("public");
            Assert.Equal(point, Key(name).PublicPoint);
            Assert.True(PhoneSignerPrimitives.IsPoint(point));
            var (x, y) = PhoneSignerPrimitives.Decompress(point)!.Value;
            Assert.Equal(point, PhoneSignerPrimitives.Compress(x, y));
        }
        var ecdh = Root.GetProperty("ecdh");
        Assert.Equal(ecdh.Bytes("es"), Key("computerEphemeral").Agree(Key("phoneIdentity").PublicPoint));
        Assert.Equal(ecdh.Bytes("ss"), Key("computerIdentity").Agree(Key("phoneIdentity").PublicPoint));
        Assert.Equal(ecdh.Bytes("ee"), Key("computerEphemeral").Agree(Key("phoneEphemeral").PublicPoint));
        Assert.Equal(ecdh.Bytes("se"), Key("computerIdentity").Agree(Key("phoneEphemeral").PublicPoint));
        // Both sides of an agreement reach the same bytes.
        Assert.Equal(ecdh.Bytes("es"), Key("phoneIdentity").Agree(Key("computerEphemeral").PublicPoint));
    }

    [Fact]
    public void Points_off_the_curve_are_refused()
    {
        var point = Key("phoneIdentity").PublicPoint;
        Assert.False(PhoneSignerPrimitives.IsPoint(point.AsSpan(1)));
        Assert.False(PhoneSignerPrimitives.IsPoint([0x04, .. point.AsSpan(1)]));
        Assert.False(PhoneSignerPrimitives.IsPoint([0x02, .. Enumerable.Repeat((byte)0xFF, 32)]));
        // x = 1 has no point on P-256.
        var off = new byte[33];
        (off[0], off[32]) = (0x02, 0x01);
        Assert.False(PhoneSignerPrimitives.IsPoint(off));
        Assert.Throws<PhoneSignerHandshakeException>(() => Key("computerIdentity").Agree(off));
        Assert.Throws<PhoneSignerHandshakeException>(() => new PhoneSignerComputerHandshake(ComputerIdentity, off));
    }

    [Fact]
    public void A_stored_identity_key_reads_back()
    {
        var identity = new PhoneSignerIdentityKey();
        var restored = new PhoneSignerIdentityKey(identity.Export());
        Assert.Equal(identity.PublicKey, restored.PublicKey);
        Assert.Equal(33, identity.PublicKey.Length);
        var peer = PhoneSignerEcKey.Create();
        Assert.Equal(identity.Key.Agree(peer.PublicPoint), peer.Agree(restored.PublicKey));
    }

    /// <summary>Replays one side of a stored conversation: seals what the computer sent, opens what the phone sent.</summary>
    private static void Replay(JsonElement records, PhoneSignerChannel channel)
    {
        foreach (var record in records.EnumerateArray())
        {
            var plaintext = Encoding.UTF8.GetBytes(record.Text("plaintext"));
            if (record.Text("from") == "computer") Assert.Equal(record.Text("record"), Hex(channel.Seal(plaintext)));
            else Assert.Equal(plaintext, channel.OpenBytes(record.Bytes("record")));

            // This port reads the message and writes the same JSON value back, whatever the spelling.
            var message = PhoneSignerMessage.Decode(plaintext);
            using var stored = JsonDocument.Parse(plaintext);
            using var written = JsonDocument.Parse(message.Encode());
            Assert.True(JsonElement.DeepEquals(stored.RootElement, written.RootElement), record.Text("plaintext"));
        }
    }

    [Fact]
    public void Session_handshake_and_records_match()
    {
        var session = Root.GetProperty("session");
        var handshake = new PhoneSignerComputerHandshake(ComputerIdentity, Key("phoneIdentity").PublicPoint, Key("computerEphemeral"));
        Assert.Equal(session.Text("offer"), Hex(handshake.Offer));
        Replay(session.GetProperty("records"), handshake.Finish(session.Bytes("answer")));
    }

    [Fact]
    public void Session_answers_that_are_not_the_paired_phone_are_refused()
    {
        var session = Root.GetProperty("session");
        PhoneSignerComputerHandshake Fresh() => new(ComputerIdentity, Key("phoneIdentity").PublicPoint, Key("computerEphemeral"));
        var answer = session.Bytes("answer");
        Assert.Equal(PhoneSignerHandshakeFailure.UnknownPeer,
                     Assert.Throws<PhoneSignerHandshakeException>(() => Fresh().Finish(Root.Bytes("reject"))).Failure);
        Assert.Equal(PhoneSignerHandshakeFailure.Malformed,
                     Assert.Throws<PhoneSignerHandshakeException>(() => Fresh().Finish(answer.AsSpan(1))).Failure);
        var altered = (byte[])answer.Clone();
        altered[^1] ^= 1;
        Assert.Equal(PhoneSignerHandshakeFailure.AuthenticationFailed,
                     Assert.Throws<PhoneSignerHandshakeException>(() => Fresh().Finish(altered)).Failure);
        // The same answer for another computer's offer.
        var other = new PhoneSignerComputerHandshake(new PhoneSignerIdentityKey(), Key("phoneIdentity").PublicPoint, Key("computerEphemeral"));
        Assert.Equal(PhoneSignerHandshakeFailure.AuthenticationFailed,
                     Assert.Throws<PhoneSignerHandshakeException>(() => other.Finish(answer)).Failure);
    }

    [Fact]
    public void Pairing_link_handshake_code_and_records_match()
    {
        var stored = Root.GetProperty("pairing");
        var pairing = new PhoneSignerComputerPairing(ComputerIdentity, stored.Text("computerName"), Key("computerEphemeral"),
                                                     stored.Bytes("secret"), stored.Bytes("nonce"));
        Assert.Equal(stored.Text("url"), pairing.Pairing.Url);
        Assert.Equal(stored.Text("offer"), Hex(pairing.Offer));
        var answer = pairing.Finish(stored.Bytes("answer"));
        Assert.Equal(stored.Text("code"), answer.Code);
        Assert.Equal(stored.Text("phoneName"), answer.PhoneName);
        Assert.Equal(Key("phoneIdentity").PublicPoint, answer.PhoneKey);
        Assert.Equal(stored.Bytes("nonce"), answer.Nonce);
        Replay(stored.GetProperty("records"), answer.Channel);
    }

    [Fact]
    public void Pairing_answers_without_the_scanned_secret_are_refused()
    {
        var stored = Root.GetProperty("pairing");
        var wrongSecret = stored.Bytes("secret");
        wrongSecret[0] ^= 1;
        var pairing = new PhoneSignerComputerPairing(ComputerIdentity, stored.Text("computerName"), Key("computerEphemeral"),
                                                     wrongSecret, stored.Bytes("nonce"));
        Assert.Equal(PhoneSignerHandshakeFailure.AuthenticationFailed,
                     Assert.Throws<PhoneSignerHandshakeException>(() => pairing.Finish(stored.Bytes("answer"))).Failure);
        Assert.Equal(PhoneSignerHandshakeFailure.UnknownPeer,
                     Assert.Throws<PhoneSignerHandshakeException>(() => pairing.Finish(Root.Bytes("reject"))).Failure);
    }

    [Fact]
    public void The_test_phone_speaks_the_reference_protocol()
    {
        var phone = new TestPhone { Identity = Key("phoneIdentity"), Name = Root.GetProperty("pairing").Text("phoneName") };
        var session = Root.GetProperty("session");
        var (answer, channel) = phone.Answer(session.Bytes("offer"), [Key("computerIdentity").PublicPoint], Key("phoneEphemeral"));
        Assert.Equal(session.Text("answer"), Hex(answer));
        Assert.IsType<PhoneSignerMessage.Hello>(channel!.Open(session.GetProperty("records")[0].Bytes("record")));
        Assert.Equal(Root.Bytes("reject"), phone.Answer(session.Bytes("offer"), [Key("computerEphemeral").PublicPoint]).Answer);

        var pairing = Root.GetProperty("pairing");
        var paired = phone.AnswerPairing(pairing.Bytes("offer"), Key("computerIdentity").PublicPoint, pairing.Bytes("secret"),
                                         Key("phoneEphemeral"));
        Assert.Equal(pairing.Text("answer"), Hex(paired.Answer));
        Assert.True(paired.Accepts(pairing.Text("code"), pairing.Bytes("nonce")));
        Assert.False(paired.Accepts("000000", pairing.Bytes("nonce")));
        Assert.False(paired.Accepts(pairing.Text("code"), new byte[16]));
    }

    [Fact]
    public void Records_out_of_order_altered_or_reflected_do_not_open()
    {
        var session = Root.GetProperty("session");
        var records = session.GetProperty("records").EnumerateArray().ToArray();
        PhoneSignerChannel Fresh() =>
            new PhoneSignerComputerHandshake(ComputerIdentity, Key("phoneIdentity").PublicPoint, Key("computerEphemeral"))
                .Finish(session.Bytes("answer"));
        var fromPhone = records.Where(record => record.Text("from") == "phone").Select(record => record.Bytes("record")).ToArray();

        var replayed = Fresh();
        replayed.OpenBytes(fromPhone[0]);
        Assert.Throws<PhoneSignerHandshakeException>(() => replayed.OpenBytes(fromPhone[0]));
        Assert.Throws<PhoneSignerHandshakeException>(() => Fresh().OpenBytes(fromPhone[1]));   // the first one was dropped
        var altered = (byte[])fromPhone[0].Clone();
        altered[5] ^= 0x80;
        Assert.Throws<PhoneSignerHandshakeException>(() => Fresh().OpenBytes(altered));
        // What the computer sent does not open as something the phone said.
        Assert.Throws<PhoneSignerHandshakeException>(() => Fresh().OpenBytes(records[0].Bytes("record")));
        Assert.Throws<PhoneSignerHandshakeException>(() => Fresh().OpenBytes([0x20]));
    }

    [Fact]
    public void Names_are_clipped_the_same_way()
    {
        foreach (var name in Root.GetProperty("names").EnumerateArray())
        {
            Assert.Equal(name.Text("document"), PhoneSignerContract.DocumentName(name.Text("input")));
            Assert.Equal(name.Text("display"), PhoneSignerContract.DisplayName(name.Text("input")));
        }
        Assert.Equal("-", PhoneSignerContract.DeviceName("  \u0007 "));
        Assert.Equal(PhoneSignerContract.MaxNameLength, PhoneSignerContract.ScalarCount(PhoneSignerContract.DisplayName(string.Concat(Enumerable.Repeat("😀", 300)))));
        Assert.Equal(PhoneSignerContract.MaxDocumentNameLength, PhoneSignerContract.ScalarCount(PhoneSignerContract.DocumentName(string.Concat(Enumerable.Repeat("😀", 90)) + ".pdf")));
    }

    [Fact]
    public void Only_complete_digest_infos_are_accepted()
    {
        var digests = Root.GetProperty("digestInfo");
        Assert.Equal(HashAlgorithmName.SHA256, PhoneSignerDigestPolicy.Algorithm(digests.Bytes("sha256")));
        Assert.Equal(HashAlgorithmName.SHA1, PhoneSignerDigestPolicy.Algorithm(digests.Bytes("sha1")));
        Assert.Equal(digests.Bytes("sha256"), DigestInfo.Sha256("document"u8));
        Assert.Equal(SHA256.HashData("document"u8), PhoneSignerDigestPolicy.Digest(digests.Bytes("sha256")));
        foreach (var refused in digests.GetProperty("refused").EnumerateArray())
        {
            Assert.Null(PhoneSignerDigestPolicy.Algorithm(Convert.FromHexString(refused.GetString()!)));
            Assert.Null(PhoneSignerDigestPolicy.Digest(Convert.FromHexString(refused.GetString()!)));
        }
    }

    [Fact]
    public void Messages_outside_the_contract_are_refused()
    {
        foreach (var text in Root.GetProperty("refusedMessages").EnumerateArray())
            Assert.Throws<PhoneSignerMessageException>(() => PhoneSignerMessage.Decode(Encoding.UTF8.GetBytes(text.GetString()!)));
        foreach (var text in (string[])["[]", "\"hello\"", """{"type":"hello","name":"x","version":"1"}""",
                                        """{"type":"cancel","id":"1","index":"0"}""", """{"type":"cancel","id":""}""",
                                        """{"type":"identity","name":"x","certificate":"AA =="}"""])
            Assert.Throws<PhoneSignerMessageException>(() => PhoneSignerMessage.Decode(Encoding.UTF8.GetBytes(text)));
        Assert.Throws<PhoneSignerMessageException>(() => PhoneSignerMessage.Decode(new byte[PhoneSignerContract.MaxMessageBytes + 1]));
        // Fields this port does not know are ignored; an unknown failure code still ends the request.
        var failure = Assert.IsType<PhoneSignerMessage.Failure>(
            PhoneSignerMessage.Decode("""{"type":"failure","id":"1","code":"fromTheFuture","extra":[1,2]}"""u8));
        Assert.Equal(PhoneSignerFailureCode.CardError, failure.Code);
    }

    [Fact]
    public void Requests_are_bounded_before_they_are_sent()
    {
        var digest = Root.GetProperty("digestInfo").Bytes("sha256");
        var hash = new string('a', 64);
        PhoneSignerSignRequest Request(int index = 0, IEnumerable<string>? documents = null, string? certificate = null,
                                       byte[]? digestInfo = null, string id = "1") =>
            new("b", index, documents ?? ["a.pdf"], certificate ?? hash, digestInfo ?? digest, id);
        Assert.True(Request().IsWellFormed);
        Assert.False(Request(index: 1).IsWellFormed);
        Assert.False(Request(index: -1).IsWellFormed);
        Assert.False(Request(documents: []).IsWellFormed);
        Assert.False(Request(certificate: "abc").IsWellFormed);
        Assert.False(Request(certificate: new string('g', 64)).IsWellFormed);
        Assert.False(Request(digestInfo: digest[..^1]).IsWellFormed);
        Assert.False(Request(id: "").IsWellFormed);
        Assert.False(Request(id: new string('x', 65)).IsWellFormed);
        Assert.Equal(hash, Request(certificate: hash.ToUpperInvariant()).CertificateSha256);
        // More names than one approval may list are cut, and a full batch of the longest names still fits a record.
        var many = Enumerable.Range(0, 80).Select(number => string.Concat(Enumerable.Repeat("😀", 70)) + number + ".pdf").ToArray();
        var full = Request(index: 49, documents: many);
        Assert.Equal(PhoneSignerContract.MaxDocuments, full.Documents.Count);
        Assert.True(full.IsWellFormed);
        var encoded = new PhoneSignerMessage.Sign(full).Encode();
        Assert.InRange(encoded.Length, 1, PhoneSignerContract.MaxMessageBytes);
        Assert.Equal(full.Documents, Assert.IsType<PhoneSignerMessage.Sign>(PhoneSignerMessage.Decode(encoded)).Request.Documents);
        // A request that lists more than the limit is refused whole, not clipped into an acceptable one.
        var oversized = $$"""{"type":"sign","id":"1","batch":"b","index":0,"documents":[{{string.Join(',', Enumerable.Repeat("\"a\"", 51))}}],"certificateSHA256":"{{hash}}","digestInfo":"{{Convert.ToBase64String(digest)}}"}""";
        Assert.Throws<PhoneSignerMessageException>(() => PhoneSignerMessage.Decode(Encoding.UTF8.GetBytes(oversized)));
    }

    [Fact]
    public void Records_are_framed_and_reassembled_from_any_chunking()
    {
        foreach (var frame in Root.GetProperty("frames").EnumerateArray())
            Assert.Equal(frame.Text("framed"), Hex(PhoneSignerRecordStream.Frame(frame.Bytes("record"))));
        var records = new[] { new byte[] { 0x20, 1, 2 }, RandomNumberGenerator.GetBytes(700), RandomNumberGenerator.GetBytes(PhoneSignerRecordStream.MaxRecordBytes) };
        var wire = records.SelectMany(record => PhoneSignerRecordStream.Frame(record)).ToArray();
        foreach (var size in (int[])[1, 2, 3, 20, 182, 509, wire.Length])
        {
            var stream = new PhoneSignerRecordStream();
            var seen = PhoneSignerRecordStream.Pieces(wire, size).SelectMany(piece => stream.Append(piece)).ToArray();
            Assert.Equal(records, seen);
        }
        // No piece is longer than an attribute value, even when the packet size would allow it (517 - 3).
        Assert.Equal([512, 512, 276], PhoneSignerRecordStream.Pieces(new byte[1300], 514).Select(piece => piece.Length));
        Assert.Equal([512, 1], PhoneSignerRecordStream.Pieces(new byte[513], 4096).Select(piece => piece.Length));
        Assert.Throws<ArgumentException>(() => PhoneSignerRecordStream.Frame([]));
        Assert.Throws<ArgumentException>(() => PhoneSignerRecordStream.Frame(new byte[PhoneSignerRecordStream.MaxRecordBytes + 1]));
        Assert.Throws<InvalidDataException>(() => new PhoneSignerRecordStream().Append([0x00, 0x00]));
        Assert.Throws<InvalidDataException>(() => new PhoneSignerRecordStream().Append([0x40, 0x01, 0x00]));
    }

    [Fact]
    public void Qr_codes_match_the_reference_module_for_module()
    {
        var codes = Qr.GetProperty("codes").EnumerateArray().ToArray();
        Assert.NotEmpty(codes);
        foreach (var stored in codes)
        {
            var code = QrCode.Create(stored.Text("text"))!;
            Assert.Equal(stored.GetProperty("version").GetInt32(), code.Version);
            Assert.Equal(stored.GetProperty("mask").GetInt32(), code.Mask);
            Assert.Equal(stored.GetProperty("rows").EnumerateArray().Select(row => row.GetString()!).ToArray(), code.Rows());
            Assert.Equal(code.Version * 4 + 17, code.Size);
            Assert.True(code[0, 0] && code[code.Size - 1, 0] && code[0, code.Size - 1] && !code[1, 1]);
        }
        Assert.Equal(1, QrCode.Create(new string('x', 14))!.Version);
        Assert.Equal(2, QrCode.Create(new string('x', 15))!.Version);
        Assert.Equal(40, QrCode.Create(new byte[2331])!.Version);
        Assert.Null(QrCode.Create(new byte[2332]));
    }
}
