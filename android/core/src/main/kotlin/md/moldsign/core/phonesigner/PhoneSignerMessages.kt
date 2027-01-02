package md.moldsign.core.phonesigner

import md.moldsign.core.CardError
import md.moldsign.core.RomanianHub
import md.moldsign.core.MiniJson
import md.moldsign.core.Sha
import md.moldsign.core.TokenFamily
import md.moldsign.core.XadesDigest
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.security.Signature
import java.security.cert.CertificateFactory
import java.util.Base64
import java.util.Locale
import kotlin.coroutines.cancellation.CancellationException

/**
 * Phone signer (spec/phone-signer.md, PS-09): a computer asks this phone for one card signature over one
 * DigestInfo. The PIN, the approval and the whole card conversation stay on the phone. Kotlin port of the
 * phone's half of `MoldSignKit/PhoneSigner`; `spec/vectors/phone-signer.json` gates it.
 */
object PhoneSigner {
    const val PROTOCOL_VERSION = 1

    /** Largest plaintext message either side accepts. */
    const val MAX_MESSAGE_BYTES = 15 * 1024

    /** IDP v1 allows a 256 KiB portrait plus 1 KiB for fields. Each base64 chunk fits one record. */
    const val MAX_PREVIEW_BYTES = 257 * 1024
    const val PREVIEW_CHUNK_BYTES = 9 * 1024
    const val PREVIEW_TIMEOUT_MS = 180_000L

    /** Names shown on the approval sheet: bounded so a request cannot grow without limit. */
    const val MAX_DOCUMENTS = 50

    /** Unicode scalars in one document name on the wire; longer names are shortened in the middle. */
    const val MAX_DOCUMENT_NAME_LENGTH = 64

    /** Unicode scalars in a device name or an origin. */
    const val MAX_NAME_LENGTH = 200

    /** One approval and one PIN entry cover a batch for this long without a new signature. */
    const val BATCH_IDLE_LIMIT_MS = 300_000L

    /** Digits of the code the computer shows when a phone connects for the first time. */
    const val PAIRING_CODE_LENGTH = 6

    /** A stranger's computer must not hold the phone's attention: handshakes are short. */
    const val HANDSHAKE_TIMEOUT_MS = 10_000L

    /** How long the phone looks for the computer whose code it scanned. */
    const val PAIRING_CONFIRMATION_TIMEOUT_MS = 120_000L

    /** Bluetooth LE profile (spec/phone-signer.md §6). One fixed service for every phone. */
    const val BLUETOOTH_SERVICE = "c19efc63-1ba4-46ff-bb2f-55999bba8864"

    /** Computer → phone, write with response. */
    const val BLUETOOTH_TO_PHONE = "1cd9562e-5253-4a96-9ce7-3913eec4552f"

    /** Phone → computer, notifications. */
    const val BLUETOOTH_TO_COMPUTER = "008ca4f3-59a5-403d-9c3f-425c69157b08"

    /** Lengths are counted in Unicode scalars so every port agrees on them. */
    fun scalarCount(text: String): Int = text.codePointCount(0, text.length)

    /** A display name clipped to what the other side accepts, without control characters. */
    fun displayName(name: String): String = join(printable(name).take(MAX_NAME_LENGTH))

    /** A document name for the approval sheet: the start and the end (with the extension) survive. */
    fun documentName(name: String): String {
        val scalars = printable(name)
        if (scalars.isEmpty()) return "-"
        if (scalars.size <= MAX_DOCUMENT_NAME_LENGTH) return join(scalars)
        val tail = 23
        val head = MAX_DOCUMENT_NAME_LENGTH - tail - 1
        return join(scalars.take(head)) + "…" + join(scalars.takeLast(tail))
    }

    /** Device names are never empty on the wire. */
    fun deviceName(name: String): String = displayName(name).trim().ifEmpty { "-" }

