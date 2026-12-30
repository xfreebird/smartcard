package md.moldsign.app.testing

import android.net.Uri
import android.os.Looper
import kotlinx.coroutines.flow.MutableStateFlow
import md.moldsign.app.application.DocumentAccess
import md.moldsign.app.application.ReaderGateway
import md.moldsign.app.application.PickedDocument
import md.moldsign.core.*
import org.robolectric.Shadows.shadowOf
import java.util.Calendar
import java.util.TimeZone

/** A public-looking but fictional certificate summary (no DER: never valid for the bridge). */
fun testCertificate(name: String = "TEST HOLDER", sha1: String = "0123456789ABCDEF0123456789ABCDEF01234567", der: ByteArray? = null) =
    CertificateSummary(
        commonName = name, subjectDn = "CN=$name,C=MD", issuerDn = "CN=Test CA,C=MD", issuerCommonName = "Test CA",
        notBefore = date(2024), notAfter = date(2030), serialHex = sha1.take(16), sha1Hex = sha1,
        surname = name.substringBefore(' '), givenNames = name.substringAfter(' ', ""), der = der,
    )

private fun date(year: Int) = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { set(year, 0, 15, 0, 0, 0) }.time

/** USB readers without hardware: the test sets the slots it wants the wallet to see. */
class FakeReaderGateway(initial: List<ReaderSlot> = listOf(ReaderSlot("usb-1", "Test reader", ReaderSlot.State.Card, 1))) : ReaderGateway {
    override val readers = MutableStateFlow(initial)
    override val state = MutableStateFlow<ReaderState>(ReaderState.CardPresent("Test reader"))
    override val transportProvider = TransportProvider { throw CardError.NoReader() }
    val permissionRequests = mutableListOf<String?>()
    var started = false
    var rescans = 0
    override fun start() { started = true }
    override fun stop() { started = false }
    override fun rescan() { rescans++ }
    override fun requestPermission(readerId: String?) { permissionRequests += readerId }
}

/** Signs with fixed bytes and never asks for a PIN unless [askConsent] is set. */
class FakeSigningService(var certificate: CertificateSummary = testCertificate()) : SigningService {
    companion object {
        /** Consent checks compare selected and live DER before asking for a PIN. */
        private val signingCertificate by lazy { TestEidCard("TEST HOLDER").certificate }
        fun withSigningCertificate() = FakeSigningService(CertificateSummary.parse(signingCertificate.copyOf()))
    }

    override val readerState = MutableStateFlow<ReaderState>(ReaderState.CardPresent("Test reader"))
    override val progress = MutableStateFlow(SigningStep.Idle)
    var failure: Throwable? = null
    var askConsent = false
    var verification: List<ValidationReport> = listOf(ValidationReport("TEST HOLDER", null, null, "PAdES-B-T", true, true, true))
    val signed = mutableListOf<String>()
    var certificateReads = 0
    /** The reason of every PDF signature asked for, and the stamp that came with it. */
    val reasons = mutableListOf<PdfSignatureReason>()
    val stamps = mutableListOf<PdfStampPlacement?>()
    /** What the device in the reader answers to a probe; null: no device. */
    var deviceReport: String? = null
    val probedReaders = mutableListOf<String?>()

    /** Readers whose device is no card the app knows (a USB token it does not support). */
    var unreadable = emptySet<String>()

    override fun certificate(reader: String?): CertificateSummary {
        certificateReads++
        if (reader in unreadable) throw CardError.Protocol("unknown device")
        return certificate
    }

    private fun sign(name: String, consent: Consent, requester: String?, format: String): SignResult {
        failure?.let { throw it }
        if (askConsent) {
            val answer = consent.obtain(ConsentRequest(requester, listOf(name), format, certificate))
            if (answer !is ConsentResult.Pin) throw CardError.Cancelled()
            answer.pin.fill('\u0000')
        }
        progress.value = SigningStep.Done
        signed += name
        return SignResult("%PDF-1.7\nsigned\n%%EOF\n".toByteArray(), certificate, format)
    }

