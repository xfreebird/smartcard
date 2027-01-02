package md.moldsign.core

import java.security.MessageDigest
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.interfaces.ECPublicKey

/** What only a Romanian identity card (CEI) answers with. None of them spends a PIN attempt. */
sealed class RomanianCeiError(message: String) : Exception(message) {
    /** A CEI was presented over NFC and no card access number was supplied. Nothing secret was asked of it. */
    class AccessNumberRequired : RomanianCeiError("The Romanian identity card needs its card access number")

    /** The card did not accept the access number. A card access number has no counter to exhaust. */
    class AccessNumberRejected : RomanianCeiError("The card access number does not match the card")

    /** The card is a CEI and this operation is not offered for it, or its signing certificate cannot be read. */
    class Unavailable : RomanianCeiError("This Romanian identity-card operation is not available")

    /**
     * The card, in a reader, refused a step of reading its photo and handwritten signature that a wrong access
     * number cannot cause: it does not give them through the reader. Nothing was wrong with the number, no PIN
     * was asked for or sent, and the same card gives them over NFC.
     */
    class ContactlessOnly : RomanianCeiError("The Romanian identity card does not give its photo and handwritten signature through the reader")
}

internal class CeiFiles(private val transport: ApduTransport) {
    /** The answer and its final status word, with GET RESPONSE followed. Only a lost connection throws. */
    fun exchange(command: ByteArray): Pair<ByteArray, Int> {
        var request = command
        var bytes = ByteArray(0)
        repeat(16) {
            val reply = ApduResponse.parse(transport.transmit(request))
            if (reply.data.size > 4096 - bytes.size) throw CardError.Protocol("Invalid CEI response")
            bytes += reply.data
            if (reply.sw1 != 0x61) return bytes to reply.sw
            request = bytesOf(0, 0xC0, 0, 0, reply.sw2)
        }
        throw CardError.Protocol("Invalid CEI response")
    }

    fun checked(command: ByteArray): ByteArray {
        val (bytes, status) = exchange(command)
        if (status != 0x9000) throw CardError.fromStatusWord(status, "CEI")
        return bytes
    }

    fun select(aid: ByteArray, p2: Int = 12) {
        checked(bytesOf(0, 0xA4, 4, p2, aid.size) + aid)
    }

    fun file(id: Int, tag: Int): ByteArray {
        checked(bytesOf(0, 0xA4, 2, 12, 2, id ushr 8, id))
        var bytes = ByteArray(0)
        fun read(count: Int) {
            val part = checked(bytesOf(0, 0xB0, bytes.size ushr 8, bytes.size, count))
            require(part.size == count)
            bytes += part
        }
        read(2)
        val size = bytes.u8(1)
        if (size >= 128) {
            require(size in 129..130)
            read(size - 128)
        }
        val header = ChipReader(bytes)
        require(header.tag() == tag)
        val length = header.length()
        require(length in 1..(4096 - bytes.size))
        val total = bytes.size + length
        while (bytes.size < total) read(minOf(192, total - bytes.size))
        return bytes
    }
}

