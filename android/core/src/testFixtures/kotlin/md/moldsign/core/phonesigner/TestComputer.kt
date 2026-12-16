package md.moldsign.core.phonesigner

import java.util.Base64

// The computer's half of the phone-signer handshakes, as the Swift reference performs it. On Android only
// the tests need it: the phone's half is checked against a computer that follows the contract. Test fixtures,
// so that the app's tests drive the phone with the same computer as the core's.

/** A computer with a long-term key of its own, for tests outside this module. */
class TestComputer(val name: String = "Birou") {
    private val identity = PhoneSignerECKey.generate()

    /** The compressed public key a phone stores when it pairs. */
    val key: ByteArray get() = identity.publicPoint.copyOf()

    fun peer(pairedAt: Long = 1): PhoneSignerPeer = PhoneSignerPeer(key, name, pairedAt)

    /** A session with a phone this computer is paired with. */
    fun handshake(phoneKey: ByteArray) = TestComputerHandshake(identity, phoneKey)

    /** A new connection code, as the computer shows it. */
    fun pairing() = TestComputerPairing(identity, name)
}

/** Session handshake of a paired computer. */
class TestComputerHandshake internal constructor(
    private val identity: PhoneSignerECKey,
    private val phoneKey: ByteArray,
    private val ephemeral: PhoneSignerECKey = PhoneSignerECKey.generate(),
) {
    private val es = ephemeral.agree(phoneKey)

    /** First record the computer sends. */
    val offer: ByteArray = ephemeral.publicPoint.let { point ->
        val salt = PhoneSignerKDF.hash(PhoneSignerKDF.PROLOGUE, byteArrayOf(PhoneSignerRecordType.SESSION_OFFER), point)
        val k1 = PhoneSignerKDF.derive(es, salt, "m1", 32)
        byteArrayOf(PhoneSignerRecordType.SESSION_OFFER) + point +
            PhoneSignerKDF.seal(PhoneSignerKDF.hash(identity.publicPoint), k1, point)
    }

    /** Checks the phone's answer; the returned channel is ready for `hello`. */
    fun finish(answer: ByteArray): PhoneSignerChannel {
        if (answer.firstOrNull() == PhoneSignerRecordType.REJECT) {
            throw PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.UnknownPeer)
        }
        if (answer.size != 1 + 33 + 16 || answer[0] != PhoneSignerRecordType.SESSION_ANSWER) throw malformedHandshake()
        val phonePoint = answer.copyOfRange(1, 34)
        val transcript = PhoneSignerKDF.hash(PhoneSignerKDF.PROLOGUE, offer, byteArrayOf(PhoneSignerRecordType.SESSION_ANSWER), phonePoint)
        val keys = PhoneSignerKDF.derive(
            es + identity.agree(phoneKey) + ephemeral.agree(phonePoint) + identity.agree(phonePoint), transcript, "session", 96)
        PhoneSignerKDF.open(answer.copyOfRange(34, 50), keys.copyOfRange(0, 32), transcript)
        return PhoneSignerChannel(sendKey = keys.copyOfRange(32, 64), receiveKey = keys.copyOfRange(64, 96), associatedData = transcript)
    }
}

/** Pairing as the computer that shows the QR code runs it. */
class TestComputerPairing internal constructor(
    private val identity: PhoneSignerECKey,
    val computerName: String,
    private val ephemeral: PhoneSignerECKey = PhoneSignerECKey.generate(),
    val secret: ByteArray = PhoneSignerPrimitives.random(PhoneSignerPairingOffer.SECRET_BYTES),
    val nonce: ByteArray = PhoneSignerPrimitives.random(16),
) {
    class Answer(val channel: PhoneSignerChannel, val phoneKey: ByteArray, val phoneName: String, val code: String)

    val offer: ByteArray = ephemeral.publicPoint.let { point ->
        byteArrayOf(PhoneSignerRecordType.PAIRING_OFFER) + point + PhoneSignerKDF.commitment(point, nonce)
    }

    /** What the QR code carries. Everything outside the unreserved set is percent-encoded. */
    val url: String
        get() {
            val encoder = Base64.getUrlEncoder().withoutPadding()
            val name = computerName.toByteArray(Charsets.UTF_8).joinToString("") { byte ->
                val character = (byte.toInt() and 0xFF).toChar()
                if (character.isLetterOrDigit() && character.code < 0x80 || character in "-._~") character.toString()
                else "%%%02X".format(byte.toInt() and 0xFF)
            }
            return "esemnbun://pair?v=1&k=${encoder.encodeToString(identity.publicPoint)}&s=${encoder.encodeToString(secret)}&n=$name"
        }

    fun finish(answer: ByteArray): Answer {
        if (answer.size < 1 + 33 + 33 + 1 + 16 || answer[0] != PhoneSignerRecordType.PAIRING_ANSWER) throw malformedHandshake()
        val phonePoint = answer.copyOfRange(1, 34)
        val sealed = answer.copyOfRange(34, answer.size)
        val transcript = PhoneSignerKDF.hash(PhoneSignerKDF.PROLOGUE, offer, byteArrayOf(PhoneSignerRecordType.PAIRING_ANSWER), phonePoint)
        val shared = secret + ephemeral.agree(phonePoint) + identity.agree(phonePoint)
        val plain = PhoneSignerKDF.open(sealed, PhoneSignerKDF.derive(shared, transcript, "pair-m2", 32), transcript)
        val phoneKey = plain.copyOfRange(0, 33)
        val final = PhoneSignerKDF.hash(transcript, sealed)
        val material = shared + ephemeral.agree(phoneKey)
        val keys = PhoneSignerKDF.derive(material, final, "pair-session", 64)
        val codeKey = PhoneSignerKDF.derive(material, final, "pair-code", 32)
        return Answer(PhoneSignerChannel(sendKey = keys.copyOfRange(0, 32), receiveKey = keys.copyOfRange(32, 64), associatedData = final),
            phoneKey, String(plain, 33, plain.size - 33, Charsets.UTF_8), PhoneSignerKDF.pairingCode(codeKey, nonce))
    }
}
