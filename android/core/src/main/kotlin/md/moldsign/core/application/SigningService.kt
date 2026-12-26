package md.moldsign.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Opens a fresh transport per card operation (CCID: claim + power-on reset). */
fun interface TransportProvider {
    /**
     * Opens a session on [reader] (a `ReaderSlot.id`); `null` = the first reader holding a card.
     * Throws [CardError.NoReader] / [CardError.NoCard].
     */
    fun open(reader: String?): ApduTransport
}

/**
 * App-facing facade (docs/09 §3.4). Synchronous: call it off the main thread.
 * Every card operation goes through one process-wide lock (interleaved SM sessions desync the SSC).
 */
interface SigningService {
    fun encryptionIdentities(reader: String? = null,
        policy: md.moldsign.core.protection.CertificateRecipientPolicy = md.moldsign.core.protection.CertificateRecipientPolicy.ENCRYPTION_CERTIFICATE): List<md.moldsign.core.protection.CardEncryptionIdentity> =
        throw CardError.Format("Card encryption is unavailable")
    fun decryptFile(envelope: ByteArray, identity: md.moldsign.core.protection.CardEncryptionIdentity, pin: CharArray, reader: String? = null): ByteArray =
        throw CardError.Format("Card decryption is unavailable")
    val readerState: StateFlow<ReaderState>
    val progress: StateFlow<SigningStep>

    /** Only when [reader] has a single signing identity. Never choose a container by position. */
    fun certificate(reader: String? = null): CertificateSummary

    /** All eligible signing certificates in one PIN-free reader session. */
    fun certificates(reader: String? = null): List<CertificateSummary> = listOf(certificate(reader))

    /**
     * Tries left on the card's PIN and unblocking code. No PIN is sent and no try is spent.
     * [expectedCertificateSha1]: the card the question is about; another card fails with [CardError.CardChanged].
     */
    fun pinStatus(reader: String? = null, expectedCertificateSha1: String? = null): CardPinStatus =
        throw CardError.Format("PIN status is unavailable")

    /**
     * Changes the holder's PIN on the card ([changePin]): all three PIN objects, vendor order, nothing retried.
     * Failures are [PinChangeError]s that say how far the change got. Both arrays are wiped before returning.
     */
    fun changePin(current: CharArray, new: CharArray, selected: WalletCard,
                  progress: (PinChangeStep) -> Unit = {}): CardPinStatus? =
        throw CardError.Format("PIN change is unavailable")

    /*
     * Signing calls take the card to use: [reader] routes the session (several cards can be connected,
     * docs/09 §3.1b) and `expectedCertificateSha1` is the card the user selected / the PIN belongs to. The card's
     * certificate is read and compared BEFORE the consent / PIN is asked for and before VERIFY; a different
     * card fails with CardError.CardChanged.
     */

    fun signPdf(
        input: Document,
        consent: Consent,
        requester: String? = null,
        reader: String? = null,
        expectedCertificateSha1: String? = null,
    ): SignResult

    fun signPdfVisible(input: Document, consent: Consent, placement: PdfStampPlacement,
        requester: String? = null, reader: String? = null, expectedCertificateSha1: String? = null): SignResult =
        throw CardError.Format("Visible signatures are not supported by this signer")

    /**
     * [signPdf] or, with a [placement], [signPdfVisible], with the [reason] written to the signature and shown on
     * the stamp; a stamp that names its own reason overrides it. A service that knows no reasons writes the standard one.
     */
    fun signPdf(input: Document, consent: Consent, reason: PdfSignatureReason, placement: PdfStampPlacement? = null,
        requester: String? = null, reader: String? = null, expectedCertificateSha1: String? = null): SignResult =
        if (placement == null) signPdf(input, consent, requester, reader, expectedCertificateSha1)
        else signPdfVisible(input, consent, placement, requester, reader, expectedCertificateSha1)