class RomanianImages internal constructor(
    val document: IdentityDocument?,
    val handwriting: ByteArray?,
    val certificate: CertificateSummary,
) {
    val holder get() = certificate.commonName
    val portrait get() = document?.portrait ?: byteArrayOf()

    /** Fresh CEI1 transfer only. Neither saved copy contains this payload. */
    var phonePayload: ByteArray? = null
        internal set

    fun savedDetails() = requireNotNull(document).savedPreview(requireNotNull(certificate.der))

    companion object {
        fun restore(certificate: CertificateSummary, details: ByteArray?, signature: ByteArray?): RomanianImages {
            require(certificate.isRomanianCEI && (details != null || signature != null))
            val der = requireNotNull(certificate.der)
            RomanianCEI.publicKey(der)
            val document = details?.let { IdentityDocument.fromSavedPreview(it, der) }
            require(document == null || document.issuingState == "ROU")
            signature?.let {
                require(it.size <= IdentityDocument.PORTRAIT_LIMIT)
                ChipPortrait.dimensions(it, 0)
            }
            return RomanianImages(document, signature, certificate)
        }
    }
    fun placement(image: PdfStampEmblem.Raster): PdfStampPlacement {
        require(handwriting != null)
        val pixels = image.pixels
        for (i in pixels.indices) {
            val p = pixels[i]
            val luminance = ((p ushr 16 and 255) * 54 + (p ushr 8 and 255) * 183 + (p and 255) * 19) / 256
            pixels[i] = ((255 - luminance) shl 24) or 0x122649
        }
        return PdfStampPlacement(emblem = PdfStampEmblem.Raster(image.width, image.height, pixels),
            showsAppName = false, handwritingCertificate = Sha.sha256(requireNotNull(certificate.der)).toHex())
    }
    override fun toString() = "RomanianImages(<redacted>)"
}

/**
 * The Romanian identity card issued from 2025 (CEI). The card says which card it is: nobody chooses a country
 * (spec/country-profiles.md). Application identifiers shared with other cards are not an identification.
 */
object RomanianCEI {
    internal val national = "A000000077030C60000000FE00000500".decodeHex()
    internal val generic = "E828BD080FD25047656E65726963".decodeHex()

    /**
     * The signing PIN is set as six digits when the card is handed over and can be changed to as many as twelve
     * characters, letters and signs included. The card's other PIN, for authentication, is never asked for here.
     */
    const val PIN_MINIMUM = 6
    const val PIN_MAXIMUM = 12

    /** A card access number (CAN): exactly the six digits printed on the front of the card. Not a PIN. */
    fun accepts(code: String) = code.length == 6 && code.all { it in '0'..'9' }

    /** The signing PIN: six to twelve printable ASCII characters (`20`–`7E`). */
    fun acceptsPin(pin: CharArray) = pin.size in PIN_MINIMUM..PIN_MAXIMUM && pin.all { it.code in 0x20..0x7E }

    fun publicKey(der: ByteArray): ECPublicKey {
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(der.inputStream())
        val key = cert.publicKey as ECPublicKey
        require(cert.encoded.contentEquals(der) && key.params.order == org.bouncycastle.asn1.x9.ECNamedCurveTable.getByName("secp384r1").n)
        return key
    }

    /** Whether a signing certificate has the key of this profile (P-384). Says nothing about who issued it. */
    fun issued(der: ByteArray?): Boolean = der != null && der.size <= 4096 && runCatching { publicKey(der) }.isSuccess

    /**
     * "WMDA_ASP" in the historical bytes of the Moldovan CosmoX ID-A card. A card that says so is never asked
     * whether it is another country's: its proven session starts untouched.
     */
    private val moldovanMarker = "574D44415F415350".decodeHex()

    /**
     * The fifteen historical bytes of the CEI, the same in a reader and over NFC. Cards of other countries share
     * the first five, so all fifteen are compared.
     */
    private val romanianHistory = "80738421E055697800008083079000".decodeHex()

    fun isMoldovan(atr: ByteArray?): Boolean = atr != null && atr.size <= 33 && contains(atr, moldovanMarker)

    fun isRomanian(atr: ByteArray?): Boolean = atr != null && atr.size <= 33 && contains(atr, romanianHistory)

    private fun contains(bytes: ByteArray, part: ByteArray): Boolean =
        (0..bytes.size - part.size).any { at -> part.indices.all { bytes[at + it] == part[it] } }