    /** Unicode categories Cc and Cf are removed, the set the Swift reference removes. */
    private fun printable(text: String): List<Int> = text.codePoints().toArray().filter { scalar ->
        val type = Character.getType(scalar)
        type != Character.CONTROL.toInt() && type != Character.FORMAT.toInt()
    }

    private fun join(scalars: List<Int>): String = StringBuilder().apply { scalars.forEach(::appendCodePoint) }.toString()
}

/** Why a request ended without a signature. */
enum class PhoneSignerFailureCode(val wire: String) {
    /** The owner refused the request on the phone. */
    Declined("declined"),

    /** The owner or the computer cancelled a request that was already approved. */
    Cancelled("cancelled"),

    /** The phone is in the middle of another card operation. */
    Busy("busy"),

    /** The phone has no card identity selected, or its reader holds no card. */
    NoCard("noCard"),

    /** The presented card is not the one the request names. No PIN was sent. */
    CardChanged("cardChanged"),
    WrongPin("wrongPIN"),
    PinBlocked("pinBlocked"),

    /** The card answered with an error other than the PIN ones. */
    CardError("cardError"),

    /** The card moved away from the phone (NFC) or the reader stopped answering. Never retried automatically. */
    ConnectionLost("connectionLost"),

    /** The request breaks the contract (digest form, batch bounds, unknown certificate). */
    InvalidRequest("invalidRequest"),

    /** The phone speaks an older protocol. */
    Unsupported("unsupported"),

    /** Pairing only: the code typed on the phone is not the one the computer shows. */
    WrongCode("wrongCode");

    companion object {
        fun of(wire: String?): PhoneSignerFailureCode? = entries.firstOrNull { it.wire == wire }
    }
}

/**
 * [attemptsLeft]: remaining PIN attempts reported by the card (`63Cx`) with [PhoneSignerFailureCode.WrongPin];
 * remaining tries of the connection code with [PhoneSignerFailureCode.WrongCode].
 */
class PhoneSignerFailure(val code: PhoneSignerFailureCode, val attemptsLeft: Int? = null) : Exception(code.wire) {
    companion object {
        /** The taxonomy the local card flows raise, as the computer is told about it. */
        fun of(error: Throwable): PhoneSignerFailure = when (error) {
            is PhoneSignerFailure -> error
            is CancellationException, is CardError.Cancelled -> PhoneSignerFailure(PhoneSignerFailureCode.Cancelled)
            is CardError.WrongPin -> PhoneSignerFailure(PhoneSignerFailureCode.WrongPin, error.remaining)
            is CardError.PinBlocked -> PhoneSignerFailure(PhoneSignerFailureCode.PinBlocked)
            is CardError.CardChanged -> PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
            is CardError.NoReader, is CardError.NoCard -> PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
            is CardError.CardNotResponding -> PhoneSignerFailure(PhoneSignerFailureCode.ConnectionLost)
            else -> PhoneSignerFailure(PhoneSignerFailureCode.CardError)
        }
    }
}

/** Where the phone is with an approved request; the computer mirrors it as one status line. */
enum class PhoneSignerStage(val wire: String) {
    /** The request is on the phone's screen, waiting for the owner. */
    WaitingForApproval("waitingForApproval"),

    /** Approved and the PIN is known; the phone now asks for the card. */
    WaitingForCard("waitingForCard"),

    /** The card is answering. */
    Signing("signing");

    companion object {
        fun of(wire: String?): PhoneSignerStage? = entries.firstOrNull { it.wire == wire }
    }
}

