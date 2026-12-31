package md.moldsign.core

import java.io.Closeable
import java.net.URLDecoder
import java.net.URI
import java.security.SecureRandom
import java.security.cert.CertificateFactory
import java.util.Base64
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/** A card the browser may sign with: an inserted card whose certificate is already read (the wallet's ready cards). */
class BridgeCard(val readerId: String, val certificate: CertificateSummary) {
    val der: ByteArray get() = certificate.der ?: error("certificate DER not kept")
}

/** What the host (Android: the status light and the activity list) wants to know about bridge signatures. */
interface BridgeObserver {
    fun signStarted(origin: String?) {}

    /** [format] is `PAdES-T`, `XAdES-T`, …; [error] is `null` on success (a cancelled request included as [CardError.Cancelled]). */
    fun signFinished(origin: String?, format: String, error: Throwable?) {}
}

/** A browser request refused before consent, protected PIN lookup, or any signing operation. */
class UnsupportedTokenSignatureInput(val family: TokenFamily, val digest: XadesDigest, val mpass: Boolean) :
    Exception("Unsupported native token signature input")

/**
 * The browser-facing routes of the MoldSign Server replica (docs/04): `GET /certificates` and the async
 * `POST /sign/data` + long-poll `GET /sign/data/PKCS11/<id>/Any` the msign.gov.md portal uses. Port of the Swift
 * `MoldSignServer` routes, sessions and PIN sessions (Bridge/Server.swift).
 *
 * - `POST /sign/data` answers `201 Created` with an ABSOLUTE `Location` and a `sessionId` header and an EMPTY body:
 *   mpass's jQuery code continues only from `.fail`, i.e. when the empty body does not parse as JSON.
 * - The `GET` on the Location is a long-poll: answered only when the session has finished (`200 {"base64File":…}`,
 *   or `400` + `error` header). Never a 303 loop: browsers follow at most 20 redirects and consent + PIN take longer.
 * - Jobs run one at a time in arrival order, so a portal batch keeps its order and the PIN of its first document
 *   (`use_pin_session`) is known when the next one starts. The PIN is kept in memory only, for the same origin
 *   and the same card, [PIN_SESSION_TTL_MS] after its last use.
 * - The user's consent (SEC-02) is [consent]: it shows who asks, the document and the card, and returns the PIN.
 *   A PIN typed into the web page is ignored: the PIN is only ever entered in the app.
 *
 * `/sign/pdf`, `/sign/file` and the verify routes take file paths of the vendor desktop suite; they answer 501 here.
 */