    private fun <T> nationalSession(transport: ApduTransport, can: String?, action: (CeiFiles, CertificateSummary) -> T): T {
        require(TokenRecognizer.family(transport.answerToReset()) == null)
        val channel = if (can == null) {
            require(transport is LocalReaderTransport)
            CeiFiles(transport).select(national)
            null
        } else CeiPace.open(transport, can, national = true)
        try {
            val files = CeiFiles(channel ?: transport)
            files.select(generic)
            val der = files.file(0xCE8E, 0x30)
            publicKey(der)
            return action(files, CertificateSummary.eid(der))
        } finally { channel?.close() }
    }

    /**
     * The photo and the handwritten signature of the holder, read with the card access number and without a PIN.
     * The images are checked against the document's own signature and the signing certificate is compared with
     * [expected] before anything is returned.
     *
     * Over NFC the card is known to give them. Through a reader the same read is an attempt (the chip is one,
     * and whether it answers for these files through its contacts is the card's to say): when the card refuses
     * by status word to let its public access file be read, to start or continue the key agreement, or to
     * select the travel application, the read ends with [RomanianCeiError.ContactlessOnly]. `63xx` to the key
     * agreement stays the card's word about the access number, and a lost connection, an answer that is not
     * valid and another card's certificate stay what they are. One attempt: nothing is sent again.
     */
    fun readImages(transport: ApduTransport, can: String, expected: CertificateSummary?, forPhone: Boolean = false): RomanianImages {
        var transfer: ByteArray? = null
        val contact = transport is LocalReaderTransport
        require(!contact || expected?.isRomanianCEI == true)
        require(TokenRecognizer.family(transport.answerToReset()) == null)
        val (document, handwriting) = CeiPace.open(transport, can, national = false, throughReader = contact).use { channel ->
            val files = CeiFiles(channel)
            try {
                files.select("A0000002471001".decodeHex(), 0)
            } catch (error: CardError) {
                // The channel opened, so the number was right: the card has no travel application for a reader.
                if (contact && error.refusal != null) throw RomanianCeiError.ContactlessOnly()
                throw error
            }
            fun read(file: BacSession.File) = ChipFiles.readFile(file) { ins, parameters, data, le ->
                val header = bytesOf(0, ins, parameters ushr 8, parameters)
                val body = if (data.isEmpty()) header else header + bytesOf(data.size) + data
                ApduResponse.parse(channel.transmit(if (le == null) body else body + bytesOf(le)))
            }
            val sod = requireNotNull(read(BacSession.File.SOD))
            val dg1 = requireNotNull(read(BacSession.File.DG1))
            val dg2 = requireNotNull(read(BacSession.File.DG2))
            val dg7 = read(BacSession.File.DG7)
            IdentityDocumentIntegrity.verify(sod, dg1, dg2, null, dg7, romanian = true)
            val parsed = IdentityDocument.parse(dg1, dg2, null)
            require(parsed.issuingState == "ROU")
            val signature = dg7?.let {
                val group = ChipReader(it).onlyChild(0x67)
                require(group.smallNumber() == 1)
                group.only(0x5F43).also { image -> ChipPortrait.dimensions(image, 0) }
            }
            if (forPhone && expected != null) {
                val filesToShare = listOf(sod, dg1, dg2, dg7 ?: byteArrayOf())
                val size = 36 + filesToShare.sumOf { 4 + it.size }
                require(size <= 600 * 1024)
                transfer = java.nio.ByteBuffer.allocate(size).apply {
                    put("CEI1".toByteArray())
                    put(Sha.sha256(requireNotNull(expected.der)))
                    filesToShare.forEach { putInt(it.size); put(it) }
                }.array()
            }
            parsed to signature
        }
        return nationalSession(transport, if (contact) null else can) { _, certificate ->
            expected?.requireSameCard(certificate)
            RomanianImages(document, handwriting, certificate).also { it.phonePayload = transfer }
        }
    }
}

/** ECDSA P-384 signatures in their two forms: r ‖ s as the card and an XML signature carry it, DER as a CMS does. */
internal object CeiSignature {
    private const val WIDTH = 48

