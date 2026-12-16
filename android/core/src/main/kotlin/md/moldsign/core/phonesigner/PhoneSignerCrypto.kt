package md.moldsign.core.phonesigner

import java.math.BigInteger
import java.security.MessageDigest

// Phone-signer link encryption (spec/phone-signer.md §3), the phone's half. Byte for byte the Swift
// reference (`PhoneSignerCrypto.swift`); spec/vectors/phone-signer.json gates both.
//
//   session offer  (computer → phone): 01 ‖ Ed ‖ AEAD(k1, SHA256(Sd))      k1 from DH(Ed, Sp)
//   session answer (phone → computer): 02 ‖ Ep ‖ AEAD(k2, "")              k2 and both channel keys from
//                                                                           DH(Ed,Sp) ‖ DH(Sd,Sp) ‖ DH(Ed,Ep) ‖ DH(Sd,Ep)
//   pairing offer  (computer → phone): 11 ‖ Ed ‖ SHA256(P ‖ "pair-commit" ‖ Ed ‖ nonce)
//   pairing answer (phone → computer): 12 ‖ Ep ‖ AEAD(k, Sp ‖ phone name)  k from secret ‖ DH(Ed,Ep) ‖ DH(Sd,Ep)
//
// S = long-term keys, E = fresh keys for one link; d = computer, p = phone.

/** This phone's long-term key. The app keeps [rawRepresentation] wrapped by the Android Keystore. */
class PhoneSignerIdentityKey internal constructor(internal val key: PhoneSignerECKey) {
    constructor() : this(PhoneSignerECKey.generate())

    /** A stored key: what [rawRepresentation] and [publicKey] returned when it was created. */
    constructor(rawRepresentation: ByteArray, publicKey: ByteArray) : this(PhoneSignerECKey.restore(rawRepresentation, publicKey))

    val rawRepresentation: ByteArray get() = key.rawRepresentation.copyOf()

    /** Compressed point, 33 bytes: what the computer stores. */
    val publicKey: ByteArray get() = key.publicPoint.copyOf()
}

internal object PhoneSignerRecordType {
    const val SESSION_OFFER: Byte = 0x01
    const val SESSION_ANSWER: Byte = 0x02
    const val PAIRING_OFFER: Byte = 0x11
    const val PAIRING_ANSWER: Byte = 0x12
    const val MESSAGE: Byte = 0x20

    /** Phone → computer instead of an answer: "I am not the phone you are looking for". */
    const val REJECT: Byte = 0x0F
}

/**
 * Authenticated encryption for one direction pair after a handshake. Records are strictly ordered: a replayed,
 * dropped or altered record fails authentication and the link is closed.
 */
class PhoneSignerChannel internal constructor(
    private val sendKey: ByteArray,
    private val receiveKey: ByteArray,
    private val associatedData: ByteArray,
) {
    private var sent = 0L
    private var received = 0L

    fun seal(message: PhoneSignerMessage): ByteArray = seal(message.encode())

    fun open(record: ByteArray): PhoneSignerMessage = PhoneSignerMessage.decode(openBytes(record))

    @Synchronized internal fun seal(plaintext: ByteArray): ByteArray {
        val sealed = PhoneSignerPrimitives.seal(plaintext, sendKey, nonce(sent), associatedData)
        sent++
        return byteArrayOf(PhoneSignerRecordType.MESSAGE) + sealed
    }

    @Synchronized internal fun openBytes(record: ByteArray): ByteArray {
        if (record.size < 1 + 16 || record[0] != PhoneSignerRecordType.MESSAGE) throw malformedHandshake()
        val plaintext = PhoneSignerPrimitives.open(record.copyOfRange(1, record.size), receiveKey, nonce(received), associatedData)
        received++
        return plaintext
    }

    /** Four zero bytes, then the record counter of this direction, big-endian. */
    private fun nonce(counter: Long): ByteArray = ByteArray(12).also { bytes ->
        for (index in 0 until 8) bytes[11 - index] = (counter ushr (8 * index)).toByte()
    }
}

internal object PhoneSignerKDF {
    val PROLOGUE = "eSemnBun phone signer v1".toByteArray(Charsets.UTF_8)

