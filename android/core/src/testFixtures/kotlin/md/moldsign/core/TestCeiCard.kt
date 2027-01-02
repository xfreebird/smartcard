package md.moldsign.core

import java.math.BigInteger
import java.security.MessageDigest
import org.bouncycastle.asn1.x9.ECNamedCurveTable
import org.bouncycastle.crypto.params.ECDomainParameters
import org.bouncycastle.crypto.params.ECPrivateKeyParameters
import org.bouncycastle.crypto.signers.ECDSASigner
import org.bouncycastle.util.BigIntegers
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals

/**
 * A synthetic Romanian identity card (CEI) for tests, in this module and in the app: the national applet, a
 * travel applet and the PACE channel in front of them. Nothing here belongs to a real card or person: the key
 * is the scalar 1, the access number and the PIN are the ones of `spec/vectors/cei-images.json`'s fixture.
 * In a reader the national applet answers in the clear; over NFC ([contactless]) it answers only inside the
 * channel the card access number opens, as the card does.
 *
 * It keeps the state a real card keeps: a verified PIN, the key that was chosen and how, and it forgets the PIN
 * when a signature key is chosen, so a program that does not send it again after that gets no signature. Which
 * forms of choosing the key it takes is the test's choice ([accepted]); by default the first one, the one a real
 * card is known to take.
 */
class TestCeiCard(val contactless: Boolean = false) : ApduTransport {
    override val readerName = "Synthetic RO reader"

    /** What the card says about itself when it is selected. Null: the platform handed nothing over. */
    var atr: ByteArray? = null
    override fun answerToReset() = atr
    var closed = false
    override fun close() { closed = true }

    /** Every command as the card saw it: class, instruction, P1, P2, then its data in the clear. */
    val commands = mutableListOf<ByteArray>()
    /** Commands that reached the card at all, protected or not. */
    var transmits = 0
    /** VERIFY commands that reached the card, right or wrong. */
    var attempts = 0
    /** Signatures the card made. */
    var signatures = 0
    /** What the card answers to VERIFY. */
    var pinStatus = 0x9000
    /** The answer to a PIN sent after the first one. Null: the same answer. */
    var laterPinStatus: Int? = null
    /** The signing PIN this card holds: six to twelve characters. */
    var authentication = false
    var pin = PIN
    /** Which of the [FORMS] of choosing the signing key this card takes, by position. The others get `6A80`. */
    var accepted = setOf(0)
    /** What the card answers when it signs: its own signature, unless a test says otherwise. */
    var signer: (ByteArray) -> ByteArray = ::sign
    /** Whether the status outside the channel repeats the protected one (ISO 7816-4), or is always success. */
    var mirrorsStatus = true
    /** The card leaves the channel and answers with this status alone. */
    var bareStatus: Int? = null
    /**
     * What this card refuses, whatever it would otherwise answer: the instruction and its data in the clear, to
     * the status it answers with. A card that does not give something through its contacts refuses this way.
     */
    var refusal: (Int, ByteArray) -> Int? = { _, _ -> null }
    /** A card on a T=0 reader: a protected answer waits in the card and is fetched with GET RESPONSE. */
    var handsAnswersOverInParts = false
    private var waiting = ByteArray(0)
    var files = mutableMapOf(0x11C to "31143012060A04007F0007020204020402010202010D".decodeHex(),
        0x11D to fixture("sod"), 0x101 to fixture("dg1"), 0x102 to fixture("dg2"), 0x107 to fixture("dg7"),
        0xCE8E to certificate)
    private val curve = ECNamedCurveTable.getByName("brainpoolP256r1")
    private val nonce = "F123456789ABCDEF0011223344556677".decodeHex()
    private val oid = "04007F00070202040204".decodeHex()
    private var generator = curve.g
    private var encryption = ByteArray(0)
    private var mac = ByteArray(0)
    private var counter = 0
    private var selected = 0
    private var active = false
    private var verified = false
    /** The template of the key that was chosen last (`A4` or `B6`). Null: none, or the last choice was refused. */
    private var chosen: Int? = null
    private var terminal = ByteArray(0)