class SigningBridgeRoutes(
    private val service: SigningService,
    private val cards: () -> List<BridgeCard>,
    private val consent: Consent,
    private val observer: BridgeObserver = object : BridgeObserver {},
    private val clock: () -> Long = System::currentTimeMillis,
    private val pollTimeoutMs: Long = POLL_TIMEOUT_MS,
    private val log: (String) -> Unit = {},
    private val previewPdfEnabled: () -> Boolean = { true },
    private val previewPdf: ((Document, CertificateSummary, String?) -> PdfStampDecision)? = null,
    /** Optional foreground, on-demand card session. The host collects PIN before opening RF. */
    private val errorMessage: ((Throwable) -> String)? = null,
    private val withSigningService: ((BridgeCard, ConsentRequest, Consent, (SigningService, Consent) -> SignResult) -> SignResult)? = null,
    /** The MPass login with a native SafeNet user-PIN certificate (owner override of 2026-12-30: on by default). */
    private val safeNetMPassEnabled: () -> Boolean = { true },
) : BridgeRoutes, Closeable {
    private class Outcome(val payload: String, val error: String?)

    private class Session(val createdAt: Long, val origin: String?) {
        val outcome = CompletableFuture<Outcome>()
    }

    private class PinSession(val pin: CharArray, val certificateSha1: String, val origin: String?, var lastUse: Long)

    private data class StampSession(val origin: String?, val certificate: String, val placement: PdfStampPlacement?, val created: Long)
    private val stamps = HashMap<String, StampSession>()
    private fun stamp(id: String, job: SignJob, certificate: CertificateSummary): PdfStampPlacement? {
        val preview = previewPdf ?: return null
        // A USB token approval never grants or extends a portal session, including stamp previews.
        if (certificate.isUsbToken) {
            if (!previewPdfEnabled()) return null
            return when (val decision = preview(Document("document.pdf", job.data), certificate, job.origin)) {
                PdfStampDecision.Cancel -> throw CardError.Cancelled()
                is PdfStampDecision.Proceed -> decision.placement?.copy(documentSHA256 = Sha.sha256(job.data).toHex())
            }
        }
        if (!previewPdfEnabled()) { stamps.remove(job.usePinSession ?: id); return null }
        stamps.entries.removeIf { clock() - it.value.created > 300_000 }
        val key = job.usePinSession ?: id
        // What the person chose is kept as it was given. Each document gets a copy that fits its pages (all pages),
        // or the editor again when it lacks a chosen page.
        val kept = stamps[key]?.takeIf { it.origin == job.origin && it.certificate == certificate.sha1Hex }
        val reused = kept?.placement?.let { StampPdf.reusable(it, job.data) }
        val cached = kept?.takeIf { it.placement == null || reused != null }
        if (cached != null) stamps[key] = cached.copy(created = clock())
        val placement = if (cached != null) reused else when (val decision = preview(Document("document.pdf", job.data), certificate, job.origin)) {
            PdfStampDecision.Cancel -> throw CardError.Cancelled()
            is PdfStampDecision.Proceed -> decision.placement.also { stamps[key] = StampSession(job.origin, certificate.sha1Hex, it, clock()) }
        }
        return placement?.copy(documentSHA256 = Sha.sha256(job.data).toHex())
    }

    private val sessions = ConcurrentHashMap<String, Session>()
    private val pinSessions = HashMap<String, PinSession>()
    private val jobs: ExecutorService = Executors.newSingleThreadExecutor { r -> Thread(r, "bridge-sign").apply { isDaemon = true } }
    private val random = SecureRandom()

    override fun handle(request: BridgeRequest): BridgeResponse {
        val path = request.path.trimEnd('/').ifEmpty { "/" }
        return when {
            request.method == "GET" && path == "/certificates" -> certificates()
            request.method == "POST" && path == "/sign/data" -> startSignData(request)
            request.method == "GET" && path.startsWith("/sign/data/PKCS11/") -> poll(request, path)
            UNSUPPORTED_ROUTES.any { path == it || path.startsWith("$it/") } ->
                BridgeResponse.json(501, """{"error":"file-path routes are not available in the Android app"}""")
            else -> BridgeResponse.json(404, """{"error":"not found"}""")
        }
    }

    override fun close() {
        jobs.shutdownNow()
        sessions.values.forEach { it.outcome.complete(Outcome("""{"error":"bridge stopped"}""", "bridge stopped")) }
        sessions.clear()
        synchronized(pinSessions) {
            pinSessions.values.forEach { it.pin.fill('\u0000') }
            pinSessions.clear()
        }
    }

    // ------------------------------------------------------------------ /certificates

    /**
     * Every ready card (several can be connected), like the vendor's GlobalCertificateProvider. Built with proper
     * JSON escaping: the portal shows "no available signatures" for an empty list OR for a body it cannot parse.
     */
    private fun certificates(): BridgeResponse {
        val models = cards().mapIndexed { index, card ->
            val c = card.certificate
            // A renewal can leave two valid certificates with the same holder and issuer.
            val name = if (c.isUsbToken) {
                val expiry = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.ROOT).format(c.notAfter)
                "${c.commonName} · $expiry · SHA-256 ${Sha.sha256(card.der).toHex().take(16)}…"
            } else c.commonName
            val label = if (c.isUsbToken) name else name + ByteArray(2).also(random::nextBytes).toHex()
            "{" + listOf(
                "certificateId" to MiniJson.quote(c.sha1Hex),
                "label" to MiniJson.quote(label),
                "providerId" to MiniJson.quote("libbit4xpki.so-$index"),
                "policy" to MiniJson.quote("1.2.498.3.32.1.1"),
                "certificateName" to MiniJson.quote("$name (${c.organization ?: "null"}) (1.2.498.3.32.1.1)"),
                "subjectDN" to MiniJson.quote(c.subjectDn),
                "issuerDN" to MiniJson.quote(c.issuerDn),
                "authority" to "false",
                "trusted" to "true",
                "verified" to "0",
                "privateKeyPresent" to "true",
                "certificateBase64" to MiniJson.quote(Base64.getEncoder().encodeToString(card.der)),
            ).joinToString(",") { (k, v) -> "\"$k\":$v" } + "}"
        }
        return BridgeResponse.json(200, """{"certificateModel":[${models.joinToString(",")}]}""")
    }

    // ------------------------------------------------------------------ /sign/data

    /** A desktop client can send the certificate at the top level, in the model, or in both. */
    private fun signingCertificate(body: Map<String, Any?>): ByteArray? {
        fun decode(value: Any?): ByteArray {
            require(value is String && value.isNotBlank())
            return Base64.getDecoder().decode(value.filterNot { it.isWhitespace() })
        }

        val flat = if (body.containsKey("certificateBase64")) decode(body["certificateBase64"]) else null
        val model = body["certificate"]
        val nested = when (model) {
            null, "" -> null
            is Map<*, *> -> {
                // Legacy clients send an empty model or a single empty field for no selection.
                val encoded = model["certificateBase64"]
                if (model.isEmpty() || (flat == null && model.size == 1 && encoded == "")) null else decode(encoded)
            }
            else -> throw IllegalArgumentException()
        }
        require(flat == null || nested == null || flat.contentEquals(nested))
        val der = flat ?: nested
        if (der != null) {
            val certificate = CertificateFactory.getInstance("X.509").generateCertificate(der.inputStream())
            require(certificate.encoded.contentEquals(der))
        }
        // A certificate ID can corroborate the selection, but cannot choose a credential by itself.
        for (fields in listOfNotNull(body, model as? Map<*, *>)) {
            if (!fields.containsKey("certificateId")) continue
            val id = fields["certificateId"]
            require(id is String && der != null && id.equals(Sha.sha1(der).toHex(), ignoreCase = true))
        }
        return der
    }

    @Suppress("UNCHECKED_CAST")
    private fun startSignData(request: BridgeRequest): BridgeResponse {
        val body = try {
            MiniJson.parse(String(request.body, Charsets.UTF_8)) as? Map<String, Any?>
        } catch (e: RuntimeException) {
            null
        } ?: return BridgeResponse.json(400, """{"error":"invalid JSON"}""")
        val raw = (body["data"] as? String)?.let { runCatching { Base64.getMimeDecoder().decode(it) }.getOrNull() }
            ?: return BridgeResponse.json(400, """{"error":"missing data"}""")
        val contentType = (body["contentType"] as? String).orEmpty()
        val signFormat = (body["signFormat"] as? String) ?: "XAdES-T"
        val certificateDer = try {
            signingCertificate(body)
        } catch (_: Exception) {
            return BridgeResponse.json(400, """{"error":"invalid certificate"}""")
        }
        val query = queryItems(request.query)
        // The one request a SafeNet token may answer with SHA-1: exact values, as the MPass page sends them.
        val mpassLogin = request.header("origin") == MPASS_ORIGIN && contentType == "Text" &&
            body["signFormat"] == "XAdES-T" && body["signatureType"] == "Embedded" && body["algorithm"] == "SHA-1" &&
            raw.isNotEmpty() && certificateDer != null && !body.containsKey("pin") &&
            "use_pin_session" !in query && "keep_pin_session" !in query
        val job = SignJob(
            origin = request.header("origin"),
            data = raw,
            pdf = contentType.equals("pdf", ignoreCase = true),
            signFormat = signFormat,
            enveloping = (body["signatureType"] as? String) != "Detached",
            digest = XadesDigest.fromRequested(body["algorithm"] as? String),
            certificateDer = certificateDer,
            usePinSession = query["use_pin_session"],
            mpassLogin = mpassLogin,
        )

        sweep()
        val id = ByteArray(12).also(random::nextBytes).toHex()
        val session = Session(clock(), job.origin)
        sessions[id] = session
        try {
            jobs.execute { session.outcome.complete(run(id, job)) }
        } catch (e: java.util.concurrent.RejectedExecutionException) {
            sessions.remove(id)
            return BridgeResponse.json(500, """{"error":"bridge stopped"}""")
        }
        val host = request.header("host") ?: "localhost.cts.md:${BridgeServer.DEFAULT_TLS_PORT}"
        return BridgeResponse(
            201, ByteArray(0), "text/plain",
            listOf("Location" to "https://$host/sign/data/PKCS11/$id/Any", "sessionId" to id),
        )
    }

    private class SignJob(
        val origin: String?,
        val data: ByteArray,
        val pdf: Boolean,
        val signFormat: String,
        val enveloping: Boolean,
        val digest: XadesDigest,
        val certificateDer: ByteArray?,
        val usePinSession: String?,
        val mpassLogin: Boolean,
    ) {
        val format: String get() = if (pdf) CardSigningService.FORMAT_PADES_T else signFormat
    }

    /** Runs on the single signing thread: select the card, consent + PIN (or reuse), sign, remember the PIN. */
    private fun run(id: String, job: SignJob): Outcome {
        observer.signStarted(job.origin)
        var capturedPin: CharArray? = null
        var reused: CharArray? = null
        try {
            val card = pickCard(job.certificateDer)
            val nativeMPass = job.mpassLogin && card.certificate.isIDPrime && !card.certificate.usesSignaturePin &&
                safeNetMPassEnabled()
            if (card.certificate.isIDPrime && !job.pdf && job.digest != XadesDigest.SHA256 && !nativeMPass)
                throw UnsupportedTokenSignatureInput(TokenFamily.IDPRIME, job.digest, isMpassOrigin(job.origin))
            val placement = if (job.pdf) stamp(id, job, card.certificate) else null
            // Token PINs never enter the portal's reusable eID PIN sessions.
            if (!card.certificate.isUsbToken)
                reused = job.usePinSession?.let { reusablePin(it, job.origin, card.certificate.sha1Hex) }
            val reusable = reused
            val sessionConsent = Consent { request ->
                card.certificate.requireSameCard(request.certificate)
                if (card.certificate.isUsbToken) {
                    val current = pickCard(card.der)
                    if (current.readerId != card.readerId) throw CardError.NoCard()
                    card.certificate.requireSameCard(current.certificate)
                    consent.obtain(request)
                } else if (reusable != null) {
                    ConsentResult.Pin(reusable.copyOf())
                } else {
                    consent.obtain(request).also { if (it is ConsentResult.Pin) capturedPin = it.pin.copyOf() }
                }
            }
            val operation: (SigningService, Consent) -> SignResult = { signer, authorized ->
                if (job.pdf) {
                    if (placement == null) signer.signPdf(Document("document.pdf", job.data), authorized, job.origin, card.readerId, card.certificate.sha1Hex)
                    else signer.signPdfVisible(Document("document.pdf", job.data), authorized, placement, job.origin, card.readerId, card.certificate.sha1Hex)
                } else if (nativeMPass) {
                    signer.signIDPrimeMPass(Document("document.xml", job.data), authorized, job.origin, card.readerId,
                        card.certificate.sha1Hex, safeNetMPassEnabled)
                } else {
                    val level = when (job.signFormat) {
                        "XAdES-BES" -> XadesLevel.BES
                        "XAdES-C" -> XadesLevel.C
                        else -> XadesLevel.T
                    }
                    val packaging = if (job.enveloping) XadesPackaging.Enveloping else XadesPackaging.Detached
                    signer.signXades(listOf(Document("document.xml", job.data)), level, packaging, authorized, job.origin, card.readerId, card.certificate.sha1Hex, job.digest)
                }
            }
            val request = ConsentRequest(job.origin, listOf(if (job.pdf) "document.pdf" else "document.xml"), job.format, card.certificate)
            val result = withSigningService?.invoke(card, request, sessionConsent, operation) ?: operation(service, sessionConsent)
            (capturedPin ?: reused)?.let { rememberPin(id, it, result.certificate.sha1Hex, job.origin) }
            observer.signFinished(job.origin, job.format, null)
            return Outcome("""{"base64File":"${Base64.getEncoder().encodeToString(result.output)}"}""", null)
        } catch (e: Throwable) {
            val message = errorMessage?.invoke(e) ?: describe(e)
            log("sign failed: ${e.javaClass.simpleName}")
            observer.signFinished(job.origin, job.format, e)
            return Outcome("""{"error":${MiniJson.quote(message)}}""", message)
        } finally {
            capturedPin?.fill('\u0000')
            reused?.fill('\u0000')
        }
    }

    private fun pickCard(certificateDer: ByteArray?): BridgeCard {
        val available = cards()
        if (available.isEmpty()) throw CardError.NoCard("No card connected")
        if (certificateDer == null) {
            return available.singleOrNull() ?: throw CardError.Format("Several cards are connected: select a certificate")
        }
        val matches = available.filter { it.der.contentEquals(certificateDer) }
        if (matches.isEmpty()) throw CardError.NoCard("The card of the selected certificate is not connected")
        return matches.singleOrNull() ?: throw CardError.Format("The selected certificate is present in several readers")
    }

    private fun describe(e: Throwable): String = when (e) {
        is CardError.Cancelled -> "user denied the signing request"
        is NotImplementedError -> "this signature format is not supported by the Android app yet"
        else -> e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName
    }

    /** An Origin is an HTTPS authority, never a URL path or a lookalike host. */
    private fun isMpassOrigin(origin: String?): Boolean = runCatching {
        val uri = URI(origin ?: return false)
        uri.scheme.equals("https", ignoreCase = true) && uri.host.equals("mpass.gov.md", ignoreCase = true) &&
            uri.port in listOf(-1, 443) && uri.rawUserInfo == null && uri.rawPath.isNullOrEmpty() &&
            uri.rawQuery == null && uri.rawFragment == null
    }.getOrDefault(false)

    // ------------------------------------------------------------------ long-poll

    private fun poll(request: BridgeRequest, path: String): BridgeResponse {
        val id = path.split('/').filter { it.isNotEmpty() }.getOrNull(3).orEmpty()
        val keepPin = queryItems(request.query)["keep_pin_session"] == "1"
        val session = sessions[id]?.takeIf { it.origin == request.header("origin") }
            ?: return BridgeResponse.json(404, """{"error":"unknown session"}""", listOf("error" to "unknown session"))
        val outcome = try {
            session.outcome.get(pollTimeoutMs, TimeUnit.MILLISECONDS)
        } catch (e: TimeoutException) {
            return BridgeResponse.json(400, """{"error":"timed out"}""", listOf("error" to "timed out"))
        } catch (e: ExecutionException) {
            Outcome("""{"error":"internal error"}""", "internal error")
        }
        sessions.remove(id)
        // vendor PinDistributor: the PIN session ends with the poll unless the batch asked to keep it
        if (!keepPin) forgetPin(id)
        val error = outcome.error ?: return BridgeResponse.json(200, outcome.payload)
        return BridgeResponse.json(400, outcome.payload, listOf("error" to headerSafe(error)))
    }

    /** Header values stay on one line and ASCII. */
    private fun headerSafe(text: String): String =
        text.map { if (it.code in 0x20..0x7E) it else ' ' }.joinToString("")

    /** Sessions nobody polled (the page went away) are dropped, so they cannot pile up. */
    private fun sweep() {
        val limit = clock() - SESSION_MAX_AGE_MS
        sessions.entries.removeIf { it.value.createdAt < limit }
    }

    // ------------------------------------------------------------------ PIN sessions (portal batches)

    /** Drop this card's cached credentials without disturbing pending results or other cards. */
    fun forgetPinSessions(certificateSha1: String) {
        synchronized(pinSessions) {
            pinSessions.entries.removeIf { (_, entry) ->
                entry.certificateSha1.equals(certificateSha1, ignoreCase = true).also { if (it) entry.pin.fill('\u0000') }
            }
        }
    }

    private fun rememberPin(session: String, pin: CharArray, certificateSha1: String, origin: String?) =
        synchronized(pinSessions) {
            pinSessions.put(session, PinSession(pin.copyOf(), certificateSha1, origin, clock()))?.pin?.fill('\u0000')
        }

    /** A copy of the PIN the batch already signed with, or `null` (unknown, other origin, other card, expired). */
    private fun reusablePin(session: String, origin: String?, certificateSha1: String): CharArray? = synchronized(pinSessions) {
        val now = clock()
        pinSessions.entries.removeIf { (_, p) -> (now - p.lastUse >= PIN_SESSION_TTL_MS).also { if (it) p.pin.fill('\u0000') } }
        val entry = pinSessions[session] ?: return null
        if (entry.origin != origin || !entry.certificateSha1.equals(certificateSha1, ignoreCase = true)) return null
        entry.lastUse = now
        entry.pin.copyOf()
    }

    private fun forgetPin(session: String) = synchronized(pinSessions) {
        pinSessions.remove(session)?.pin?.fill('\u0000')
    }

    private fun queryItems(query: String?): Map<String, String> {
        if (query.isNullOrEmpty()) return emptyMap()
        return query.split('&').filter { it.isNotEmpty() }.associate { pair ->
            val eq = pair.indexOf('=')
            val key = if (eq < 0) pair else pair.substring(0, eq)
            val value = if (eq < 0) "" else pair.substring(eq + 1)
            URLDecoder.decode(key, "UTF-8") to URLDecoder.decode(value, "UTF-8")
        }
    }

    companion object {
        private const val MPASS_ORIGIN = "https://mpass.gov.md"
        /** Consent + PIN entry take as long as the user does; the portal polls once. */
        const val POLL_TIMEOUT_MS = 10 * 60_000L
        const val PIN_SESSION_TTL_MS = 300_000L
        private const val SESSION_MAX_AGE_MS = 30 * 60_000L
        private val UNSUPPORTED_ROUTES = listOf("/sign/pdf", "/sign/file", "/verify/pdf")
    }
}