    /** r ‖ s (48 bytes each) as a DER SEQUENCE of two INTEGERs. */
    fun der(raw: ByteArray): ByteArray {
        if (raw.size != 2 * WIDTH) throw CardError.Protocol("Invalid CEI signature")
        fun scalar(start: Int): ByteArray {
            val value = java.math.BigInteger(1, raw.copyOfRange(start, start + WIDTH))
            if (value.signum() == 0) throw CardError.Protocol("Invalid CEI signature")
            return Der.tlv(2, value.toByteArray())
        }
        return Der.seq(scalar(0), scalar(WIDTH))
    }

    /** A canonical DER SEQUENCE of two positive INTEGERs as r ‖ s, 48 bytes each. */
    fun raw(der: ByteArray): ByteArray {
        val invalid = CardError.Protocol("Invalid CEI signature")
        val node = try { Der.read(der) } catch (error: RuntimeException) { throw invalid } catch (error: CardError) { throw invalid }
        val parts = try { node.children() } catch (error: RuntimeException) { throw invalid } catch (error: CardError) { throw invalid }
        if (node.tag != 0x30 || node.end != der.size || parts.size != 2) throw invalid
        val out = ByteArray(2 * WIDTH)
        parts.forEachIndexed { index, part ->
            val bytes = part.content
            // Positive and in its shortest form: one leading zero only before a byte with the high bit set.
            if (part.tag != 2 || bytes.isEmpty() || bytes[0] < 0 || (bytes.size > 1 && bytes[0].toInt() == 0 && bytes[1] >= 0)) throw invalid
            val value = if (bytes[0].toInt() == 0) bytes.copyOfRange(1, bytes.size) else bytes
            if (value.isEmpty() || value.size > WIDTH) throw invalid
            System.arraycopy(value, 0, out, index * WIDTH + WIDTH - value.size, value.size)
        }
        return out
    }

    /** Whether [signatureDer] is the signature of the key in [certificate] over the 48-byte [digest]. */
    fun verify(signatureDer: ByteArray, digest: ByteArray, certificate: ByteArray): Boolean = try {
        digest.size == WIDTH && Signature.getInstance("NONEwithECDSA").run {
            initVerify(RomanianCEI.publicKey(certificate))
            update(digest)
            verify(signatureDer)
        }
    } catch (error: Exception) {
        false
    }
}

/**
 * How the signing key is chosen (MANAGE SECURITY ENVIRONMENT) and asked to sign. The card's documentation is not
 * public, so the forms are the ones programs that work with real cards send, in their order: ID Signer 1.6.13
 * first, then the one this project started with (spec/country-profiles.md, "What the card is sent"). None was
 * sent to a card by this project.
 */
internal class CeiSigningCommand private constructor(template: Int, data: String, signature: Boolean, val asksPinAgain: Boolean) {
    /** `00 22 41 A4` (authentication template) or `00 22 41 B6` (signature template), with its data. */
    val selection: ByteArray = data.decodeHex().let { bytesOf(0, 0x22, 0x41, template, it.size) + it }

    /** INTERNAL AUTHENTICATE `00 88 00 00` or COMPUTE DIGITAL SIGNATURE `00 2A 9E 9A`. */
    val header: ByteArray = if (signature) bytesOf(0, 0x2A, 0x9E, 0x9A) else bytesOf(0, 0x88, 0, 0)

    companion object {
        /** [asksPinAgain]: the signing PIN once more after the key is chosen, as a signature key may ask it for every signature. */
        val authentication = listOf(
            CeiSigningCommand(0xA4, "8004FF200800840181", false, false),
            CeiSigningCommand(0xA4, "840181", false, false),
            CeiSigningCommand(0xA4, "840181800104", false, false),
            CeiSigningCommand(0xA4, "950140840181", false, false),
            CeiSigningCommand(0xA4, "800104840181", false, false),
            CeiSigningCommand(0xB6, "8004FF150800840181", true, false),
        )
        val signing = listOf(
            CeiSigningCommand(0xA4, "8004FF20080084018E", signature = false, asksPinAgain = false),
            CeiSigningCommand(0xB6, "8004FF15080084018E", signature = true, asksPinAgain = true),
            CeiSigningCommand(0xB6, "84018E", signature = true, asksPinAgain = true),
            CeiSigningCommand(0xB6, "80010484018E", signature = true, asksPinAgain = true),
        )
    }
}