    /** Handshake keys are used for one message each, so their nonce is fixed. */
    private val ZERO_NONCE = ByteArray(12)

    /** A compressed point that is on the curve, or `Malformed`. */
    fun publicKey(compressed: ByteArray): ByteArray =
        if (PhoneSignerPrimitives.isPoint(compressed)) compressed else throw malformedHandshake()

    fun derive(material: ByteArray, salt: ByteArray, info: String, count: Int): ByteArray =
        PhoneSignerPrimitives.hkdf(material, salt, info.toByteArray(Charsets.UTF_8), count)

    fun hash(vararg parts: ByteArray): ByteArray = PhoneSignerPrimitives.sha256(*parts)

    fun seal(plaintext: ByteArray, key: ByteArray, authenticating: ByteArray): ByteArray =
        PhoneSignerPrimitives.seal(plaintext, key, ZERO_NONCE, authenticating)

    fun open(sealed: ByteArray, key: ByteArray, authenticating: ByteArray): ByteArray =
        PhoneSignerPrimitives.open(sealed, key, ZERO_NONCE, authenticating)

    /**
     * What the computer puts in its pairing offer: it fixes `nonce`, and with it the connection code, before
     * the phone has chosen its key. A computer cannot steer the code afterwards.
     */
    fun commitment(point: ByteArray, nonce: ByteArray): ByteArray =
        hash(PROLOGUE, "pair-commit".toByteArray(Charsets.UTF_8), point, nonce)

    /** The digits the computer shows. `key` is shared; `nonce` stays with the computer until the code was typed. */
    fun pairingCode(key: ByteArray, nonce: ByteArray): String {
        val value = BigInteger(1, PhoneSignerPrimitives.hmac(key, nonce).copyOf(8))
        return value.mod(BigInteger.TEN.pow(PhoneSigner.PAIRING_CODE_LENGTH)).toString()
            .padStart(PhoneSigner.PAIRING_CODE_LENGTH, '0')
    }

    /** Two directional keys out of 64 derived bytes; the phone sends with the second. */
    fun phoneChannel(keys: ByteArray, associatedData: ByteArray): PhoneSignerChannel =
        PhoneSignerChannel(sendKey = keys.copyOfRange(32, 64), receiveKey = keys.copyOfRange(0, 32), associatedData = associatedData)
}

object PhoneSignerPhoneHandshake {
    class SessionAnswer(val answer: ByteArray, val channel: PhoneSignerChannel, val computer: ByteArray)
    class PairingAnswer(val answer: ByteArray, val channel: PhoneSignerChannel, val check: PhoneSignerPairingCheck)

    /** True when the first record of a link starts pairing rather than a session. */
    fun isPairingOffer(record: ByteArray): Boolean = record.firstOrNull() == PhoneSignerRecordType.PAIRING_OFFER

    /**
     * Answers a session offer. [computers] are the paired computers' public keys; the one that opened the
     * session is returned. The computer is proven only by its first channel message, so the phone shows
     * nothing before that message opens.
     */
    fun answer(offer: ByteArray, identity: PhoneSignerIdentityKey, computers: List<ByteArray>): SessionAnswer =
        answer(offer, identity, computers, PhoneSignerECKey.generate())