    override fun signPdf(input: Document, consent: Consent, requester: String?, reader: String?, expectedCertificateSha1: String?) =
        sign(input.name, consent, requester, "PAdES-T")
    override fun signPdfVisible(input: Document, consent: Consent, placement: PdfStampPlacement, requester: String?, reader: String?, expectedCertificateSha1: String?) =
        sign(input.name, consent, requester, "PAdES-T")
    override fun signPdf(input: Document, consent: Consent, reason: PdfSignatureReason, placement: PdfStampPlacement?,
                         requester: String?, reader: String?, expectedCertificateSha1: String?): SignResult {
        reasons += reason
        stamps += placement
        return super.signPdf(input, consent, reason, placement, requester, reader, expectedCertificateSha1)
    }
    override fun probeDevice(reader: String?): String {
        probedReaders += reader
        return deviceReport ?: throw CardError.NoReader()
    }
    override fun signXades(files: List<Document>, level: XadesLevel, packaging: XadesPackaging, consent: Consent, requester: String?,
                           reader: String?, expectedCertificateSha1: String?, digest: XadesDigest) =
        sign(files.first().name, consent, requester, "XAdES-${level.name}")
    override fun signDigestInfo(digestInfo: ByteArray, documentName: String, consent: Consent, requester: String?, reader: String?,
                                expectedCertificateSha1: String?, mpassLogin: Boolean): RawSignature = throw CardError.NoReader()
    override fun verify(file: Document, detachedDocuments: List<Document>) = verification

    /** Token PIN changes that got past the last step before the PIN is sent. PINs are not kept. */
    val tokenPinChanges = mutableListOf<String>()
    /** What the token answers once the PIN is sent, or an exception instead of an answer. */
    var tokenPinAnswer: () -> TokenPinChangeResult = { TokenPinChangeResult(TokenPinChangeResultKind.CHANGED) }
    /** Thrown before anything is sent, as the core's own checks do. */
    var tokenPinStop: Exception? = null
    var tokenRetries: TokenPinRetries? = null
    /** Runs right after the last step was announced, at the moment the PIN would go out. */
    var onTokenPinSent: () -> Unit = {}

    override fun safeNetPINChangeCapability() = TokenPinChangeCapability(emptyList(), true)
    override fun ePassPINChangeCapability() = TokenPinChangeCapability(emptyList(), true)
    override fun safeNetUserPINStatus(reader: String, expectedCertificate: ByteArray) = tokenRetries ?: throw CardError.NoReader()
    override fun ePassUserPINLimit(reader: String, expectedCertificate: ByteArray) = tokenRetries ?: throw CardError.NoReader()
    override fun changeSafeNetUserPIN(current: String, new: String, confirmation: String, reader: String, expectedCertificate: ByteArray,
        insertion: String, holderConsent: Boolean, progress: (TokenPinChangeStep) -> Unit) = tokenChange("safenet", reader, insertion, progress)
    override fun changeEPassUserPIN(current: String, new: String, confirmation: String, reader: String, expectedCertificate: ByteArray,
        insertion: String, holderConsent: Boolean, progress: (TokenPinChangeStep) -> Unit) = tokenChange("epass", reader, insertion, progress)

    private fun tokenChange(family: String, reader: String, insertion: String, progress: (TokenPinChangeStep) -> Unit): TokenPinChangeOutcome {
        progress(TokenPinChangeStep.CHECKING_CARD)
        progress(TokenPinChangeStep.READING_STATUS)
        tokenPinStop?.let { throw it }
        progress(TokenPinChangeStep.CHANGING)
        onTokenPinSent()
        tokenPinChanges += "$family:$reader:$insertion"
        val result = tokenPinAnswer()
        progress(TokenPinChangeStep.DONE)
        return TokenPinChangeOutcome(result, emptySet())
    }