class PhoneSignerSignRequest(
    /** Unique per signature; the answer carries it back. */
    val id: String,
    /** Requests of one user action share a batch: one approval and one PIN entry, one card presentation each. */
    val batch: String,
    /** Position of this request in [documents]. */
    val index: Int,
    documents: List<String>,
    origin: String?,
    certificateSHA256: String,
    /** DigestInfo identifying the algorithm and exact digest. Only the forms [PhoneSignerDigestPolicy] accepts. */
    val digestInfo: ByteArray,
) {
    /** Display names of every document of the batch, identical in each of its requests. */
    val documents: List<String> = documents.take(PhoneSigner.MAX_DOCUMENTS).map(PhoneSigner::documentName)

    /** Web origin when a portal asked through the browser bridge; null for the owner's own documents. */
    val origin: String? = origin?.let(PhoneSigner::displayName)

    /** Lowercase hex SHA-256 of the certificate the computer built the signature for. */
    val certificateSHA256: String = certificateSHA256.lowercase(Locale.ROOT)

    /** The MPass login: one document with SHA-1, for exactly that site. The only SHA-1 a SafeNet token in the phone signs. */
    val isMPassLogin: Boolean
        get() = origin == "https://mpass.gov.md" && documents.size == 1 &&
            PhoneSignerDigestPolicy.algorithm(digestInfo) == XadesDigest.SHA1

    /** Structural rules every phone enforces before showing anything. */
    val isWellFormed: Boolean
        get() = id.isNotEmpty() && id.toByteArray().size <= 64 && batch.isNotEmpty() && batch.toByteArray().size <= 64 &&
            documents.isNotEmpty() && documents.size <= PhoneSigner.MAX_DOCUMENTS && index in documents.indices &&
            documents.all { it.isNotEmpty() && PhoneSigner.scalarCount(it) <= PhoneSigner.MAX_DOCUMENT_NAME_LENGTH } &&
            (origin?.let(PhoneSigner::scalarCount) ?: 0) <= PhoneSigner.MAX_NAME_LENGTH &&
            certificateSHA256.length == 64 && certificateSHA256.all { it in '0'..'9' || it in 'a'..'f' } &&
            (PhoneSignerDigestPolicy.algorithm(digestInfo) != null ||
                (origin == null && PhoneSignerDigestPolicy.ceiDigest(digestInfo) != null))
}

class PhoneSignerMessageException(message: String) : Exception(message)

/** One JSON object per record (UTF-8). Every port reads the fields its `type` needs and ignores the rest. */
sealed class PhoneSignerMessage {
    /** Computer → phone, first message of every session. Proves the computer's key and names it. */
    class Hello(val name: String, val version: Int, val ceiSigning: Int? = null) : PhoneSignerMessage()

    /**
     * Phone → computer: the public certificate this phone signs with, or null when none is chosen. [token] is the
     * USB token that holds it; null is an identity card, or a phone too old to say.
     */
    class Identity(val certificate: ByteArray?, val name: String, val supportsPreview: Boolean = false,
                   token: TokenFamily? = null, val supportsHUB: Boolean = false) : PhoneSignerMessage() {
        val token: TokenFamily? = token.takeIf { certificate != null }
    }

    /** Separate from signing, with its own explicit approval for the selected certificate. */
    class HubLogin(val id: String) : PhoneSignerMessage()
    class HubRedirect(val id: String, val destination: String) : PhoneSignerMessage()
    class PreviewRequest(val id: String, val certificateSHA256: String) : PhoneSignerMessage()
    class PreviewChunk(val id: String, val certificateSHA256: String, val offset: Int, val total: Int,
                       val chunk: ByteArray) : PhoneSignerMessage()

    /** Computer → phone, pairing only: the computer now shows the connection code; ask the owner for it. */
    class Pair(val name: String) : PhoneSignerMessage()

    /** Phone → computer, pairing only: the code the owner typed. */
    class PairingCode(val code: String) : PhoneSignerMessage()

    /**
     * Pairing only. Computer → phone with [nonce]: the code was right, and the nonce proves the computer fixed
     * it before the phone answered. Phone → computer without: the phone stored the computer.
     */
    class Paired(val nonce: ByteArray?) : PhoneSignerMessage()
    class Sign(val request: PhoneSignerSignRequest) : PhoneSignerMessage()
    class Progress(val id: String, val stage: PhoneSignerStage) : PhoneSignerMessage()
    class Signature(val id: String, val signature: ByteArray, val certificate: ByteArray) : PhoneSignerMessage()
    class Failure(val id: String, val failure: PhoneSignerFailure) : PhoneSignerMessage()