/**
 * One operation on a CEI over a connection its caller owns: the signing certificate, or one signature with one
 * PIN. The same commands go to a card in a reader and into the NFC channel. No other profile is tried when the
 * card refuses.
 */
internal class RomanianCeiCard(private val files: CeiFiles) {
    fun readHubCertificate(): ByteArray {
        check(!consumed)
        return files.file(0xCE81, 0x30).also { require(RomanianCEI.issued(it)) }
    }

    fun authenticateHub(digest: ByteArray, approved: ByteArray, pin: CharArray, checkActive: () -> Unit): ByteArray {
        require(digest.size == 48 && RomanianHub.acceptsPin(pin))
        val live = try { readHubCertificate() } finally { consumed = true }
        if (!live.contentEquals(approved)) throw CardError.CardChanged(Sha.sha1(approved).toHex(), Sha.sha1(live).toHex())
        checkActive()
        sendPin(pin, authentication = true)
        return sign(digest, approved, CeiSigningCommand.authentication) { error("Authentication cannot retry a PIN") }
    }

    private var consumed = false

    /** Reads files only. Over NFC the read happens inside the channel the card access number opened. */
    fun readSigningCertificate(): ByteArray {
        if (consumed) throw CardError.Protocol("This card operation has already ended")
        val der = files.file(0xCE8E, 0x30)
        if (!RomanianCEI.issued(der)) throw CardError.Protocol("The Romanian identity card returned an invalid certificate")
        return der
    }

    /**
     * One signature with one PIN. The card's certificate is read and compared with [expectedCertificate] before
     * the PIN is sent. The card signs the 48-byte SHA-384 [digest] itself: no DigestInfo. The answer is the DER
     * signature, checked against the certificate.
     */
    fun signSha384(digest: ByteArray, expectedCertificate: ByteArray, pin: CharArray, verified: () -> Unit = {}): ByteArray {
        if (consumed) throw CardError.Protocol("This card operation has already ended")
        if (digest.size != 48 || !RomanianCEI.acceptsPin(pin)) throw CardError.Protocol("Invalid Romanian identity-card input")
        val live = try { readSigningCertificate() } finally { consumed = true }
        if (!MessageDigest.isEqual(live, expectedCertificate))
            throw CardError.CardChanged(Sha.sha1(expectedCertificate).toHex(), Sha.sha1(live).toHex())
        sendPin(pin)
        verified()
        return sign(digest, expectedCertificate) { sendPin(pin) }
    }

    /**
     * Chooses the key and asks for the signature, one known form after another, the same in a reader and in the
     * NFC channel. Only explicit unsupported commands allow fallback. The 96 bytes the card
     * returns are the answer and must be this certificate's signature. [again] sends the PIN the card has just
     * accepted once more, where a form needs it between choosing the key and signing.
     */
    private fun sign(digest: ByteArray, certificate: ByteArray, forms: List<CeiSigningCommand> = CeiSigningCommand.signing, again: () -> Unit): ByteArray {
        var refusal = 0x6A88
        for (command in forms) {
            val (reply, chosen) = files.exchange(command.selection)
            if (chosen != 0x9000) {
                if (reply.isNotEmpty() || chosen !in listOf(0x6A80, 0x6A86, 0x6A88, 0x6D00))
                    throw CardError.UnexpectedStatus(chosen, "CEI")
                refusal = chosen
                continue
            }
            if (command.asksPinAgain) again()
            val (raw, status) = files.exchange(command.header + bytesOf(48) + digest + bytesOf(0))
            if (status == 0x6D00 && raw.isEmpty()) { refusal = status; continue }
            if (status != 0x9000) throw CardError.UnexpectedStatus(status, "CEI")
            if (raw.size != 96) throw CardError.Protocol("Invalid CEI signature length")
            val signature = CeiSignature.der(raw)
            if (!CeiSignature.verify(signature, digest, certificate))
                throw CardError.Protocol("The Romanian identity card returned an invalid signature")
            return signature
        }
        // No form was accepted: what the card answered last, as it is. It is the answer to a key choice or to a
        // signature command, so it is never read as a word about the PIN.
        throw CardError.UnexpectedStatus(refusal, "CEI")
    }