    fun signXades(
        files: List<Document>,
        level: XadesLevel,
        packaging: XadesPackaging,
        consent: Consent,
        requester: String? = null,
        reader: String? = null,
        expectedCertificateSha1: String? = null,
        digest: XadesDigest = XadesDigest.SHA256,
    ): SignResult

    /**
     * Signs [input] in the format the user picked: PAdES-T → [signPdf]; XAdES-BES/T/C → a detached [signXades] over the
     * file's bytes, PDFs included. PAdES on a non-PDF fails with [CardError.Format] before the card is touched.
     */
    fun sign(
        input: Document,
        format: SignFormat,
        consent: Consent,
        requester: String? = null,
        reader: String? = null,
        expectedCertificateSha1: String? = null,
        placement: PdfStampPlacement? = null,
    ): SignResult = when (val level = format.xadesLevel) {
        null -> {
            if (!input.isPdf()) throw CardError.Format("A PDF signature needs a PDF: ${input.name}")
            if (placement == null) signPdf(input, consent, requester, reader, expectedCertificateSha1)
            else signPdfVisible(input, consent, placement, requester, reader, expectedCertificateSha1)
        }
        else -> signXades(listOf(input), level, XadesPackaging.Detached, consent, requester, reader, expectedCertificateSha1)
    }

    /** Raw card signature over a DigestInfo (bridge `/sign/data` building block, CLI `sign-hex`). */
    fun signDigestInfo(
        digestInfo: ByteArray,
        documentName: String,
        consent: Consent,
        requester: String? = null,
        reader: String? = null,
        expectedCertificateSha1: String? = null,
    ): RawSignature

    fun verify(file: Document, detachedDocuments: List<Document> = emptyList()): List<ValidationReport>

    /**
     * The read-only report about the device in [reader] (spec/diagnostics.md §2), serialized with every other
     * card call. No authentication and no PIN: only what [DeviceProbe.allows] knows is sent.
     */
    fun probeDevice(reader: String? = null): String = throw CardError.NoReader()
}

