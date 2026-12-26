using System.Buffers.Binary;
using System.Text;

namespace MoldSign.Core.PhoneSigner;

// Phone-signer link encryption (spec/phone-signer.md §3): the computer's half, ported from the Swift
// reference (MoldSignKit/PhoneSigner/PhoneSignerCrypto.swift). Windows is only ever the computer (PS-10).

public enum PhoneSignerHandshakeFailure
{
    /// <summary>A record that breaks the contract.</summary>
    Malformed,
    /// <summary>The phone answered "I am not the phone you are looking for" (record <c>0F</c>).</summary>
    UnknownPeer,
    /// <summary>A record that does not open with the keys both sides must share.</summary>
    AuthenticationFailed,
}

public sealed class PhoneSignerHandshakeException(PhoneSignerHandshakeFailure failure, Exception? inner = null)
    : Exception($"Phone signer handshake: {failure}", inner)
{
    public PhoneSignerHandshakeFailure Failure { get; } = failure;
}

internal static class PhoneSignerRecordType
{
    public const byte SessionOffer = 0x01, SessionAnswer = 0x02, PairingOffer = 0x11, PairingAnswer = 0x12, Message = 0x20;
    /// <summary>Phone → computer instead of an answer.</summary>
    public const byte Reject = 0x0F;
}

/// <summary>This computer's long-term key. It stays in the user's protected storage on this device.</summary>
public sealed class PhoneSignerIdentityKey
{
    internal PhoneSignerEcKey Key { get; }

    public PhoneSignerIdentityKey() => Key = PhoneSignerEcKey.Create();

    public PhoneSignerIdentityKey(ReadOnlySpan<byte> exported) => Key = PhoneSignerEcKey.Import(exported);

    internal PhoneSignerIdentityKey(PhoneSignerEcKey key) => Key = key;

    public byte[] Export() => Key.Export();

    /// <summary>Compressed point, 33 bytes: what the phone stores and what the QR code carries.</summary>
    public byte[] PublicKey => Key.PublicPoint;
}

/// <summary>
/// Authenticated encryption for one direction pair after a handshake. Records are strictly ordered: a
/// replayed, dropped or altered record fails authentication and the link is closed.
/// </summary>
public sealed class PhoneSignerChannel
{
    private readonly byte[] _sendKey, _receiveKey, _associatedData;
    private readonly Lock _lock = new();
    private ulong _sent, _received;

    internal PhoneSignerChannel(byte[] sendKey, byte[] receiveKey, byte[] associatedData)
    {
        _sendKey = sendKey;
        _receiveKey = receiveKey;
        _associatedData = associatedData;
    }

    public byte[] Seal(PhoneSignerMessage message) => Seal(message.Encode());

    public PhoneSignerMessage Open(ReadOnlySpan<byte> record) => PhoneSignerMessage.Decode(OpenBytes(record));

    internal byte[] Seal(ReadOnlySpan<byte> plaintext)
    {
        lock (_lock)
        {
            var body = PhoneSignerPrimitives.Seal(plaintext, _sendKey, Nonce(_sent), _associatedData);
            _sent++;
            var record = new byte[1 + body.Length];
            record[0] = PhoneSignerRecordType.Message;
            body.CopyTo(record, 1);
            return record;
        }
    }

    internal byte[] OpenBytes(ReadOnlySpan<byte> record)
    {
        if (record.Length < 1 + 16 || record[0] != PhoneSignerRecordType.Message)
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        lock (_lock)
        {
            var plaintext = PhoneSignerPrimitives.Open(record[1..], _receiveKey, Nonce(_received), _associatedData);
            _received++;
            return plaintext;
        }
    }

    /// <summary>Four zero bytes, then the record counter of this direction, big-endian.</summary>
    private static byte[] Nonce(ulong counter)
    {
        var nonce = new byte[12];
        BinaryPrimitives.WriteUInt64BigEndian(nonce.AsSpan(4), counter);
        return nonce;
    }
}

internal static class PhoneSignerKdf
{
    public static readonly byte[] Prologue = Encoding.UTF8.GetBytes("eSemnBun phone signer v1");
    /// <summary>Handshake keys are used for one message each, so their nonce is fixed.</summary>
    private static readonly byte[] s_zeroNonce = new byte[12];