    /**
     * VERIFY: the PIN as ASCII, filled to twelve bytes with FF. Anything but success is an error: a PIN the card
     * did not accept is never sent a second time.
     */
    private fun sendPin(pin: CharArray, authentication: Boolean = false) {
        if (!(if (authentication) RomanianHub.acceptsPin(pin) else RomanianCEI.acceptsPin(pin)))
            throw CardError.Protocol("Invalid Romanian identity-card input")
        val verify = bytesOf(0, 0x20, 0, if (authentication) 3 else 5, 12) + ByteArray(12) { if (it < pin.size) pin[it].code.toByte() else -1 }
        val status = try { files.exchange(verify).second } finally { verify.fill(0) }
        if (status == 0x6983 || status == 0x63C0) throw CardError.PinBlocked()
        if (status and 0xFFF0 == 0x63C0) throw CardError.WrongPin(status and 15)
        if (status != 0x9000) throw CardError.fromStatusWord(status, "VERIFY")
    }

    companion object {
        /**
         * Asks a card in a local reader whether it is a CEI: read-only commands, never a PIN or an authentication.
         * A card that answers any of them with a refusal, or holds something else there, is not one (null): the
         * Moldovan card has the same two applications and no such file. A lost connection is an error.
         */
        fun probe(transport: ApduTransport): RomanianCeiCard? {
            if (transport !is LocalReaderTransport) return null
            val files = CeiFiles(transport)
            fun accepted(command: ByteArray): ByteArray? = files.exchange(command).let { (data, status) -> data.takeIf { status == 0x9000 } }
            accepted(bytesOf(0, 0xA4, 4, 12, RomanianCEI.national.size) + RomanianCEI.national) ?: return null
            accepted(bytesOf(0, 0xA4, 4, 12, RomanianCEI.generic.size) + RomanianCEI.generic) ?: return null
            accepted(bytesOf(0, 0xA4, 2, 12, 2, 0xCE, 0x8E)) ?: return null
            val start = accepted(bytesOf(0, 0xB0, 0, 0, 2)) ?: return null
            if (start.size != 2 || start.u8(0) != 0x30) return null
            return RomanianCeiCard(files)
        }

        /** Another operation on a session that is already open: the protected channel of one NFC presentation. */
        fun resume(session: RomanianCeiSession): RomanianCeiCard {
            val files = CeiFiles(session.channel)
            files.select(RomanianCEI.generic)
            return RomanianCeiCard(files)
        }
    }
}

/**
 * The protected channel of one NFC presentation of a CEI, kept for the documents of a batch. Whoever opened the
 * connection ends it: [close] from a signing session leaves the channel open, [end] forgets its keys.
 */