    /** This card in a reader of this device: the read-only question "are you a CEI?" is asked only there. */
    fun local(readerId: String = "test"): LocalReaderTransport = object : LocalReaderTransport, ApduTransport by this {
        override val readerId = readerId
        override val generation = 1L
    }

    private fun key(secret: ByteArray, k: Int) = MessageDigest.getInstance("SHA-256").digest(secret + b(0, 0, 0, k))
    private fun token(point: ByteArray) = Cmac.aesCmac(mac, b(0x7F) + tlv(0x49, tlv(0x06, oid) + tlv(0x86, point))).copyOf(8)

    private fun authenticate(apdu: ByteArray): Pair<ByteArray, Int> {
        val body = parse(parse(apdu.copyOfRange(5, apdu.size - 1)).single().also { assertEquals(0x7C, it.first) }.second)
        val tag = body.firstOrNull()?.first ?: 0
        val value = body.firstOrNull()?.second ?: ByteArray(0)
        val reply = when (tag) {
            0 -> Aes(key(ACCESS_NUMBER.encodeToByteArray(), 3)).cbcEncrypt(nonce, ByteArray(16))
            0x81 -> {
                val mapping = BigInteger.valueOf(7)
                generator = curve.g.multiply(BigInteger(1, nonce)).add(curve.curve.decodePoint(value).multiply(mapping))
                curve.g.multiply(mapping).getEncoded(false)
            }
            0x83 -> {
                val secret = BigInteger.valueOf(11)
                val shared = curve.curve.decodePoint(value).multiply(secret).normalize()
                val x = BigIntegers.asUnsignedByteArray(32, shared.affineXCoord.toBigInteger())
                encryption = key(x, 1)
                mac = key(x, 2)
                terminal = value
                generator.multiply(secret).getEncoded(false)
            }
            0x85 -> {
                // A wrong card access number: the keys differ and the card says so. No counter exists for it.
                if (!token(generator.multiply(BigInteger.valueOf(11)).getEncoded(false)).contentEquals(value)) return ByteArray(0) to 0x6300
                active = true
                counter = 0
                token(terminal)
            }
            else -> error("Unexpected tag")
        }
        return tlv(0x7C, tlv(if (tag == 0) 0x80 else tag + 1, reply)) to 0x9000
    }

    private fun next() = ByteArray(14) + b(++counter ushr 8, counter)

    private fun protected(apdu: ByteArray): ByteArray {
        if (!active) return b(0x69, 0x88)
        bareStatus?.let { active = false; return b(it ushr 8, it) }
        val header = apdu.copyOf(4)
        val fields = apdu.copyOfRange(5, apdu.size - 1)
        val ssc = next()
        val expected = Cmac.aesCmac(mac, Iso9797.pad(ssc + Iso9797.pad(header) + fields.copyOf(fields.size - 10)))
        assertArrayEquals(expected.copyOf(8), fields.takeLast(8).toByteArray())
        val objects = parse(fields)
        val cipher = Aes(encryption)
        val data = objects.firstOrNull { it.first == 0x87 }?.second?.let { encoded ->
            Iso9797.unpad(cipher.cbcDecrypt(encoded.copyOfRange(1, encoded.size), cipher.ecbEncryptBlock(ssc)))
        } ?: ByteArray(0)
        val le = objects.firstOrNull { it.first == 0x97 }?.second?.let { it[0].toInt() and 255 } ?: 0
        commands += header + data
        val (body, status) = command(apdu, data, le, secure = true)
        val responseCounter = next()
        val encrypted = if (body.isEmpty()) ByteArray(0) else tlv(0x87, b(1) +
            cipher.cbcEncrypt(Iso9797.pad(body), cipher.ecbEncryptBlock(responseCounter)))
        val response = encrypted + b(0x99, 2, status ushr 8, status)
        val outer = if (mirrorsStatus) status else 0x9000
        return response + tlv(0x8E, Cmac.aesCmac(mac, Iso9797.pad(responseCounter + response)).copyOf(8)) + b(outer ushr 8, outer)
    }