    /** PIN changes that reached the "card": reader and expected certificate. The PINs themselves are not kept. */
    val pinChanges = mutableListOf<Pair<String?, String?>>()
    var pinChangeFailure: Exception? = null
    override fun changePin(current: CharArray, new: CharArray, selected: WalletCard,
                           progress: (PinChangeStep) -> Unit): CardPinStatus? {
        try {
            CardPinRules.validateChange(current, new)
            pinChanges += selected.readerId to selected.certificate?.sha1Hex
            progress(PinChangeStep.CheckingCurrentPin)
            pinChangeFailure?.let { throw it }
            return CardPinStatus(10, 10, 5, 5)
        } finally {
            current.fill('\u0000')
            new.fill('\u0000')
        }
    }
}

/** Documents held in memory under `test://` URIs. */
class FakeDocumentAccess : DocumentAccess {
    val files = LinkedHashMap<Uri, Pair<String, ByteArray>>()
    val kept = mutableListOf<Uri>()
    val copies = mutableListOf<Pair<Uri, Uri>>()
    val written = mutableMapOf<Uri, ByteArray>()
    var copyResult = true
    /** Outputs outside [files] (e.g. MediaStore results) that the user may delete. */
    val deletable = mutableSetOf<Uri>()

    fun add(name: String, bytes: ByteArray = "%PDF-1.7\n%%EOF\n".toByteArray()): Uri =
        Uri.parse("test://documents/$name").also { files[it] = name to bytes }

    override fun keepAccess(uri: Uri) { kept += uri }
    override suspend fun describe(uri: Uri): PickedDocument {
        val (name, bytes) = files[uri] ?: throw java.io.FileNotFoundException(uri.toString())
        return PickedDocument(uri, name, bytes.size.toLong(), if (name.endsWith(".pdf")) "application/pdf" else "text/plain")
    }
    /** Set while [holdingReads] runs: [readBytes] waits on it. */
    @Volatile private var readGate: java.util.concurrent.CountDownLatch? = null

    /**
     * Runs [block] with every [readBytes] held back, and lets the reads go when it ends, also when it throws: what
     * the screen shows before any file was read can be looked at for certain. Without it a short read on another
     * thread can be over before the caller has even suspended, and its result is then applied at once.
     * A held read gives up after half a minute, so a mistake fails one test and cannot hang the run.
     */
    fun <T> holdingReads(block: () -> T): T {
        val gate = java.util.concurrent.CountDownLatch(1)
        readGate = gate
        try {
            return block()
        } finally {
            readGate = null
            gate.countDown()
        }
    }

    override fun readBytes(uri: Uri): ByteArray {
        readGate?.let { gate -> check(gate.await(30, java.util.concurrent.TimeUnit.SECONDS)) { "document reads were never let go" } }
        return files[uri]?.second ?: throw java.io.FileNotFoundException(uri.toString())
    }
    override fun copyToCache(uri: Uri): Uri? = uri.takeIf { it in files }
    override fun delete(uri: Uri): Boolean = files.remove(uri) != null || deletable.remove(uri)
    override fun copy(source: Uri, target: Uri): Boolean { copies += source to target; return copyResult }
    override fun writeBytes(target: Uri, bytes: ByteArray): Boolean { written[target] = bytes; return true }
}

/**
 * Waits until the card is ready in [AppContainer.status], which the view model reads before signing. That flow is
 * derived from the wallet on a background dispatcher, so the wallet alone being ready says nothing about it yet.
 */
fun awaitReadyCard(container: md.moldsign.app.application.AppContainer) = awaitMain {
    container.status.value.let { !it.busy && it.wallet.selectedCard?.certificate != null }
}

/** Runs main-looper work (viewModelScope) until [condition] holds or [timeoutMs] passes. */
fun awaitMain(timeoutMs: Long = 30_000, condition: () -> Boolean) {
    val end = System.currentTimeMillis() + timeoutMs
    while (!condition()) {
        check(System.currentTimeMillis() < end) { "condition not met within $timeoutMs ms" }
        shadowOf(Looper.getMainLooper()).idle()
        Thread.sleep(10)
    }
}