    /** Computer → phone: stop the named request (the owner cancelled on the computer). */
    class Cancel(val id: String) : PhoneSignerMessage()

    /** Keys in alphabetical order and strings as raw UTF-8, as the Swift reference writes them. */
    fun encode(): ByteArray {
        val fields = sortedMapOf<String, String>()
        fun text(key: String, value: String) { fields[key] = MiniJson.quote(value) }
        fun bytes(key: String, value: ByteArray) = text(key, Base64.getEncoder().encodeToString(value))
        when (this) {
            is Hello -> {
                text("type", "hello"); text("name", PhoneSigner.deviceName(name)); fields["version"] = version.toString()
                ceiSigning?.let { fields["ceiSigning"] = it.toString() }
            }
            is Identity -> {
                text("type", "identity"); text("name", PhoneSigner.deviceName(name))
                certificate?.let { bytes("certificate", it) }
                if (supportsPreview) fields["supportsPreview"] = "true"
                if (supportsHUB) fields["supportsHUB"] = "true"
                token?.let { text("token", it.id) }
            }
            is HubLogin -> { text("type", "hubLogin"); text("id", id) }
            is HubRedirect -> {
                require(destination.length <= 8192 && RomanianHub.destination(destination))
                text("type", "hubRedirect"); text("id", id); text("destination", destination)
            }
            is PreviewRequest -> {
                text("type", "previewRequest"); text("id", id); text("certificateSHA256", certificateSHA256)
            }
            is PreviewChunk -> {
                text("type", "previewChunk"); text("id", id); text("certificateSHA256", certificateSHA256)
                fields["offset"] = offset.toString()
                fields["total"] = total.toString()
                bytes("chunk", chunk)
            }
            is Pair -> { text("type", "pair"); text("name", PhoneSigner.deviceName(name)) }
            is PairingCode -> { text("type", "pairCode"); text("code", code) }
            is Paired -> { text("type", "paired"); nonce?.let { bytes("nonce", it) } }
            is Sign -> {
                text("type", "sign"); text("id", request.id); text("batch", request.batch)
                fields["index"] = request.index.toString()
                fields["documents"] = request.documents.joinToString(",", "[", "]", transform = MiniJson::quote)
                request.origin?.let { text("origin", it) }
                text("certificateSHA256", request.certificateSHA256)
                bytes("digestInfo", request.digestInfo)
            }
            is Progress -> { text("type", "progress"); text("id", id); text("stage", stage.wire) }
            is Signature -> { text("type", "signature"); text("id", id); bytes("signature", signature); bytes("certificate", certificate) }
            is Failure -> {
                text("type", "failure"); text("id", id); text("code", failure.code.wire)
                failure.attemptsLeft?.let { fields["attemptsLeft"] = it.toString() }
            }
            is Cancel -> { text("type", "cancel"); text("id", id) }
        }
        val json = fields.entries.joinToString(",", "{", "}") { (key, value) -> MiniJson.quote(key) + ":" + value }
        return json.toByteArray(Charsets.UTF_8).also {
            if (it.size > PhoneSigner.MAX_MESSAGE_BYTES) throw PhoneSignerMessageException("Message too large")
        }
    }