class CardSigningService(
    private val transports: TransportProvider,
    override val readerState: StateFlow<ReaderState>,
    private val pades: PadesSigner = PadesCmsSigner(MdTrustServices()),
    private val xades: XadesSigner = XadesDocumentSigner(MdTrustServices()),
    private val validator: Validator = OfflineValidator(),
    /** Issuer chain (MDQSign CA, mdtrustca) as DER: [ChainCerts.chain]. */
    private val chainDer: List<ByteArray> = emptyList(),
    private val log: (String) -> Unit = {},
    private val onCardSignature: () -> Unit = {},
    private val onProgress: (SigningStep) -> Unit = {},
    /**
     * Enable the supported USB token profiles on this reader service. Always false for NFC.
     */
    private val experimentalTokens: () -> Boolean = { false },
) : SigningService {
    /** Test fixtures inject a synthetic issuer in this module. App sessions use the bundled trust anchors. */
    internal var openEPass2003: (ApduTransport) -> EPass2003Card = { EPass2003Card(it) }

    internal var openIDPrime: (ApduTransport) -> IDPrimeCard = { IDPrimeCard(it) }

    private val progressFlow = MutableStateFlow(SigningStep.Idle)
    override val progress: StateFlow<SigningStep> = progressFlow.asStateFlow()

    override fun encryptionIdentities(reader: String?, policy: md.moldsign.core.protection.CertificateRecipientPolicy) = withCard(reader) { md.moldsign.core.protection.CardFileProtection.identities(it,policy) }
    override fun decryptFile(envelope: ByteArray, identity: md.moldsign.core.protection.CardEncryptionIdentity, pin: CharArray, reader: String?) =
        withCard(reader) { md.moldsign.core.protection.CardFileProtection.decrypt(it,envelope,identity,pin) }

    override fun probeDevice(reader: String?): String = CARD_LOCK.withLock {
        transports.open(reader).use { transport ->
            "reader " + DiagnosticLog.readerCode(transport.readerName) + "\n" + DeviceProbe.run(transport)
        }
    }

    override fun certificate(reader: String?): CertificateSummary =
        certificates(reader).singleOrNull() ?: throw CardError.Protocol("Select a USB token certificate")

    override fun certificates(reader: String?): List<CertificateSummary> =
        withCard(reader, token = { token, _ ->
            token.certificates.map(token::summary)
        }) { card -> listOf(CertificateSummary.parse(readEIDCertificate(card))) }

    private fun readEIDCertificate(card: CosmoXCard): ByteArray {
        card.selectMF()
        card.selectGenericADF()
        step(SigningStep.ReadingCertificate)
        return card.readCertificate()
    }

    override fun signPdf(
        input: Document,
        consent: Consent,
        requester: String?,
        reader: String?,
        expectedCertificateSha1: String?,
    ): SignResult = signPdfInternal(input, consent, requester, reader, expectedCertificateSha1, null)

    override fun signPdfVisible(input: Document, consent: Consent, placement: PdfStampPlacement,
        requester: String?, reader: String?, expectedCertificateSha1: String?): SignResult =
        signPdfInternal(input, consent, requester, reader, expectedCertificateSha1, placement)

    override fun signPdf(input: Document, consent: Consent, reason: PdfSignatureReason, placement: PdfStampPlacement?,
        requester: String?, reader: String?, expectedCertificateSha1: String?): SignResult =
        signPdfInternal(input, consent, requester, reader, expectedCertificateSha1, placement, reason)

    private fun signPdfInternal(input: Document, consent: Consent, requester: String?, reader: String?,
        expectedCertificateSha1: String?, placement: PdfStampPlacement?, reason: PdfSignatureReason? = null): SignResult = withSigningCard(reader, expectedCertificateSha1) { card ->
        val summary = card.certificate
        val certDer = requireNotNull(summary.der)
        val request = ConsentRequest(requester, listOf(input.name), FORMAT_PADES_T, summary)
        val raw = cardSigner(card, request, consent)
        val signed = if (reason != null) pades.sign(input.bytes, certDer, chainDer, raw, reason, placement)
            else if (placement == null) pades.sign(input.bytes, certDer, chainDer, raw)
            else pades.signVisible(input.bytes, certDer, chainDer, raw, placement)
        step(SigningStep.Done)
        SignResult(signed, summary, FORMAT_PADES_T)
    }

    override fun signXades(
        files: List<Document>,
        level: XadesLevel,
        packaging: XadesPackaging,
        consent: Consent,
        requester: String?,
        reader: String?,
        expectedCertificateSha1: String?,
        digest: XadesDigest,
    ): SignResult = withSigningCard(reader, expectedCertificateSha1) { card ->
        val summary = card.certificate
        val certDer = requireNotNull(summary.der)
        val format = "XAdES-${level.name}"
        val request = ConsentRequest(requester, files.map { it.name }, format, summary)
        val signed = xades.sign(files, level, packaging, certDer, chainDer, cardSigner(card, request, consent), digest)
        step(SigningStep.Done)
        SignResult(signed, summary, format)
    }

    override fun signDigestInfo(
        digestInfo: ByteArray,
        documentName: String,
        consent: Consent,
        requester: String?,
        reader: String?,
        expectedCertificateSha1: String?,
    ): RawSignature = withSigningCard(reader, expectedCertificateSha1) { card ->
        val certDer = requireNotNull(card.certificate.der)
        val request = ConsentRequest(requester, listOf(documentName), "PKCS#1", card.certificate)
        val sig = cardSigner(card, request, consent).sign(digestInfo)
        step(SigningStep.Done)
        RawSignature(sig, certDer)
    }

    override fun pinStatus(reader: String?, expectedCertificateSha1: String?): CardPinStatus = withCard(reader, localReaderOnly = true) { card ->
        if (expectedCertificateSha1 != null) CosmoXCard.checkIdentity(readEIDCertificate(card), expectedCertificateSha1)
        card.readPinStatus()
    }

    override fun changePin(current: CharArray, new: CharArray, selected: WalletCard,
                           progress: (PinChangeStep) -> Unit): CardPinStatus? = try {
        // Checked before a reader is opened: a PIN the card cannot take is never sent.
        CardPinRules.validateChange(current, new)
        val certificate = selected.certificate ?: throw CardError.NoCard()
        if (certificate.isUsbToken) throw CardError.NoCard()
        val expected = certificate.der?.copyOf() ?: throw CardError.NoCard()
        if (!selected.isReady || selected.readerId.isBlank() || selected.generation <= 0 || expected.isEmpty()) throw CardError.NoCard()
        withCard(selected.readerId, localReaderOnly = true, generation = selected.generation) { card ->
            card.changePin(current, new, certificate.sha1Hex, expected, progress)
        }
    } finally {
        current.fill('\u0000')
        new.fill('\u0000')
    }

    override fun verify(file: Document, detachedDocuments: List<Document>): List<ValidationReport> =
        if (file.isPdf()) validator.verifyPdf(file.bytes) else validator.verifyXades(file.bytes, detachedDocuments)

    // ------------------------------------------------------------------ card session

    /** Only signing and certificate discovery opt in to token sessions. */
    private fun <T> withCard(reader: String?, token: ((UsbSigningToken, () -> Unit) -> T)? = null,
                             localReaderOnly: Boolean = false, generation: Long? = null,
                             block: (CosmoXCard) -> T): T = CARD_LOCK.withLock {
        step(SigningStep.Connecting)
        val diagnostics = DiagnosticLog.shared
        val started = System.nanoTime()
        fun elapsed() = DiagnosticValue.int((System.nanoTime() - started) / 1_000_000)
        try {
            val transport = transports.open(reader)
            var closed = false
            fun disconnect() {
                if (closed) return
                closed = true
                transport.close()
            }
            // Preserve the PIN result if disconnect also fails. A failed early close is never repeated.
            java.io.Closeable { disconnect() }.use {
                if (localReaderOnly) {
                    if (transport !is LocalReaderTransport || (reader != null && transport.readerId != reader)) throw CardError.NoReader()
                    if (generation != null && transport.generation != generation) throw CardError.NoCard()
                }
                val atr = transport.answerToReset()
                if (diagnostics.isEnabled) {
                    diagnostics.record("card.session", "reader" to DiagnosticValue.code(DiagnosticLog.readerCode(transport.readerName)),
                        "atr" to DiagnosticValue.hex(atr ?: ByteArray(0)))
                }
                // CryptoMate64 has no command profile, even when experimental signing is off.
                if (TokenRecognizer.isCryptoMate64(atr)) throw UnsupportedTokenException(TokenFamily.CRYPTOMATE64)
                val enabled = experimentalTokens()
                if (EPass2003Card.matches(atr)) {
                    if (!enabled || token == null || !transport.supportsExtendedApdus())
                        throw UnsupportedTokenException(TokenFamily.EPASS2003)
                    step(SigningStep.ReadingCertificate)
                    openEPass2003(transport).use { token(it, ::disconnect) }
                } else if (IDPrimeCard.matches(atr)) {
                    if (!enabled || token == null) throw UnsupportedTokenException(TokenFamily.IDPRIME)
                    step(SigningStep.ReadingCertificate)
                    openIDPrime(transport).use { token(it, ::disconnect) }
                } else {
                    if (enabled) TokenRecognizer.family(atr)?.let { throw UnsupportedTokenException(it) }
                    val card = CosmoXCard(transport, log)
                    step(SigningStep.Authenticating)
                    card.authenticate()
                    block(card)
                }
            }
        } catch (error: Exception) {
            diagnostics.record("card.session.failed", "error" to DiagnosticValue.code(DiagnosticLog.codeFor(error)), "ms" to elapsed())
            throw error
        } finally {
            if (progressFlow.value != SigningStep.Done) step(SigningStep.Idle)
        }.also { diagnostics.record("card.session.done", "ms" to elapsed()) }
    }

    /** All card types supply the same document formats with one authenticated signature. */
    private class SigningCard(val certificate: CertificateSummary, val sign: (ByteArray, CharArray) -> ByteArray)

    private fun <T> withSigningCard(reader: String?, expectedSha1: String?, block: (SigningCard) -> T): T =
        withCard(reader, token = { token, disconnect ->
            if (reader.isNullOrBlank() || expectedSha1.isNullOrBlank()) {
                throw CardError.Protocol("Select the USB token and certificate first")
            }
            // SHA-1 is the existing wallet/bridge routing identifier. The approved DER binds the actual key.
            val der = token.certificates.singleOrNull { Sha.sha1(it).toHex().equals(expectedSha1.trim(), ignoreCase = true) }
                ?: throw CardError.CardChanged(expectedSha1, "")
            val summary = token.summary(der)
            block(SigningCard(summary) { digestInfo, pin ->
                if (!experimentalTokens()) throw UnsupportedTokenException(token.family)
                if (!der.contentEquals(summary.der)) throw CardError.CardChanged(expectedSha1, "")
                val signature = token.sign(digestInfo, der, pin, experimentalTokens)
                // Remove token power before timestamping or any network call, also on exceptional exit.
                disconnect()
                step(SigningStep.Signing)
                signature
            })
        }) { card ->
            val der = readEIDCertificate(card)
            CosmoXCard.checkIdentity(der, expectedSha1)
            block(SigningCard(CertificateSummary.parse(der)) { digestInfo, pin ->
                card.selectGenericADF()
                card.verifyPin(pin)
                step(SigningStep.Signing)
                card.selectMF()
                card.selectGenericADF()
                card.sign(digestInfo)
            })
        }

    /** The PIN is requested lazily, only once the document hash is ready. Never retry a PIN. */
    private fun cardSigner(card: SigningCard, request: ConsentRequest, consent: Consent): RawSigner {
        var invoked = false
        return RawSigner { digestInfo ->
            if (invoked) throw CardError.Protocol("A signing session can sign only once")
            invoked = true
            val input = digestInfo.copyOf()
            if (request.certificate.isUsbToken) {
                val algorithm = PhoneSignerDigestPolicy.algorithm(input)
                if (algorithm == null || request.certificate.isIDPrime && algorithm != XadesDigest.SHA256)
                    throw CardError.Protocol("Unsupported token signature input")
            }
            val pin = when (val answer = consent.obtain(request)) {
                is ConsentResult.Pin -> answer.pin
                ConsentResult.Cancelled -> throw CardError.Cancelled()
            }
            try {
                step(SigningStep.VerifyingPin)
                card.sign(input, pin).also { onCardSignature() }
            } finally {
                pin.fill('\u0000')
            }
        }
    }

    private fun step(s: SigningStep) {
        progressFlow.value = s
        onProgress(s)
    }

    companion object {
        const val FORMAT_PADES_T = "PAdES-T"

        /** Process-wide: UI and bridge requests queue behind it (MAC-11 equivalent). */
        private val CARD_LOCK = ReentrantLock()

        /** Share the same reader lock with optional, PIN-free document reads. */
        fun <T> withReaderSession(transports: TransportProvider, reader: String, block: (ApduTransport) -> T): T =
            CARD_LOCK.withLock {
                transports.open(reader).use { transport ->
                    TokenRecognizer.family(transport.answerToReset())?.let { throw UnsupportedTokenException(it) }
                    block(transport)
                }
            }
    }
}