    public static byte[] PublicKey(ReadOnlySpan<byte> compressed) =>
        PhoneSignerPrimitives.IsPoint(compressed)
            ? compressed.ToArray()
            : throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);

    public static byte[] Derive(byte[] material, byte[] salt, string info, int count) =>
        PhoneSignerPrimitives.Hkdf(material, salt, Encoding.UTF8.GetBytes(info), count);

    public static byte[] Hash(params byte[][] parts) => PhoneSignerPrimitives.Sha256(PhoneSignerPrimitives.Concat(parts));

    public static byte[] Seal(ReadOnlySpan<byte> plaintext, byte[] key, byte[] associatedData) =>
        PhoneSignerPrimitives.Seal(plaintext, key, s_zeroNonce, associatedData);

    public static byte[] Open(ReadOnlySpan<byte> sealedBytes, ReadOnlySpan<byte> key, byte[] associatedData) =>
        PhoneSignerPrimitives.Open(sealedBytes, key, s_zeroNonce, associatedData);

    public static byte[] Commitment(byte[] point, byte[] nonce) =>
        Hash(Prologue, Encoding.UTF8.GetBytes("pair-commit"), point, nonce);

    /// <summary>
    /// The digits the computer shows. <paramref name="key"/> is shared; <paramref name="nonce"/> stays with
    /// the computer until the owner has typed the code, so the phone cannot produce it on its own.
    /// </summary>
    public static string PairingCode(byte[] key, byte[] nonce)
    {
        var value = BinaryPrimitives.ReadUInt64BigEndian(PhoneSignerPrimitives.Hmac(key, nonce));
        ulong modulus = 1;
        for (var digit = 0; digit < PhoneSignerContract.PairingCodeLength; digit++) modulus *= 10;
        return (value % modulus).ToString(System.Globalization.CultureInfo.InvariantCulture)
            .PadLeft(PhoneSignerContract.PairingCodeLength, '0');
    }

    /// <summary>Two directional keys out of 64 derived bytes.</summary>
    public static PhoneSignerChannel ComputerChannel(ReadOnlySpan<byte> keys, byte[] associatedData) =>
        new(sendKey: keys[..32].ToArray(), receiveKey: keys[32..64].ToArray(), associatedData);
}

/// <summary>
/// Session between paired devices (§3.2):
/// <code>
///   offer  (computer → phone): 01 ‖ Ed ‖ AEAD(k1, SHA256(Sd))        k1 from DH(Ed, Sp)
///   answer (phone → computer): 02 ‖ Ep ‖ AEAD(k2, "")                k2 and both channel keys from
///                                                                     DH(Ed,Sp) ‖ DH(Sd,Sp) ‖ DH(Ed,Ep) ‖ DH(Sd,Ep)
/// </code>
/// S = long-term keys, E = fresh keys for this session; d = computer, p = phone.
/// </summary>
public sealed class PhoneSignerComputerHandshake
{
    private readonly PhoneSignerIdentityKey _identity;
    private readonly PhoneSignerEcKey _ephemeral;
    private readonly byte[] _phoneKey, _es;

    /// <summary>First record the computer sends.</summary>
    public byte[] Offer { get; }

    public PhoneSignerComputerHandshake(PhoneSignerIdentityKey identity, byte[] phoneKey)
        : this(identity, phoneKey, PhoneSignerEcKey.Create()) { }

    /// <summary><paramref name="ephemeral"/> is fresh for every session; fixed only by the golden vectors.</summary>
    internal PhoneSignerComputerHandshake(PhoneSignerIdentityKey identity, byte[] phoneKey, PhoneSignerEcKey ephemeral)
    {
        _identity = identity;
        _ephemeral = ephemeral;
        _phoneKey = PhoneSignerKdf.PublicKey(phoneKey);
        var point = ephemeral.PublicPoint;
        _es = ephemeral.Agree(_phoneKey);
        var salt = PhoneSignerKdf.Hash(PhoneSignerKdf.Prologue, [PhoneSignerRecordType.SessionOffer], point);
        var k1 = PhoneSignerKdf.Derive(_es, salt, "m1", 32);
        var sealedIdentity = PhoneSignerKdf.Seal(PhoneSignerPrimitives.Sha256(identity.PublicKey), k1, point);
        Offer = PhoneSignerPrimitives.Concat([PhoneSignerRecordType.SessionOffer], point, sealedIdentity);
    }

    /// <summary>Checks the phone's answer; the returned channel is ready for <c>hello</c>.</summary>
    public PhoneSignerChannel Finish(ReadOnlySpan<byte> answer)
    {
        if (answer.Length > 0 && answer[0] == PhoneSignerRecordType.Reject)
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.UnknownPeer);
        if (answer.Length != 1 + 33 + 16 || answer[0] != PhoneSignerRecordType.SessionAnswer)
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        var phonePoint = PhoneSignerKdf.PublicKey(answer.Slice(1, 33));
        var transcript = PhoneSignerKdf.Hash(PhoneSignerKdf.Prologue, Offer, [PhoneSignerRecordType.SessionAnswer], phonePoint);
        var ss = _identity.Key.Agree(_phoneKey);
        var ee = _ephemeral.Agree(phonePoint);
        var se = _identity.Key.Agree(phonePoint);
        var keys = PhoneSignerKdf.Derive(PhoneSignerPrimitives.Concat(_es, ss, ee, se), transcript, "session", 96);
        _ = PhoneSignerKdf.Open(answer[^16..], keys.AsSpan(0, 32), transcript);
        return PhoneSignerKdf.ComputerChannel(keys.AsSpan(32), transcript);
    }
}