class RomanianCeiSession private constructor(
    private val base: ApduTransport,
    internal val channel: CeiPace,
    der: ByteArray,
) : ApduTransport {
    private val signingCertificate = der.copyOf()

    /** The signing certificate read inside the channel, before any PIN. */
    val certificate: ByteArray get() = signingCertificate.copyOf()
    override val readerName: String get() = base.readerName
    override fun transmit(apdu: ByteArray): ByteArray = channel.transmit(apdu)
    override fun close() {}

    /** Forgets the session keys. The connection itself belongs to the caller. */
    fun end() = channel.close()

    companion object {
        /** Card access number → PACE → national application → signing certificate. One attempt, nothing retried. */
        fun open(transport: ApduTransport, can: String): RomanianCeiSession {
            if (!RomanianCEI.accepts(can)) throw CardError.Protocol("Invalid card access number")
            TokenRecognizer.requireEid(transport.answerToReset())
            val channel = CeiPace.open(transport, can, national = true)
            try {
                val files = CeiFiles(channel)
                files.select(RomanianCEI.generic)
                val der = files.file(0xCE8E, 0x30)
                if (!RomanianCEI.issued(der)) throw CardError.Protocol("The Romanian identity card returned an invalid certificate")
                return RomanianCeiSession(transport, channel, der)
            } catch (error: Exception) {
                channel.close()
                throw error
            }
        }
    }
}

/**
 * Finds out which identity card was presented over NFC, before any PIN. Nobody chooses a country: the Moldovan
 * card lets its signing certificate be read, the Romanian CEI answers only after its card access number (six
 * digits printed on the card) opens a protected channel.
 */
object ContactlessEid {
    class Card internal constructor(
        val certificate: CertificateSummary,
        /** What the signing service uses for this card: the same connection for a Moldovan card, the protected channel for a CEI. */
        val transport: ApduTransport,
        /** The channel to end when the presentation is over. Null for a Moldovan card. */
        val session: RomanianCeiSession?,
    )

    /**
     * [can]: what the person entered or this device keeps for the card they chose; null when none is known.
     * [expectingRomanian]: the identity the person chose is a CEI, which is then opened directly, without first
     * asking it the Moldovan card's questions.
     *
     * Fails with [RomanianCeiError.AccessNumberRequired] for a CEI without a number (nothing secret was asked of
     * the card) and [RomanianCeiError.AccessNumberRejected] when the card refuses the number.
     */
    fun identify(transport: ApduTransport, can: String? = null, expectingRomanian: Boolean = false): Card {
        // A card's answer to selection names it, where the platform hands over the historical bytes.
        val history = transport.answerToReset()
        TokenRecognizer.requireEid(history)
        if (expectingRomanian || RomanianCEI.isRomanian(history)) {
            return romanian(transport, can ?: throw RomanianCeiError.AccessNumberRequired())
        }
        val der = try {
            ContactlessCertificateReader.read(transport)
        } catch (refusal: CardError) {
            // Only an answer from the card leads to the other profile. A lost connection stays what it is.
            if (!isStatus(refusal) || RomanianCEI.isMoldovan(history) || !hasAccessParameters(transport)) throw refusal
            return romanian(transport, can ?: throw RomanianCeiError.AccessNumberRequired())
        }
        return Card(CertificateSummary.parse(der), transport, null)
    }

    /** The card answered with a status word. Nothing about the connection. */
    private fun isStatus(error: CardError): Boolean = error is CardError.UnexpectedStatus || error is CardError.CardStateStuck ||
        error is CardError.PinBlocked || (error is CardError.SmOutOfSync && error.statusWord != null)

    /** EF.CardAccess names a PACE mechanism this app knows: a public file, read without any secret. */
    private fun hasAccessParameters(transport: ApduTransport): Boolean = try {
        CeiPace.readParameters(transport)
        true
    } catch (error: CardError.CardNotResponding) {
        throw error
    } catch (error: Exception) {
        false
    }

    private fun romanian(transport: ApduTransport, can: String): Card {
        if (!RomanianCEI.accepts(can)) throw CardError.Protocol("Invalid card access number")
        val session = RomanianCeiSession.open(transport, can)
        return Card(CertificateSummary.eid(session.certificate), session, session)
    }
}