    private fun command(apdu: ByteArray, data: ByteArray, le: Int, secure: Boolean): Pair<ByteArray, Int> {
        val none = ByteArray(0)
        refusal(apdu.at(1), data)?.let { return none to it }
        // Over NFC the national applet's files and its key answer only inside the channel.
        val guarded = contactless && !secure
        when (apdu.at(1)) {
            0xA4 -> when (apdu.at(2)) {
                0 -> selected = 0x3F00
                4 -> if (!data.contentEquals(NATIONAL) && !data.contentEquals(GENERIC) && !data.contentEquals(TRAVEL)) return none to 0x6A82
                2 -> {
                    val id = data.at(0) * 256 + data.at(1)
                    if (id !in files) return none to 0x6A82
                    if (guarded && id != 0x11C) return none to 0x6982
                    selected = id
                }
                else -> return none to 0x6A86
            }
            0xB0 -> {
                val file = files[selected] ?: return none to 0x6986
                if (guarded && selected != 0x11C) return none to 0x6982
                val offset = apdu.at(2) * 256 + apdu.at(3)
                if (offset + le > file.size) return none to 0x6B00
                return file.copyOfRange(offset, offset + le) to 0x9000
            }
            0x20 -> {
                if (guarded) return none to 0x6982
                attempts++
                assertEquals(if (authentication) 3 else 5, apdu.at(3))
                // Twelve bytes: the PIN as ASCII, the rest FF.
                assertEquals(12, data.size)
                val status = if (attempts > 1) laterPinStatus ?: pinStatus else pinStatus
                val held = pin.encodeToByteArray().let { it + ByteArray(12 - it.size) { -1 } }
                verified = status == 0x9000 && data.contentEquals(held)
                return none to (if (status != 0x9000) status else if (verified) 0x9000 else 0x63C2)
            }
            // The access number's own key choice (PACE) comes before the channel; the signing key's inside it.
            0x22 -> if (apdu.at(2) != 0xC1) {
                if (guarded) return none to 0x6982
                assertEquals(if (authentication) 0x81 else 0x8E, data.last().toInt() and 255)
                val form = (if (authentication) listOf("002241A48004FF200800840181") else FORMS).indexOf((b(0, 0x22, apdu.at(2), apdu.at(3)) + data).toHex().uppercase())
                if (form !in accepted) { chosen = null; return none to 0x6A80 }
                chosen = apdu.at(3)
                // A signature key wants the PIN for every signature: choosing it forgets the one that was verified.
                if (chosen == 0xB6) verified = false
            }
            0x2A, 0x88 -> {
                if (guarded) return none to 0x6982
                // Each key signs with its own command, and only once it was chosen.
                if (chosen != (if (apdu.at(1) == 0x88) 0xA4 else 0xB6)) return none to 0x6985
                if (!verified) return none to 0x6982
                assertEquals(48, data.size)
                verified = false
                val signature = signer(data)
                signatures++
                return signature to 0x9000
            }
            else -> return none to 0x6D00
        }
        return none to 0x9000
    }

