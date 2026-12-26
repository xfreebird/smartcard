using System.Collections;
using System.Text;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using Org.BouncyCastle.Security;
using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // The Swift reference fixes all randomness here. No radio, local identity store,
    // card reader or PIN provider is involved in either exchange.
    private static void CheckPhone()
    {
        var vector = Load("phone-signer.json");
        var keys = (Fields)vector["keys"];
        PhoneSignerEcKey Key(string name)
        {
            var entry = (Fields)keys[name];
            var scalar = Bytes(entry, "private");
            try { return PhoneSignerEcKey.FromScalar(scalar, Bytes(entry, "public")); }
            finally { Array.Clear(scalar, 0, scalar.Length); }
        }

        using var computer = Key("computerIdentity");
        using var ephemeral = Key("computerEphemeral");
        using var phone = Key("phoneIdentity");
        using var other = Key("phoneEphemeral");
        var ecdh = (Fields)vector["ecdh"];
        void Agreement(string name, PhoneSignerEcKey local, PhoneSignerEcKey peer)
        {
            var secret = local.Agree(peer.PublicPoint);
            try { Match(ecdh, name, secret); }
            finally { Array.Clear(secret, 0, secret.Length); }
        }
        Agreement("es", ephemeral, phone);
        Agreement("ss", computer, phone);
        Agreement("ee", ephemeral, other);
        Agreement("se", computer, other);

        var identity = new PhoneSignerIdentityKey(computer);
        var stored = (Fields)vector["session"];
        var handshake = new PhoneSignerComputerHandshake(identity, phone.PublicPoint, ephemeral);
        Match(stored, "offer", handshake.Offer);
        var channel = handshake.Finish(Bytes(stored, "answer"));
        byte[]? lastReply = null;
        foreach (Fields item in (IEnumerable)stored["records"])
        {
            var plain = Encoding.UTF8.GetBytes((string)item["plaintext"]);
            if ((string)item["from"] == "computer") Match(item, "record", channel.Seal(plain));
            else
            {
                lastReply = Bytes(item, "record");
                Require(channel.OpenBytes(lastReply).SequenceEqual(plain), "phone record");
            }
        }
        try
        {
            channel.OpenBytes(lastReply ?? throw new InvalidOperationException());
            Require(false, "phone replay rejection");
        }
        catch (PhoneSignerHandshakeException error) when (error.Failure == PhoneSignerHandshakeFailure.AuthenticationFailed) { }

        var pairing = (Fields)vector["pairing"];
        var secret = Bytes(pairing, "secret");
        var nonce = Bytes(pairing, "nonce");
        var toComputer = Bytes(pairing, "toComputer");
        var toPhone = Bytes(pairing, "toPhone");
        try
        {
            var offer = new PhoneSignerComputerPairing(identity, (string)pairing["computerName"], ephemeral, secret, nonce);
            Require(offer.Pairing.Url == (string)pairing["url"], "phone pairing URL");
            var peer = new PhoneSignerChannel(toComputer, toPhone, Bytes(pairing, "transcript"));
            CheckPhoneSignature(pairing, offer, peer, phone.PublicPoint, Bytes((Fields)vector["digestInfo"], "sha256"));
        }
        finally
        {
            foreach (var bytes in new[] { secret, nonce, toComputer, toPhone })
                Array.Clear(bytes, 0, bytes.Length);
        }
    }

    private static void CheckPhoneSignature(Fields pairing, PhoneSignerComputerPairing offer, PhoneSignerChannel peer,
        byte[] phoneKey, byte[] digestInfo)
    {
        var card = Issue(5, "Phone", false);
        var certificate = card.Cert.GetEncoded();
        var hash = Hex.Encode(PhoneSignerPrimitives.Sha256(certificate)).ToLowerInvariant();
        var document = Encoding.ASCII.GetBytes("document");
        Require(digestInfo.SequenceEqual(DigestInfo.Sha256(document)), "phone digest vector");
        var name = (string)pairing["computerName"];
        var peerName = (string)pairing["phoneName"];
        var displayed = 0;
        var step = 0;
        var closed = 0;

        // The simulated phone uses the reference directional keys. It accepts exactly
        // one pairing, announcement and matching signature request, in that order.
        byte[] Respond(byte[] record)
        {
            if (++step == 1)
            {
                Match(pairing, "offer", record);
                return Bytes(pairing, "answer");
            }
            var message = peer.Open(record);
            switch (step)
            {
                case 2 when message is PhoneSignerMessage.Pair pair && pair.Name == name && displayed == 1:
                    return peer.Seal(new PhoneSignerMessage.PairingCode((string)pairing["code"]));
                case 3 when message is PhoneSignerMessage.Paired { Nonce: { } revealed }:
                    Match(pairing, "nonce", revealed);
                    return peer.Seal(new PhoneSignerMessage.Paired(null));
                case 4 when message is PhoneSignerMessage.Hello hello && hello.Name == name &&
                    hello.Version == PhoneSignerContract.ProtocolVersion:
                    return peer.Seal(new PhoneSignerMessage.Identity(certificate, peerName));
                case 5 when message is PhoneSignerMessage.Sign sign:
                    var request = sign.Request;
                    Require(request.IsWellFormed && request.CertificateSha256 == hash &&
                        request.Batch == "fixture" && request.Index == 0 && request.Origin == null &&
                        request.Documents.Single() == "fixture.pdf" && request.DigestInfo.SequenceEqual(digestInfo),
                        "phone bound request");
                    var rsa = SignerUtilities.GetSigner("SHA256WITHRSA");
                    rsa.Init(true, card.Key.Private);
                    rsa.BlockUpdate(document, 0, document.Length);
                    return peer.Seal(new PhoneSignerMessage.Signature(request.Id, rsa.GenerateSignature(), certificate));
                default: throw new InvalidOperationException();
            }
        }

        var stream = new PhoneSignerRecordStream();
        PhoneSignerRecordLink? link = null;
        link = new PhoneSignerRecordLink(frame =>
        {
            var response = Respond(stream.Append(frame).Single());
            foreach (var piece in PhoneSignerRecordStream.Pieces(PhoneSignerRecordStream.Frame(response), 20))
                link!.Received(piece);
            return Task.CompletedTask;
        }, () => Interlocked.Increment(ref closed));
        var limit = TimeSpan.FromSeconds(10);
        using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        using var stop = lifetime.Token.Register(link.Close);
        PhoneSignerComputerSession? session = null;
        try
        {
            session = PhoneSignerComputerSession.PairAsync(link, offer, name, (phoneName, code, attempts) =>
            {
                Require(++displayed == 1 && phoneName == peerName && code == (string)pairing["code"] && attempts == null,
                    "phone pairing confirmation");
                return Task.CompletedTask;
            }, new PhoneSignerTimeouts(limit, limit, limit)).GetAwaiter().GetResult();
            var signer = LegacyPhoneSigner.Capture(session) ?? throw new InvalidOperationException();
            Require(session.PhoneKey.SequenceEqual(phoneKey) && signer.Certificate.SequenceEqual(certificate),
                "phone certificate selection");
            var signature = Task.Run(() => signer.SignDigest("fixture", 0, ["fixture.pdf"], digestInfo,
                cancellation: lifetime.Token)).GetAwaiter().GetResult();
            Require(step == 5 && PhoneSignerDigestPolicy.Verify(signature, digestInfo, certificate),
                "phone signature");
            session.Close();
            Require(!signer.IsCurrent && closed == 1, "phone session invalidation");
        }
        finally
        {
            session?.Close();
            link.Close();
        }
    }
}