/// <summary>
/// Pairing (§3.1). The QR code carries the computer's public key and a one-time secret; the offer commits
/// to a nonce, the phone answers with its key and name, and the six digits both sides derive are typed on
/// the phone before the computer reveals the nonce.
/// </summary>
public sealed class PhoneSignerComputerPairing
{
    private readonly PhoneSignerIdentityKey _identity;
    private readonly PhoneSignerEcKey _ephemeral;
    private readonly byte[] _nonce;

    public PhoneSignerPairingOffer Pairing { get; }

    /// <summary>First record the computer sends.</summary>
    public byte[] Offer { get; }

    /// <summary>What the computer knows once a phone answered the offer.</summary>
    /// <param name="Code">The digits to show; the owner types them on the phone.</param>
    /// <param name="Nonce">Sent to the phone only after it returned the right code.</param>
    public sealed record Answer(PhoneSignerChannel Channel, byte[] PhoneKey, string PhoneName, string Code, byte[] Nonce);

    /// <summary>A fresh code for <paramref name="computerName"/>.</summary>
    public PhoneSignerComputerPairing(PhoneSignerIdentityKey identity, string computerName)
        : this(identity, computerName, PhoneSignerEcKey.Create(),
               PhoneSignerPrimitives.Random(PhoneSignerPairingOffer.SecretBytes), PhoneSignerPrimitives.Random(16)) { }

    /// <summary>Everything random is passed in; fixed only by the golden vectors.</summary>
    internal PhoneSignerComputerPairing(PhoneSignerIdentityKey identity, string computerName, PhoneSignerEcKey ephemeral,
                                        byte[] secret, byte[] nonce)
    {
        _identity = identity;
        _ephemeral = ephemeral;
        _nonce = nonce;
        Pairing = new PhoneSignerPairingOffer(identity.PublicKey, secret, computerName);
        var point = ephemeral.PublicPoint;
        Offer = PhoneSignerPrimitives.Concat([PhoneSignerRecordType.PairingOffer], point, PhoneSignerKdf.Commitment(point, nonce));
    }

    public Answer Finish(ReadOnlySpan<byte> answer)
    {
        if (answer.Length > 0 && answer[0] == PhoneSignerRecordType.Reject)
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.UnknownPeer);
        if (answer.Length < 1 + 33 + 33 + 1 + 16 || answer.Length > 1 + 33 + 33 + 4 * PhoneSignerContract.MaxNameLength + 16
            || answer[0] != PhoneSignerRecordType.PairingAnswer)
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        var phonePoint = PhoneSignerKdf.PublicKey(answer.Slice(1, 33));
        var sealedBytes = answer[34..].ToArray();
        var transcript = PhoneSignerKdf.Hash(PhoneSignerKdf.Prologue, Offer, [PhoneSignerRecordType.PairingAnswer], phonePoint);
        var ee = _ephemeral.Agree(phonePoint);
        var se = _identity.Key.Agree(phonePoint);
        var shared = PhoneSignerPrimitives.Concat(Pairing.Secret, ee, se);
        var k = PhoneSignerKdf.Derive(shared, transcript, "pair-m2", 32);
        var plain = PhoneSignerKdf.Open(sealedBytes, k, transcript);
        if (plain.Length <= 33) throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        var phoneKey = plain.AsSpan(0, 33).ToArray();
        string name;
        try
        {
            name = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true).GetString(plain, 33, plain.Length - 33);
        }
        catch (ArgumentException)
        {
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        }
        if (name.Length == 0 || PhoneSignerContract.ScalarCount(name) > PhoneSignerContract.MaxNameLength)
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        var final = PhoneSignerKdf.Hash(transcript, sealedBytes);
        var es = _ephemeral.Agree(PhoneSignerKdf.PublicKey(phoneKey));
        var material = PhoneSignerPrimitives.Concat(shared, es);
        var keys = PhoneSignerKdf.Derive(material, final, "pair-session", 64);
        var codeKey = PhoneSignerKdf.Derive(material, final, "pair-code", 32);
        return new Answer(PhoneSignerKdf.ComputerChannel(keys, final), phoneKey, name,
                          PhoneSignerKdf.PairingCode(codeKey, _nonce), _nonce);
    }
}