    /** [ephemeral] is fresh for every session; fixed only by the golden vectors. */
    internal fun answer(offer: ByteArray, identity: PhoneSignerIdentityKey, computers: List<ByteArray>,
                        ephemeral: PhoneSignerECKey): SessionAnswer {
        if (offer.size != 1 + 33 + 48 || offer[0] != PhoneSignerRecordType.SESSION_OFFER) throw malformedHandshake()
        val point = offer.copyOfRange(1, 34)
        val computerEphemeral = PhoneSignerKDF.publicKey(point)
        val es = identity.key.agree(computerEphemeral)
        val salt = PhoneSignerKDF.hash(PhoneSignerKDF.PROLOGUE, byteArrayOf(PhoneSignerRecordType.SESSION_OFFER), point)
        val k1 = PhoneSignerKDF.derive(es, salt, "m1", 32)
        val keyHash = PhoneSignerKDF.open(offer.copyOfRange(34, offer.size), k1, point)
        val computer = computers.firstOrNull { MessageDigest.isEqual(PhoneSignerKDF.hash(it), keyHash) }
            ?: throw PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.UnknownPeer)
        val computerKey = PhoneSignerKDF.publicKey(computer)
        val ownPoint = ephemeral.publicPoint
        val transcript = PhoneSignerKDF.hash(PhoneSignerKDF.PROLOGUE, offer, byteArrayOf(PhoneSignerRecordType.SESSION_ANSWER), ownPoint)
        val ss = identity.key.agree(computerKey)
        val ee = ephemeral.agree(computerEphemeral)
        val se = ephemeral.agree(computerKey)
        val keys = PhoneSignerKDF.derive(es + ss + ee + se, transcript, "session", 96)
        val confirmation = PhoneSignerKDF.seal(ByteArray(0), keys.copyOfRange(0, 32), transcript)
        return SessionAnswer(byteArrayOf(PhoneSignerRecordType.SESSION_ANSWER) + ownPoint + confirmation,
            PhoneSignerKDF.phoneChannel(keys.copyOfRange(32, 96), transcript), computer)
    }

    /**
     * Answers a pairing offer with this phone's key and name, readable only by the computer whose code was
     * scanned. The computer is stored only after the owner typed the connection code it shows and
     * [PairingAnswer.check] accepted it.
     */
    fun answerPairing(offer: ByteArray, identity: PhoneSignerIdentityKey, pairing: PhoneSignerPairingOffer,
                      phoneName: String): PairingAnswer =
        answerPairing(offer, identity, pairing, phoneName, PhoneSignerECKey.generate())

    internal fun answerPairing(offer: ByteArray, identity: PhoneSignerIdentityKey, pairing: PhoneSignerPairingOffer,
                               phoneName: String, ephemeral: PhoneSignerECKey): PairingAnswer {
        if (offer.size != 1 + 33 + 32 || offer[0] != PhoneSignerRecordType.PAIRING_OFFER) throw malformedHandshake()
        val computerPoint = offer.copyOfRange(1, 34)
        val computerEphemeral = PhoneSignerKDF.publicKey(computerPoint)
        val computerKey = PhoneSignerKDF.publicKey(pairing.computerKey)
        val ownPoint = ephemeral.publicPoint
        val transcript = PhoneSignerKDF.hash(PhoneSignerKDF.PROLOGUE, offer, byteArrayOf(PhoneSignerRecordType.PAIRING_ANSWER), ownPoint)
        val ee = ephemeral.agree(computerEphemeral)
        val se = ephemeral.agree(computerKey)
        val shared = pairing.secret + ee + se
        val k = PhoneSignerKDF.derive(shared, transcript, "pair-m2", 32)
        val sealed = PhoneSignerKDF.seal(
            identity.key.publicPoint + PhoneSigner.deviceName(phoneName).toByteArray(Charsets.UTF_8), k, transcript)
        val final = PhoneSignerKDF.hash(transcript, sealed)
        val es = identity.key.agree(computerEphemeral)
        val keys = PhoneSignerKDF.derive(shared + es, final, "pair-session", 64)
        val codeKey = PhoneSignerKDF.derive(shared + es, final, "pair-code", 32)
        return PairingAnswer(byteArrayOf(PhoneSignerRecordType.PAIRING_ANSWER) + ownPoint + sealed,
            PhoneSignerKDF.phoneChannel(keys, final),
            PhoneSignerPairingCheck(offer.copyOfRange(34, 66), computerPoint, codeKey))
    }
}

/** The phone's last check before it stores a computer. */
class PhoneSignerPairingCheck internal constructor(
    private val commitment: ByteArray,
    private val point: ByteArray,
    private val key: ByteArray,
) {
    /**
     * True when [nonce] is the one the computer committed to in its offer and [code], as the owner typed it,
     * is the connection code that follows from it.
     */
    fun accepts(code: String, nonce: ByteArray): Boolean =
        MessageDigest.isEqual(PhoneSignerKDF.commitment(point, nonce), commitment) &&
            MessageDigest.isEqual(PhoneSignerKDF.pairingCode(key, nonce).toByteArray(), code.toByteArray())
}
