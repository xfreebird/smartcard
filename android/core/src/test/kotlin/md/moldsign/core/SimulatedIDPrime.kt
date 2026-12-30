package md.moldsign.core

import java.io.ByteArrayOutputStream
import java.security.KeyPairGenerator
import java.security.Signature
import java.util.zip.DeflaterOutputStream
import kotlin.experimental.xor

/** A synthetic IDPrime session. No PIN, APDU or private key is derived from a physical token. */
internal class SimulatedIDPrime(
    val model: Model = Model.MD940,
    val first: Credential = signing,
    val second: Credential? = null,
) : ApduTransport {
    // ksc00 and kxc02. On the 940, neither key follows the 930 formula.
    enum class Model(val atr: String, val signingKey: Int, val exchangeKey: Int) {
        MD930("3B7F96000080318065B0846160FB120FFD829000", 0x11, 0x14),
        MD930_PLUS("3BFF9600008131FE4380318065B0846566FB12017882900085", 0x10, 0x14),
        MD940("3BFF9600008131FE4380318065B0855956FB12017882900088", 0x1B, 0x13)
    }

    class Credential(serial: Int, expired: Boolean = false, val bits: Int = 2048, signingUsage: Boolean = true) {
        private val keys = keyPair(bits)
        // Extend the common X.509 fixture with an explicit digitalSignature or keyEncipherment usage.
        val certificate: ByteArray = run {
            val base = TestCertificates.issued(keys, "Synthetic IDPrime", issuerKeys, ISSUER,
                serial = serial, expired = expired)
            val (tbs, algorithm) = Der.read(base).children()
            val usageBits = if (signingUsage) bytesOf(7, 0x80) else bytesOf(5, 0x20)
            val usage = Der.seq(Der.oid("551D0F".decodeHex()), Der.octetString(Der.tlv(3, usageBits)))
            val extended = Der.seq(tbs.content, Der.tlv(0xA3, Der.seq(usage)))
            val signature = Signature.getInstance("SHA256withRSA").run {
                initSign(issuerKeys.private)
                update(extended)
                sign()
            }
            Der.seq(extended, algorithm.encoded, Der.tlv(3, bytesOf(0) + signature))
        }
        val publicKey = keys.public
        fun signInfo(digestInfo: ByteArray): ByteArray = Signature.getInstance("NONEwithRSA").run {
            initSign(keys.private)
            update(digestInfo)
            sign()
        }
    }

    companion object {
        private const val ISSUER = "Synthetic IDPrime Issuer"
        private fun keyPair(bits: Int) = KeyPairGenerator.getInstance("RSA").run { initialize(bits); generateKeyPair() }
        private val issuerKeys = keyPair(2048)
        val issuer = TestCertificates.selfSigned(issuerKeys, ISSUER)
        val signing = Credential(1)
        val exchange = Credential(2)
        val expired by lazy { Credential(3, expired = true) }
        fun pin() = CharArray(6) { '9' - it }

        fun compressed(data: ByteArray): ByteArray {
            val stream = ByteArrayOutputStream()
            DeflaterOutputStream(stream).use { it.write(data) }
            return bytesOf(1, 0, data.size, data.size ushr 8) + stream.toByteArray()
        }
        private val ok = bytesOf(0x90, 0)
    }

    /** Deleted slot 01 remains in the container map. The key map has its own order. */
    val files: MutableMap<Int, ByteArray> = buildMap<Int, ByteArray> {
        fun slot(guidEnd: String, keyOffset: Int, bits: Int): ByteArray = ByteArray(86).also {
            ("{00000000-0000-0000-0000-00000000000" + guidEnd + "}").toByteArray(Charsets.UTF_16LE).copyInto(it)
            it[80] = 1
            bytesOf(bits, bits ushr 8).copyInto(it, keyOffset)
        }
        fun record(fid: Int, name: String, file: ByteArray): ByteArray {
            put(fid, file)
            return (bytesOf(fid ushr 8, fid, file.size ushr 8, file.size) + ByteArray(17)).also {
                name.toByteArray().copyInto(it, 4)
                "mscp".toByteArray().copyInto(it, 12)
            }
        }
        var containers = slot("1", 82, first.bits)
        var keyRefs = bytesOf(1, 0x1B, 0, 0, 0, 0, 0, 1)
        var records = record(0x0205, "ksc00", compressed(first.certificate))
        if (second != null) {
            containers += ByteArray(86) + slot("2", 84, second.bits)
            keyRefs = bytesOf(1, 0x13, 2, 0, 0, 0, 0, 3) + keyRefs
            records += record(0x0206, "kxc02", second.certificate.copyOf())
        }
        put(0x0204, containers)
        if (model == Model.MD940) put(0x0005, keyRefs)
        put(0x0101, bytesOf(records.size / 21) + records)
    }.toMutableMap()

    fun replaceFirstFile(file: ByteArray, indexLength: Int = file.size) {
        files[0x0205] = file
        bytesOf(indexLength ushr 8, indexLength).copyInto(files.getValue(0x0101), 3)
    }

    override val readerName = "Simulated IDPrime"
    var atr = model.atr.decodeHex()
    override fun answerToReset() = atr.copyOf()
    override fun requirePowerOffOnClose() {
        check(pinAttempts == 0)
        confirmPowerOff = true
    }
    override fun close() {
        check(!closed)
        closed = true
    }
    override fun powerCycle(): Boolean { powerCycles++; return false }

    var closed = false
    var powerCycles = 0
    var confirmPowerOff = false
    var pinAttempts = 0
    var signatures = 0
    var calls = 0
    var pinReference = 0
    var selectedKey = 0
    var losePinResponse = false
    var pinStatus = 0x9000
    var malformedPinResponse = false
    var malformedFci = false
    var alternateFci = false
    var wrongEcho = false
    var corruptSignature = false
    var splitSignature = false
    var lostSignature = false
    var getResponses = 0

    /** Holder PIN change (TOK-18): the stored user value, its remaining budget and fault injection. */
    var storedUserPIN = String(pin())
    var userPINRemaining = 3
    var pinInfoReply: ByteArray? = null
    var changeReply: ByteArray? = null
    var loseChangeBeforeMutation = false
    var loseChangeAfterMutation = false
    var losePostcheckRead = false
    var statusReads = 0
    var mutations = 0
    val changeCommands = mutableListOf<String>()
    private var sha1 = false
    private var appletSelected = false
    private var selectedFile: ByteArray? = null
    private var verified = false
    private var signer: Credential? = null
    private var digest: ByteArray? = null
    private var remaining: ByteArray? = null

    override fun transmit(apdu: ByteArray): ByteArray {
        check(!closed)
        calls++
        if (apdu.u8(1) == 0x20) pinAttempts++
        if (apdu.contentEquals("00A4040C0BA000000018800000000662".decodeHex())) {
            check(pinAttempts == 0)
            appletSelected = true
            selectedFile = null
            return ok
        }
        check(appletSelected)
        return when (apdu.copyOf(4).toHex()) {
            "00A40800", "00A40000" -> {
                check(pinAttempts == 0 && apdu.size == 8 && apdu.u8(4) == 2 && apdu.u8(7) == 0)
                val fid = apdu.u8(5) * 256 + apdu.u8(6)
                check(apdu.u8(2) == if (fid in listOf(0x0204, 0x0005, 0x0101)) 8 else 0)
                val file = files[fid] ?: return bytesOf(0x6A, 0x82)
                selectedFile = file
                if (malformedFci) return bytesOf(0x6F, 4, 0x80, 2, 0xff) + ok
                if (alternateFci) return bytesOf(0x62, 4, 0x81, 2, file.size ushr 8, file.size) + ok
                bytesOf(0x6F, 8, 0x80, 2, file.size ushr 8, file.size, 0x83, 2, fid ushr 8, fid) + ok
            }
            "00CB00FF" -> {
                check(apdu.toHex() == "00CB00FF05A00383011100")
                statusReads++
                if (losePostcheckRead && mutations > 0) throw CardError.CardNotResponding()
                pinInfoReply ?: run {
                    val content = "830111".decodeHex() + "8C04F0000000".decodeHex() + "9C04F0000000".decodeHex() +
                        bytesOf(0xDF, 0x21, 4, userPINRemaining, 0xFF, 0xA5, 0x40) + "DF2702FFFF".decodeHex() + "DF280110".decodeHex()
                    bytesOf(0xA0, content.size) + content + ok
                }
            }
            "00240011" -> {
                check(confirmPowerOff && pinAttempts == 0 && apdu.size == 37 && apdu.u8(4) == 32)
                changeCommands += apdu.toHex()
                changeReply?.let { return it }
                if (loseChangeBeforeMutation) throw CardError.CardNotResponding()
                if (!apdu.copyOfRange(5, 21).contentEquals(storedUserPIN.toByteArray().copyOf(16))) {
                    userPINRemaining--
                    return if (userPINRemaining == 0) bytesOf(0x69, 0x83) else bytesOf(0x63, 0xC0 or userPINRemaining)
                }
                storedUserPIN = String(apdu.copyOfRange(21, 37)).trimEnd('\u0000')
                mutations++
                if (loseChangeAfterMutation) throw CardError.CardNotResponding()
                ok
            }
            "00200011", "00200083" -> {
                check(pinAttempts == 1 && !verified)
                pinReference = apdu.u8(3)
                val input = if (pinReference == 0x83) pin() else storedUserPIN.toCharArray()
                val length = if (model == Model.MD940) 16 else input.size
                check(apdu.size == length + 5 && apdu.u8(4) == length)
                check((0 until length).all { apdu.u8(it + 5) == (input.getOrNull(it)?.code ?: 0) })
                if (losePinResponse) throw CardError.CardNotResponding()
                if (malformedPinResponse) return bytesOf(0x90)
                verified = pinStatus == 0x9000
                bytesOf(pinStatus ushr 8, pinStatus)
            }
            "002241B6" -> {
                check(verified && signer == null && apdu.size == 11)
                sha1 = apdu.copyOf(10).toHex() == "002241B6068001028401"
                check(sha1 || apdu.copyOf(10).toHex() == "002241B6068001428401")
                selectedKey = apdu.u8(10)
                signer = when (selectedKey) {
                    model.signingKey -> first
                    model.exchangeKey -> checkNotNull(second)
                    else -> error("Unexpected synthetic signing key")
                }
                check(pinReference == if (model == Model.MD940 && signer === second) 0x83 else 0x11)
                ok
            }
            "002A90A0" -> {
                // SHA-256 takes the bare hash, SHA-1 the complete DigestInfo.
                val size = if (sha1) 35 else 32
                check(signer != null && digest == null && apdu.size == size + 8 && apdu.u8(size + 7) == size)
                check(apdu.copyOf(7).toHex() == if (sha1) "002A90A0259023" else "002A90A0229020")
                val input = apdu.copyOfRange(7, size + 7)
                digest = input
                (if (wrongEcho) ByteArray(size) else input) + ok
            }
            "002A9E9A" -> {
                signatures++
                check(signatures == 1 && apdu.contentEquals("002A9E9A00".decodeHex()))
                if (lostSignature) throw CardError.CardNotResponding()
                val prefix = if (sha1) ByteArray(0) else "3031300D060960864801650304020105000420".decodeHex()
                val result = checkNotNull(signer).signInfo(prefix + checkNotNull(digest))
                if (corruptSignature) result[0] = result[0] xor 1
                val chunk = if (splitSignature) 128 else 256
                if (result.size > chunk) {
                    remaining = result.copyOfRange(chunk, result.size)
                    result.copyOf(chunk) + bytesOf(0x61, result.size - chunk)
                } else result + ok
            }
            "00C00000" -> {
                getResponses++
                val rest = checkNotNull(remaining)
                check(apdu.size == 5 && apdu.u8(4) == rest.size % 256)
                remaining = null
                rest + ok
            }
            else -> {
                check(pinAttempts == 0 && apdu.size == 5 && apdu.u8(0) == 0 && apdu.u8(1) == 0xB0)
                val file = checkNotNull(selectedFile)
                val off = apdu.u8(2) * 256 + apdu.u8(3)
                val size = apdu.u8(4).let { if (it == 0) 256 else it }
                check(off + size <= file.size)
                file.copyOfRange(off, off + size) + ok
            }
        }
    }
}