    override fun transmit(apdu: ByteArray): ByteArray {
        transmits++
        if (apdu.at(1) == 0xC0 && waiting.isNotEmpty()) {
            // The body comes in parts of at most the asked length; the status travels with the last part.
            commands += apdu.copyOf(4)
            val body = waiting.copyOf(waiting.size - 2)
            val status = waiting.copyOfRange(waiting.size - 2, waiting.size)
            val part = body.copyOf(minOf(if (apdu.at(4) == 0) 256 else apdu.at(4), body.size))
            val rest = body.copyOfRange(part.size, body.size)
            if (rest.isEmpty()) { waiting = ByteArray(0); return part + status }
            waiting = rest + status
            return part + b(0x61, minOf(rest.size, 255))
        }
        if (apdu.at(0) == 0x0C) {
            val whole = protected(apdu)
            if (!handsAnswersOverInParts || whole.size <= 2) return whole
            waiting = whole
            return b(0x61, minOf(whole.size - 2, 100))
        }
        val data = if (apdu.size > 5) apdu.copyOfRange(5, 5 + apdu.at(4)) else ByteArray(0)
        commands += apdu.copyOf(4) + data
        val (body, status) = if (apdu.at(1) != 0x86) command(apdu, data, if (apdu.size == 5) apdu.at(4) else 0, secure = false)
            else refusal(0x86, data)?.let { ByteArray(0) to it } ?: authenticate(apdu)
        return body + b(status ushr 8, status)
    }

    companion object {
        /** The card access number printed on this synthetic card. */
        const val ACCESS_NUMBER = "012345"
        /** The signing PIN it is handed over with: six digits. A test may give it another, up to twelve characters. */
        const val PIN = "123456"

        /**
         * The ways of choosing the signing key that programs working with real cards send, in the order the
         * apps try them (spec/country-profiles.md, "What the card is sent"): header and data, as hex.
         */
        val FORMS = listOf("002241A4" + "8004FF20080084018E", "002241B6" + "8004FF15080084018E",
            "002241B6" + "84018E", "002241B6" + "80010484018E")

        private val NATIONAL = "A000000077030C60000000FE00000500".decodeHex()
        private val GENERIC = "E828BD080FD25047656E65726963".decodeHex()
        private val TRAVEL = "A0000002471001".decodeHex()
        private val vectors: String by lazy { SpecFiles.read("spec/vectors/cei-images.json") }

        /** A value of the shared synthetic fixture (`sod`, `dg1`, `dg2`, `dg7`, `certificate`, `jpeg`). */
        fun fixture(name: String): ByteArray = Regex(""""$name": "([0-9a-f]+)"""").find(vectors)!!.groupValues[1].decodeHex()

        /** The signing certificate in EF CE8E: P-384, public key of the scalar 1, a synthetic issuer. */
        val certificate: ByteArray get() = fixture("certificate")

        /** r ‖ s over a 48-byte digest with the card's key, as the card answers. */
        fun sign(digest: ByteArray): ByteArray {
            val c = ECNamedCurveTable.getByName("secp384r1")
            val signer = ECDSASigner()
            signer.init(true, ECPrivateKeyParameters(BigInteger.ONE, ECDomainParameters(c.curve, c.g, c.n)))
            val rs = signer.generateSignature(digest)
            return BigIntegers.asUnsignedByteArray(48, rs[0]) + BigIntegers.asUnsignedByteArray(48, rs[1])
        }

        private fun b(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }
        private fun ByteArray.at(index: Int) = this[index].toInt() and 255

        private fun tlv(tag: Int, value: ByteArray): ByteArray = b(tag) + when {
            value.size < 128 -> b(value.size)
            value.size < 256 -> b(0x81, value.size)
            else -> b(0x82, value.size ushr 8, value.size)
        } + value

        /** The objects of a command's data field: one-byte tags, definite lengths. */
        private fun parse(bytes: ByteArray): List<Pair<Int, ByteArray>> {
            val found = mutableListOf<Pair<Int, ByteArray>>()
            var at = 0
            while (at < bytes.size) {
                val tag = bytes.at(at++)
                var length = bytes.at(at++)
                if (length == 0x81) length = bytes.at(at++)
                else if (length == 0x82) { length = bytes.at(at) * 256 + bytes.at(at + 1); at += 2 }
                found += tag to bytes.copyOfRange(at, at + length)
                at += length
            }
            return found
        }
    }
}
