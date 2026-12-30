package md.moldsign.core

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.RSAPublicKey
import kotlin.experimental.xor

/**
 * One presentation of a fictional ePass2003. Check the host's framing independently
 * of EPass2003Channel and sign only a complete PKCS#1 v1.5 signature block.
 */
internal class SimulatedEPass2003(
    private val credentials: List<Credential> = listOf(first),
    includeMap: Boolean = false,
    private val cipher: EPass2003Cipher = EPass2003Cipher.AES128,
) : ApduTransport {
    override val readerName = "Simulated ePass2003"
    var atr: ByteArray = if (cipher == EPass2003Cipher.AES128) EPass2003Card.ATR.copyOf() else EPass2003Card.TDEA_ATR.copyOf()
    override fun answerToReset() = atr
    override fun requirePowerOffOnClose() {
        check(pinAttempts == 0)
        confirmPowerOff = true
    }
    override fun close() {
        check(!closed)
        closed = true
        if (confirmPowerOff && failPowerOff) throw CardError.CardNotResponding("Simulated power-off failure")
    }
    override fun powerCycle(): Boolean { powerCycles++; return false }

    var calls = 0
    val commandHeaders = mutableListOf<String>()
    var powerCycles = 0
    var failPowerOff = false
    var closed = false
    var confirmPowerOff = false
    var pinAttempts = 0
    var signatures = 0
    var selectedHandle: Int? = null
        private set
    val readOffsets = mutableListOf<Int>()
    var losePinResponse = false
    var pinStatus: Int? = null
    var tamperMacOn: String? = null
    var incorrectSignature = false

    /** Holder PIN change (TOK-18): remaining budget, fault injection and the exact expected 25-byte payload. */
    var userPINRemaining = 3
    var probeStatus: Int? = null
    var changeStatus: Int? = null
    var loseChangeBeforeMutation = false
    var loseChangeAfterMutation = false
    var losePostcheckRead = false
    var expectedChangePayload: String? = null
    var probeReads = 0
    var mutations = 0
    val changeCommands = mutableListOf<String>()

    private enum class Phase { PROBE, INITIALIZE, AUTHENTICATE, SELECT_DF, READING, CHALLENGE, VERIFIED, SELECTED, DONE }
    private val readable = setOf(Phase.READING, Phase.CHALLENGE, Phase.VERIFIED)
    private var phase = Phase.PROBE
    private lateinit var key: ByteArray
    private lateinit var counter: ByteArray
    private lateinit var expectedHost: ByteArray
    private lateinit var selected: ByteArray
    private lateinit var signer: Credential

    private fun mac(data: ByteArray, iv: ByteArray? = null): ByteArray =
        if (iv == null) EPass2003Crypto.cryptogram(data, key, cipher)
        else EPass2003Crypto.mac(data, key, iv, cipher)

    override fun transmit(apdu: ByteArray): ByteArray {
        calls++
        commandHeaders += apdu.copyOf(4).toHex()
        check(!closed)
        return when (phase) {
            Phase.PROBE -> {
                check(apdu.toHex() == "00CA018600")
                phase = Phase.INITIALIZE
                (if (cipher == EPass2003Cipher.AES128) "80010181020000820100830200008401019000"
                 else "8001008102000082010083020000840101850A001122334455667788998601008701019000").decodeHex()
            }
            Phase.INITIALIZE -> {
                check(apdu.size == 13 && apdu.copyOf(5).toHex() == "8050000008")
                val host = apdu.copyOfRange(5, 13)
                val card = "1020304050607080".decodeHex()
                val seed = card.copyOfRange(4, 8) + host.copyOf(4) + card.copyOf(4) + host.copyOfRange(4, 8)
                key = ByteArray(16)
                for (start in 0 until 16 step cipher.blockSize) {
                    EPass2003Crypto.crypt(seed.copyOfRange(start, start + cipher.blockSize),
                        ByteArray(16) { (it + 1).toByte() }, cipher).copyInto(key, start)
                }
                val command = "8482030010".decodeHex() + mac(card + host)
                val tag = mac(command)
                expectedHost = command + tag
                counter = tag + ByteArray(cipher.blockSize - 8)
                phase = Phase.AUTHENTICATE
                ByteArray(12) + card + mac(host + card) + "9000".decodeHex()
            }
            Phase.AUTHENTICATE -> {
                check(apdu.contentEquals(expectedHost))
                phase = Phase.SELECT_DF
                "9000".decodeHex()
            }
            else -> exchange(apdu)
        }
    }

    private fun exchange(apdu: ByteArray): ByteArray {
        check(apdu.u8(0) == 0x0C || apdu.copyOf(4).toHex() == "8CE50401")
        val start = if (apdu[4].toInt() == 0) 7 else 5
        val length = number(apdu.copyOfRange(4, start))
        val end = start + length
        check(length >= 10 && end <= apdu.size)
        for (i in counter.indices.reversed()) if (++counter[i] != 0.toByte()) break
        val header = apdu.copyOf(4)
        val objects = apdu.copyOfRange(start, end - 10)
        val tag = mac(Iso9797.pad(header, cipher.blockSize) + objects, counter)
        check(apdu.copyOfRange(end - 10, end).contentEquals(Der.tlv(0x8e, tag)))

        var offset = 0
        var data = ByteArray(0)
        if (objects.firstOrNull() == 0x87.toByte()) {
            val field = Der.read(objects)
            check(field.content.first() == 1.toByte())
            val padded = EPass2003Crypto.crypt(objects.copyOfRange(field.contentOffset + 1, field.end), key, cipher, decrypt = true)
            data = Iso9797.unpad(padded)
            check(Iso9797.pad(data, cipher.blockSize).contentEquals(padded))
            offset = field.end
        }
        val encodedLe = objects.copyOfRange(offset, objects.size)
        val le = if (encodedLe.isEmpty()) encodedLe else Der.read(encodedLe).content
        check(le.size <= 2 && (encodedLe.isEmpty() || Der.tlv(0x97, le).contentEquals(encodedLe)))
        val extended = length > 255 || le.size == 2
        val outerLe = if (extended && le.size == 1) byteArrayOf(0) + le else le
        check((start == 7) == extended && apdu.copyOfRange(end, apdu.size).contentEquals(outerLe))
        val (plain, status) = execute(header.toHex(), data, if (le.isEmpty()) null else number(le))
        val cipher = if (plain.isEmpty()) plain else
            Der.tlv(0x87, byteArrayOf(1) + EPass2003Crypto.crypt(Iso9797.pad(plain, cipher.blockSize), key, cipher))
        val sw = word(status)
        val reply = cipher + Der.tlv(0x99, sw)
        val replyTag = mac(reply, counter)
        if (tamperMacOn == header.toHex()) replyTag[0] = replyTag[0] xor 1
        return reply + Der.tlv(0x8e, replyTag) + sw
    }

    private fun execute(header: String, data: ByteArray, le: Int?): Pair<ByteArray, Int> {
        val empty = ByteArray(0)
        val result = when {
            phase == Phase.SELECT_DF && header == "0CA40000" -> {
                check(data.toHex() == "2003" && le == 0)
                phase = Phase.READING
                DF.decodeHex()
            }
            phase in readable && header == "0CA40000" -> {
                check(data.size == 2 && le == 0)
                if (losePostcheckRead && mutations > 0) throw CardError.CardNotResponding("Simulated lost postcheck")
                selected = files[number(data)] ?: return empty to 0x6A82
                "6F168002".decodeHex() + word(selected.size) + "820201008302".decodeHex() +
                    data + "86089096FF96FFFFFFFF".decodeHex()
            }
            phase in readable && header.startsWith("0CB0") -> {
                val offset = header.takeLast(4).toInt(16)
                check(data.isEmpty() && le != null && le in 1..0x738 && offset + le <= selected.size)
                readOffsets += offset
                selected.copyOfRange(offset, offset + le)
            }
            (phase == Phase.READING || phase == Phase.CHALLENGE) && header == "0C840000" -> {
                check(confirmPowerOff && data.isEmpty() && le == 8)
                phase = Phase.CHALLENGE
                "0011223344556677".decodeHex()
            }
            phase == Phase.CHALLENGE && header == "0C820181" && data.isEmpty() -> {
                // The no-data remaining probe spends no attempt.
                check(le == null)
                probeReads++
                return empty to (probeStatus ?: (0x63C0 or userPINRemaining))
            }
            phase == Phase.CHALLENGE && header == "0C820181" -> {
                check(le == null)
                pinAttempts++
                phase = Phase.DONE
                if (losePinResponse) throw CardError.CardNotResponding("Simulated lost reply")
                pinStatus?.let { return empty to it }
                if (data.toHex() != "945DE9F70123B826") return empty to 0x63C2
                phase = Phase.VERIFIED
                empty
            }
            phase == Phase.VERIFIED && header == "8CE50401" -> {
                check(le == null && data.size == 25)
                changeCommands += data.toHex()
                changeStatus?.let { return empty to it }
                if (loseChangeBeforeMutation) throw CardError.CardNotResponding("Simulated lost change")
                val maximum = files.getValue(0x9F00).u8(0)
                if (data.u8(0) != ((maximum shl 4) or maximum) ||
                    expectedChangePayload != null && data.toHex() != expectedChangePayload) return empty to 0x6A80
                mutations++
                if (loseChangeAfterMutation) throw CardError.CardNotResponding("Simulated lost reply")
                empty
            }
            phase == Phase.VERIFIED && header == "0C2241B8" -> {
                check(data.size == 7 && data.copyOf(5).toHex() == "8001848102" && le == null)
                selectedHandle = number(data.copyOfRange(5, 7))
                signer = credentials[credentials.indices.single { privateHandle(it) == selectedHandle }]
                phase = Phase.SELECTED
                empty
            }
            phase == Phase.SELECTED && header == "0C2A8086" -> {
                check(le == 0 && data.size == 256)
                val (start, algorithm) = if (data[204].toInt() == 0) 205 to "3031300D060960864801650304020105000420"
                    else 221 to "3021300906052B0E03021A05000414"
                val prefix = byteArrayOf(0, 1) + ByteArray(start - 3) { -1 } + byteArrayOf(0) + algorithm.decodeHex()
                check(data.copyOf(prefix.size).contentEquals(prefix))
                phase = Phase.DONE
                signatures++
                signer.sign(data.copyOfRange(start, 256)).also { if (incorrectSignature) it[0] = it[0] xor 1 }
            }
            else -> error("Unexpected command in $phase")
        }
        return result to 0x9000
    }

    private fun number(bytes: ByteArray) = bytes.fold(0) { n, b -> n * 256 + (b.toInt() and 255) }
    private fun word(n: Int) = byteArrayOf((n ushr 8).toByte(), n.toByte())
    private fun privateHandle(index: Int) = 0xA020 + 0x20 * index
    private fun publicHandle(index: Int) = 0x8000 + 0x20 * index

    class Credential(serial: Int, expired: Boolean = false, reuseKeyOf: Credential? = null) {
        private val keys: KeyPair = reuseKeyOf?.keys ?: keyPair()
        val publicKey = keys.public as RSAPublicKey
        val certificate = TestCertificates.issued(keys, "Synthetic ePass2003", issuerKeys, ISSUER,
            serial = serial, expired = expired)

        fun sign(info: ByteArray): ByteArray = Signature.getInstance("NONEwithRSA").run {
            initSign(keys.private)
            update(info)
            sign()
        }
    }

    companion object {
        const val DF = "6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF"
        private const val ISSUER = "Synthetic ePass2003 Issuer"
        private fun keyPair() = KeyPairGenerator.getInstance("RSA").run { initialize(2048); generateKeyPair() }
        private val issuerKeys = keyPair()
        val issuer = TestCertificates.selfSigned(issuerKeys, ISSUER)
        val first = Credential(1)
        val second = Credential(2)
        val expired = Credential(3, expired = true)
        val certificate get() = first.certificate.copyOf()
        val publicKey get() = first.publicKey
    }

    /** Synthetic CardFS index and PKCS#11 attributes. No private key material in the files. */
    val files: MutableMap<Int, ByteArray> = run {
        fun buffer(size: Int) = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
        fun attr(type: Int, value: ByteArray) = buffer(8).putInt(type).putInt(value.size).array() + value
        fun handle(value: Int) = attr(0x80000100.toInt(), buffer(4).putInt(value).array())
        val entries = mutableMapOf<Int, ByteArray>()
        val directory = buffer(1500)
        fun file(fid: Int, name: String, data: ByteArray, folder: String = "pkcs11") {
            entries[fid] = data
            val size = data.size.toShort()
            directory.putShort(fid.toShort()).put(folder.toByteArray().copyOf(10))
                .put(name.toByteArray().copyOf(13)).put(0).putShort(size).putShort(size)
        }
        val map = buffer(1024)
        for ((i, credential) in credentials.withIndex()) {
            val suffix = (i + 1).toString().padStart(4, '0')
            val id = attr(0x102, ByteArray(20) { (20 * i + it + 1).toByte() })
            val modulus = credential.publicKey.modulus.toByteArray().takeLast(256).toByteArray()
            val rsa = attr(0x100, ByteArray(4)) + id + attr(0x120, modulus)
            val pub = attr(0, "02000000".decodeHex()) + rsa + attr(0x121, "00080000".decodeHex()) +
                attr(0x122, credential.publicKey.publicExponent.toByteArray()) + handle(publicHandle(i))
            val priv = attr(0, "03000000".decodeHex()) + rsa + attr(0x108, byteArrayOf(1)) +
                attr(0x202, byteArrayOf(0)) + handle(privateHandle(i))
            val cert = attr(0, "01000000".decodeHex()) + attr(0x11, credential.certificate) + attr(0x80, ByteArray(4)) + id
            file(0x2480 + i, "pubk$suffix", pub)
            file(0x24A0 + i, "prvk$suffix", priv)
            // Make each certificate EF span two READ BINARY commands.
            file(0x24C0 + i, "cert$suffix", cert + attr(0x80000001.toInt(), ByteArray(2372 - cert.size - 8)))
            map.position(32 + i * 24)
            map.putInt(privateHandle(i)).putInt(publicHandle(i))
        }
        if (includeMap) file(0x2420, "containermap", map.array(), "internal")
        entries[0x6F01] = directory.array()
        entries
    }
}