    companion object {
        private val TEXT_FIELDS = listOf("type", "name", "certificate", "id", "batch", "origin", "certificateSHA256",
            "digestInfo", "stage", "signature", "code", "nonce", "chunk", "token")
        private val NUMBER_FIELDS = listOf("version", "ceiSigning", "index", "attemptsLeft", "offset", "total")

        fun decode(data: ByteArray): PhoneSignerMessage {
            if (data.size > PhoneSigner.MAX_MESSAGE_BYTES) throw PhoneSignerMessageException("Message too large")
            val wire = try {
                val text = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(data)).toString()
                MiniJson.parse(text) as? Map<*, *>
            } catch (_: Exception) {
                null
            } catch (_: StackOverflowError) {
                null
            } ?: throw malformed()

            // A known field of the wrong kind refuses the whole message, whatever its type needs.
            val texts = TEXT_FIELDS.associateWith { key ->
                when (val value = wire[key]) {
                    null -> null
                    is String -> value.takeIf(::isWellFormedText) ?: throw malformed()
                    else -> throw malformed()
                }
            }
            val numbers = NUMBER_FIELDS.associateWith { key ->
                when (val value = wire[key]) {
                    null -> null
                    is Long -> value.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }?.toInt() ?: throw malformed()
                    is Double -> value.toInt().takeIf { it.toDouble() == value } ?: throw malformed()
                    else -> throw malformed()
                }
            }
            val supportsPreview = when (val value = wire["supportsPreview"]) {
                null -> false
                is Boolean -> value
                else -> throw malformed()
            }
            val documents = when (val value = wire["documents"]) {
                null -> null
                is List<*> -> value.map { (it as? String)?.takeIf(::isWellFormedText) ?: throw malformed() }
                else -> throw malformed()
            }

            fun bytes(key: String): ByteArray = decodeBase64(texts[key]) ?: throw malformed()
            fun text(key: String): String = texts[key]
                ?.takeIf { it.isNotEmpty() && PhoneSigner.scalarCount(it) <= PhoneSigner.MAX_NAME_LENGTH } ?: throw malformed()

            return when (texts["type"]) {
                "hello" -> Hello(text("name"), numbers["version"] ?: throw malformed(), numbers["ceiSigning"])
                "identity" -> Identity(texts["certificate"]?.let { bytes("certificate") }, text("name"), supportsPreview,
                    // A family this version does not know reads like none: the certificate still signs.
                    TokenFamily.entries.firstOrNull { it.id == texts["token"] }, wire["supportsHUB"] == true)
                "hubLogin", "hubRedirect" -> {
                    val id = text("id")
                    if (runCatching { java.util.UUID.fromString(id).toString() }.getOrNull() != id.lowercase()) throw malformed()
                    if (texts["type"] == "hubLogin") HubLogin(id)
                    else {
                        val url = wire["destination"] as? String ?: throw malformed()
                        if (url.length > 8192 || !RomanianHub.destination(url)) throw malformed()
                        HubRedirect(id, url)
                    }
                }
                "previewRequest", "previewChunk" -> {
                    val id = text("id")
                    val hash = text("certificateSHA256")
                    if (id.toByteArray().size > 64 || hash.length != 64 || hash.any { it !in '0'..'9' && it !in 'a'..'f' }) {
                        throw malformed()
                    }
                    if (texts["type"] == "previewRequest") PreviewRequest(id, hash)
                    else {
                        val offset = numbers["offset"] ?: throw malformed()
                        val total = numbers["total"] ?: throw malformed()
                        val chunk = bytes("chunk")
                        if (total !in 1..PhoneSigner.MAX_PREVIEW_BYTES || offset !in 0 until total ||
                            chunk.size != minOf(PhoneSigner.PREVIEW_CHUNK_BYTES, total - offset)) throw malformed()
                        PreviewChunk(id, hash, offset, total, chunk)
                    }
                }
                "pair" -> Pair(text("name"))
                "pairCode" -> PairingCode(texts["code"]
                    ?.takeIf { it.length == PhoneSigner.PAIRING_CODE_LENGTH && it.all { digit -> digit in '0'..'9' } }
                    ?: throw malformed())
                "paired" -> Paired(texts["nonce"]?.let { bytes("nonce").takeIf { nonce -> nonce.size == 16 } ?: throw malformed() })
                "sign" -> {
                    val request = PhoneSignerSignRequest(text("id"), text("batch"), numbers["index"] ?: throw malformed(),
                        documents ?: throw malformed(), texts["origin"], texts["certificateSHA256"] ?: throw malformed(),
                        bytes("digestInfo"))
                    // Clipping must not turn an oversized request into an acceptable one.
                    if (request.documents != documents || request.origin != texts["origin"]) throw malformed()
                    Sign(request)
                }
                "progress" -> Progress(text("id"), PhoneSignerStage.of(texts["stage"]) ?: throw malformed())
                "signature" -> Signature(text("id"), bytes("signature"), bytes("certificate"))
                // An unknown code from a newer peer still ends the request; it reads as a card error.
                "failure" -> Failure(text("id"), PhoneSignerFailure(
                    PhoneSignerFailureCode.of(texts["code"]) ?: PhoneSignerFailureCode.CardError, numbers["attemptsLeft"]))
                "cancel" -> Cancel(text("id"))
                else -> throw malformed()
            }
        }

        private fun malformed() = PhoneSignerMessageException("Malformed message")

        /** No unpaired surrogates: such text has no UTF-8 form and the Swift reference refuses it. */
        private fun isWellFormedText(text: String): Boolean {
            var index = 0
            while (index < text.length) {
                val unit = text[index]
                if (unit.isHighSurrogate()) {
                    if (index + 1 >= text.length || !text[index + 1].isLowSurrogate()) return false
                    index++
                } else if (unit.isLowSurrogate()) return false
                index++
            }
            return true
        }

        /** Standard alphabet with padding, nothing else: what every port writes. */
        private fun decodeBase64(text: String?): ByteArray? {
            if (text == null || text.length % 4 != 0) return null
            return try { Base64.getDecoder().decode(text) } catch (_: IllegalArgumentException) { null }
        }
    }
}

