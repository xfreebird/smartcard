package md.moldsign.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import java.io.ByteArrayOutputStream

/**
 * Card-side IAS/ECC + SM simulator. [certificateDer] is what EF 0001 holds (default: a 1799-byte pseudo
 * certificate that is not parseable X.509). Test fixture: shared by the core's card tests and, through
 * [TestEidCard], by the app's.
 */
internal class SimulatedCard(
    v: Any?,
    certificateDer: ByteArray? = null,
    /** PIN objects by reference. Pass the same map to several instances for a chip that keeps its PINs across presentations. */
    val pins: MutableMap<Int, PinObject> = issuedPins(PIN, 3),
) : LocalReaderTransport {
    companion object {
        const val PIN = "123456"

        /** The same PIN on the three objects, as on an issued card; the real card allows ten tries. */
        fun issuedPins(pin: String, tries: Int = 10): MutableMap<Int, PinObject> = mutableMapOf(
            0x03 to PinObject(pin, tries), 0x0A to PinObject(pin, tries), 0x0B to PinObject(pin, tries),
            0x04 to PinObject("87654321", 5),
        )

        fun fakeSignature(digestInfo: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            var block = digestInfo
            while (out.size() < 512) {
                block = Sha.sha256(block)
                out.write(block)
            }
            return out.toByteArray().copyOf(512)
        }
    }

    override val readerName = "Simulated miniLector"
    override val readerId = "usb-1"
    override val generation = 1L
    val plainLog = mutableListOf<String>()
    var getResponses = 0
    var verifyOverride: Int? = null
    var mseOverride: Int? = null
    var selectOverride: Int? = null
    val extraFiles = mutableMapOf<String,ByteArray>()
    var decryptKey: java.security.PrivateKey? = null
    /** With a key the card signs for real (PKCS#1 v1.5 over the DigestInfo), so the signature verifies. */
    var signingKey: java.security.PrivateKey? = null
    var decryptAttempts = 0
    private var verified = false
    private var decryptionSelected = false

    private val kdf = v.obj("kdf")
    private val serial = kdf.str("serial_ascii").toByteArray(Charsets.US_ASCII)
    private val seed = kdf.str("seed_ascii").toByteArray(Charsets.US_ASCII)
    private val ea = v.obj("external_auth")
    private val authResponse = v.obj("response_decode").hex("response")

    private var sessEnc: Aes? = null
    private var sessMac = ByteArray(0)
    private var ssc = ByteArray(16)
    private var pending = ByteArray(0)
    private var selectedFile = ""
    /**
     * The card holds the holder's PIN three times (main 03 under the MF, signature 0A in the eSIGN application,
     * encryption 0B in the Generic application) plus an unblocking code (04). All three start equal, as on an
     * issued card.
     */
    class PinObject(var value: String, val maxTries: Int, var triesLeft: Int = maxTries)

    /** PIN retry counter as the card keeps it: a test can prove a PIN never reached this card. */
    val attempts: Int get() = pins.getValue(0x03).triesLeft
    var verifyAttempts = 0
        private set
    var changeAttempts = 0
        private set

    /** What the card executed under secure messaging, in order: "INS P1 P2 body-length", e.g. "24 00 8A 16". */
    val executed = mutableListOf<String>()

    /** Faults for one command, chosen by instruction and P2. */
    sealed class Fault {
        /** The reader loses the card before the command reaches it. */
        object LostBefore : Fault()
        /** The card executes the command and the answer never arrives. */
        object LostAfter : Fault()
        /** The card answers outside secure messaging with this status and executes nothing. */
        data class Bare(val status: Int) : Fault()
    }
    var fault: ((instruction: Int, p2: Int) -> Fault?)? = null

    private enum class Application { MASTER_FILE, GENERIC, SIGNATURE }
    private var application = Application.MASTER_FILE

    /** 1799-byte pseudo certificate; chunk ends at file offsets 131/259 are 00/80 (double-unpad trap). */
    val certificate: ByteArray = certificateDer ?: ByteArray(1799) { (it * 7 + 3).toByte() }.also {
        val outer = it.size - 4
        it[0] = 0x30; it[1] = 0x82.toByte(); it[2] = (outer ushr 8).toByte(); it[3] = outer.toByte()
        it[4] = 0x30; it[5] = 0x82.toByte(); it[6] = 0x04; it[7] = 0xEB.toByte()
        it[131] = 0x00
        it[259] = 0x80.toByte()
        it[387] = 0x00; it[386] = 0x00
    }

    override fun transmit(apdu: ByteArray): ByteArray {
        if ((apdu.u8(0) and 0x0C) == 0x0C) return smCommand(apdu)
        val hex = apdu.toHex()
        plainLog += hex
        return when {
            hex.startsWith("00C00000") -> {
                getResponses++
                val n = apdu.u8(4).let { if (it == 0) 256 else it }
                chunk(n)
            }
            hex.startsWith("00A40400") || hex.startsWith("00A40404") -> ok()
            hex == "00A4020402000100" -> { selectedFile = "0001"; ok() }
            hex.startsWith("00B0") && selectedFile == "0001" -> {
                val offset = apdu.u8(2) * 256 + apdu.u8(3)
                certificate.copyOfRange(offset, minOf(certificate.size, offset + apdu.u8(4))) + ok()
            }
            hex == "00A4000C023F0000" -> ok()
            hex == "00A4020402D00300" -> { selectedFile = "D003"; ok() }
            hex == "00A4020402D00400" -> { selectedFile = "D004"; ok() }
            hex == "00B0000012" && selectedFile == "D003" -> bytesOf(0x04, 0x10) + serial + ok()
            hex == "00B0000010" && selectedFile == "D004" -> seed + ok()
            hex == "0022C1A4098004FF40108C830104" -> ok()
            hex == "0084000010" -> ea.hex("rnd_icc") + ok()
            hex.startsWith("0082000060") -> {
                val payload = apdu.copyOfRange(5, apdu.size)
                val (kenc, kmac) = CosmoXCard.deriveAdminKeys(seed, serial)
                val ct = payload.copyOf(80)
                assertArrayEquals(Cmac.aesCmac(kmac, ct), payload.copyOfRange(80, 96))
                val plain = Aes(kenc).cbcDecrypt(ct, ByteArray(16))
                assertArrayEquals(ea.hex("rnd_icc"), plain.copyOfRange(24, 40))
                assertArrayEquals(serial.takeLast(8).toByteArray(), plain.copyOfRange(40, 48))
                val terminalRandom = plain.copyOfRange(0, 16)
                val terminalKey = plain.copyOfRange(48, 80)
                val cardPlain = Aes(kenc).cbcDecrypt(authResponse.copyOf(80), ByteArray(16))
                val kIcc = cardPlain.copyOfRange(48, 80)
                val response = ea.hex("rnd_icc") + serial.takeLast(8).toByteArray() + terminalRandom + CosmoXCard.SN_IFD + kIcc
                val responseCt = Aes(kenc).cbcEncrypt(response, ByteArray(16))
                val (enc, mac) = CosmoXCard.deriveSessionKeys(kIcc, terminalKey)
                sessEnc = Aes(enc); sessMac = mac
                ssc = ea.hex("rnd_icc").copyOfRange(8, 16) + terminalRandom.copyOfRange(8, 16)
                responseCt + Cmac.aesCmac(kmac, responseCt) + ok()
            }
            else -> sw(0x6D00)
        }
    }

    private fun inc() {
        for (i in 15 downTo 0) {
            ssc[i] = (ssc[i] + 1).toByte()
            if (ssc[i].toInt() != 0) break
        }
    }

    private fun smCommand(apdu: ByteArray): ByteArray {
        val enc = sessEnc ?: return sw(0x6988)
        val injected = fault?.invoke(apdu.u8(1), apdu.u8(3))
        if (injected == Fault.LostBefore) throw CardError.CardNotResponding()
        if (injected is Fault.Bare) return sw(injected.status)
        assertEquals("SM APDU must end with Le=00", 0, apdu.u8(apdu.size - 1))
        val extended = apdu.u8(4) == 0
        val start = if(extended) 7 else 5
        val lc = if(extended) apdu.u8(5)*256+apdu.u8(6) else apdu.u8(4)
        assertEquals("Lc covers the TLVs", apdu.size-start-(if(extended)2 else 1),lc)
        val tlvs = apdu.copyOfRange(start,start+lc)
        inc()
        // Parse TLVs and check the MAC with the card's own SSC.
        var pos = 0
        var data = ByteArray(0)
        var le: Int? = null
        var macEnd = 0
        var mac = ByteArray(0)
        while (pos < tlvs.size) {
            val tag = tlvs.u8(pos)
            var len = tlvs.u8(pos + 1)
            var hdr = 2
            if (len == 0x81) { len = tlvs.u8(pos + 2); hdr = 3 }
            else if (len == 0x82) { len = tlvs.u8(pos+2)*256+tlvs.u8(pos+3); hdr = 4 }
            val content = tlvs.copyOfRange(pos + hdr, pos + hdr + len)
            when (tag) {
                0x87 -> data = Iso9797.unpad(enc.cbcDecrypt(content.copyOfRange(1, content.size), enc.ecbEncryptBlock(ssc)))
                0x85 -> data = Iso9797.unpad(enc.cbcDecrypt(content, enc.ecbEncryptBlock(ssc)))   // odd instruction: no padding indicator
                0x97 -> le = content.fold(0) { n,b -> n*256+(b.toInt() and 255) }
                0x8E -> { mac = content; macEnd = pos }
            }
            pos += hdr + len
        }
        val header = bytesOf(apdu.u8(0), apdu.u8(1), apdu.u8(2), apdu.u8(3))
        val expected = Cmac.aesCmac(sessMac, Iso9797.pad(ssc + Iso9797.pad(header) + tlvs.copyOfRange(0, macEnd))).copyOf(8)
        if (!expected.contentEquals(mac)) return sw(0x6988)

        val ins = apdu.u8(1)
        plainLog += "SM:%02X".format(ins)
        executed += "%02X %02X %02X %d".format(ins, apdu.u8(2), apdu.u8(3), data.size)
        val reply = when (ins) {
            0xA4 -> {
                if (apdu.u8(2) == 0x02) selectedFile = data.toHex()
                if (apdu.u8(2) == 0x04) application = when {
                    data.contentEquals(CosmoXCard.GENERIC_ADF) -> Application.GENERIC
                    data.contentEquals(SIGNATURE_ADF) -> Application.SIGNATURE
                    else -> throw AssertionError("Unknown application ${data.toHex()}")
                }
                if (apdu.u8(2) == 0x00 && data.toHex() == "3F00") application = Application.MASTER_FILE
                swOnly(selectOverride ?: 0x9000)
            }
            0xB0 -> {
                val off = ((apdu.u8(2) and 0x7F) shl 8) or apdu.u8(3)
                val n = (le ?: 0).let { if (it == 0) 256 else it }
                val file = extraFiles[selectedFile] ?: certificate
                if(off>=file.size) swOnly(0x6b00) else smData(file.copyOfRange(off,minOf(off+n,file.size)))
            }
            0x20 -> {
                val reference = pinReference(apdu.u8(3))
                when {
                    reference == null -> swOnly(0x6A88)
                    verifyOverride != null -> swOnly(verifyOverride!!)
                    else -> {
                        verifyAttempts++
                        val status = check(reference, String(data, Charsets.US_ASCII))
                        if (reference == 0x03 && status == 0x9000) verified = true
                        swOnly(status)
                    }
                }
            }
            0x24 -> {
                // CHANGE REFERENCE DATA: the current and the new value, eight bytes each as the card stores them.
                val reference = pinReference(apdu.u8(3))
                when {
                    apdu.u8(2) != 0x00 || reference == null -> swOnly(0x6A88)
                    else -> {
                        changeAttempts++
                        if (data.size != 16) swOnly(0x6700) else {
                            val status = check(reference, String(data.copyOf(8), Charsets.US_ASCII))
                            if (status == 0x9000) pins.getValue(reference).value = String(data.copyOfRange(8, 16), Charsets.US_ASCII)
                            swOnly(status)
                        }
                    }
                }
            }
            0xCB -> {
                // GET DATA for a PIN object's control parameters: 4D 08 70 06 BF 81 <reference> 02 A0 80
                val hex = data.toHex()
                val pin = if (data.size == 10) pins[data.u8(6)] else null
                if (apdu.u8(2) != 0x3F || apdu.u8(3) != 0xFF || !hex.startsWith("4D087006BF81") || !hex.endsWith("02A080") ||
                    application != Application.MASTER_FILE || pin == null || data.u8(6) !in listOf(0x03, 0x04)) swOnly(0x6A88)
                else {
                    val access = "8C05F1000014009C05F100001400".decodeHex()
                    val parameters = bytesOf(0x80, 0x02, 0x00, 0x08, 0x9A, 0x01, pin.maxTries, 0x9B, 0x01, pin.triesLeft) +
                        SecureChannel.tlv(0xA1, access)
                    val description = SecureChannel.tlv(0xA0, parameters)
                    smData(SecureChannel.tlv(0x70, bytesOf(0xBF, 0x81, data.u8(6), description.size) + description), odd = true)
                }
            }
            0x22 -> {
                if(apdu.u8(3)==0xb8) {
                    assertEquals(0x41,apdu.u8(2));assertEquals("80011A840182",data.toHex());decryptionSelected=true
                } else {
                    assertEquals("41A4", "%02X%02X".format(apdu.u8(2), apdu.u8(3)))
                    assertEquals("800102840181", data.toHex())
                }
                swOnly(mseOverride ?: 0x9000)
            }
            0x2a -> {
                decryptAttempts++
                assertTrue(verified && decryptionSelected)
                assertEquals(0x80,apdu.u8(2));assertEquals(0x86,apdu.u8(3));assertEquals(257,data.size);assertEquals(0x81,data.u8(0))
                val cipher=javax.crypto.Cipher.getInstance("RSA/ECB/PKCS1Padding")
                cipher.init(javax.crypto.Cipher.DECRYPT_MODE,requireNotNull(decryptKey))
                smData(cipher.doFinal(data.copyOfRange(1,data.size)))
            }
            0x88 -> {
                assertTrue("INTERNAL AUTHENTICATE needs a verified PIN", verified)
                smData(signingKey?.let { key ->
                    java.security.Signature.getInstance("NONEwithRSA").run { initSign(key); update(data); sign() }
                } ?: fakeSignature(data))
            }
            else -> swOnly(0x6D00)
        }
        if (injected == Fault.LostAfter) throw CardError.CardNotResponding()
        return reply
    }

    /**
     * P2 of VERIFY / CHANGE: 03 is global; with bit 8 set the card looks in the selected application and then in
     * its parents, so 83 finds the main PIN from anywhere, 8A and 8B only in their own application.
     */
    private fun pinReference(p2: Int): Int? = when {
        p2 == 0x03 || p2 == 0x83 -> 0x03
        p2 == 0x8A && application == Application.SIGNATURE -> 0x0A
        p2 == 0x8B && application == Application.GENERIC -> 0x0B
        else -> null
    }

    private fun check(reference: Int, candidate: String): Int {
        val pin = pins.getValue(reference)
        if (pin.triesLeft == 0) return 0x6983
        if (candidate == pin.value) { pin.triesLeft = pin.maxTries; return 0x9000 }
        pin.triesLeft--
        return 0x63C0 or pin.triesLeft
    }

    /** SW-only reply: the card still advances its SSC. */
    private fun swOnly(code: Int): ByteArray {
        inc()
        if (code != 0x9000) return sw(code)
        val status = SecureChannel.tlv(0x99, bytesOf(0x90, 0))
        val mac = Cmac.aesCmac(sessMac, Iso9797.pad(ssc + status)).copyOf(8)
        return status + SecureChannel.tlv(0x8E, mac) + ok()
    }

    /** 87 / 99 / 8E reply, split with 61xx when longer than 256 bytes. */
    private fun smData(plain: ByteArray, odd: Boolean = false): ByteArray {
        val enc = sessEnc!!
        inc()
        val ct = enc.cbcEncrypt(Iso9797.pad(plain), enc.ecbEncryptBlock(ssc))
        val t87 = if (odd) SecureChannel.tlv(0x85, ct) else SecureChannel.tlv(0x87, byteArrayOf(0x01) + ct)
        val t99 = SecureChannel.tlv(0x99, bytesOf(0x90, 0x00))
        val mac = Cmac.aesCmac(sessMac, Iso9797.pad(ssc + t87 + t99)).copyOf(8)
        pending = t87 + t99 + SecureChannel.tlv(0x8E, mac)
        return chunk(256)
    }

    private fun chunk(max: Int): ByteArray {
        val n = minOf(max, pending.size)
        val head = pending.copyOfRange(0, n)
        pending = pending.copyOfRange(n, pending.size)
        return if (pending.isEmpty()) head + ok() else head + bytesOf(0x61, minOf(pending.size, 0xFF) and 0xFF)
    }

    private fun ok() = sw(0x9000)

    private fun sw(code: Int) = bytesOf(code ushr 8, code and 0xFF)

    override fun close() {}
}