/**
 * Complete DigestInfo envelopes on the paired link. RSA tokens and CEI have separate allow-lists.
 */
object PhoneSignerDigestPolicy {
    private val SHA256_PREFIX = byteArrayOf(0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86.toByte(), 0x48, 0x01, 0x65, 0x03,
        0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20)
    private val SHA1_PREFIX = byteArrayOf(0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14)

    fun algorithm(digestInfo: ByteArray): XadesDigest? = when {
        digestInfo.size == SHA256_PREFIX.size + 32 && digestInfo.startsWith(SHA256_PREFIX) -> XadesDigest.SHA256
        digestInfo.size == SHA1_PREFIX.size + 20 && digestInfo.startsWith(SHA1_PREFIX) -> XadesDigest.SHA1
        else -> null
    }

    // Keep the RSA allow-list separate. The CEI signs only the 48-byte payload.
    private val SHA384_PREFIX = byteArrayOf(0x30, 0x41, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86.toByte(), 0x48, 0x01, 0x65, 0x03,
        0x04, 0x02, 0x02, 0x05, 0x00, 0x04, 0x30)

    fun ceiDigest(info: ByteArray): ByteArray? =
        if (info.size == SHA384_PREFIX.size + 48 && info.startsWith(SHA384_PREFIX))
            info.copyOfRange(SHA384_PREFIX.size, info.size) else null

    fun verify(signature: ByteArray, digestInfo: ByteArray, certificateDer: ByteArray): Boolean {
        ceiDigest(digestInfo)?.let { return md.moldsign.core.CeiSignature.verify(signature, it, certificateDer) }
        if (algorithm(digestInfo) == null) return false
        return try {
            val certificate = CertificateFactory.getInstance("X.509").generateCertificate(certificateDer.inputStream())
            // The card signs the DigestInfo as it is given; NONEwithRSA pads the same bytes.
            Signature.getInstance("NONEwithRSA").run {
                initVerify(certificate.publicKey)
                update(digestInfo)
                verify(signature)
            }
        } catch (_: Exception) {
            false
        }
    }

    /** Lowercase hex SHA-256, the form `certificateSHA256` has on the wire. */
    fun certificateHash(certificateDer: ByteArray): String =
        Sha.sha256(certificateDer).joinToString("") { "%02x".format(it.toInt() and 0xFF) }

    private fun ByteArray.startsWith(prefix: ByteArray): Boolean = prefix.indices.all { this[it] == prefix[it] }
}
