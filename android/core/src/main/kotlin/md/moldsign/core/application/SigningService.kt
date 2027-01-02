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

    /**
     * Evidence-gated availability of the native SafeNet md940 user-PIN change on this platform.
     * The owner override ([TokenPinChangeAcceptance.ownerValidating]) opens it for hardware validation.
     */
    fun safeNetPINChangeCapability(): TokenPinChangeCapability {
        val accepted = TokenPinChangeAcceptance.acceptedPlatforms.contains(TokenPinChangeAcceptance.currentPlatform)
        if (TokenPinChangeAcceptance.ownerValidating && accepted) return TokenPinChangeCapability(emptyList(), true)
        return TokenPinChangeCapability(TokenPinChangeEvidenceRegistry.md940UserGateIssues, accepted)
    }

    /** Local proposal check against the md940 user-role envelope, before a reader is opened. */
    fun validateSafeNetPINChange(current: String, new: String, confirmation: String): TokenPinInputIssue? =
        TokenPinChangeContract.validate(current, new, confirmation, TokenPinChangeEvidenceRegistry.md940UserPolicy)

    /** Non-consuming public user-PIN status of the native SafeNet IDPrime md940 profile. No PIN is sent. */
    fun safeNetUserPINStatus(reader: String, expectedCertificate: ByteArray): TokenPinRetries =
        throw CardError.Format("SafeNet PIN status is unavailable")

    /**
     * One authenticated holder change of the SafeNet md940 user PIN, behind the evidence gate. Local reader only.
     * [reader] is the reader's ID and [insertion] the [ReaderState] generation the holder reviewed, as text; a card
     * inserted since then stops the change before anything is sent.
     */
    fun changeSafeNetUserPIN(current: String, new: String, confirmation: String, reader: String,
        expectedCertificate: ByteArray, insertion: String, holderConsent: Boolean,
        progress: (TokenPinChangeStep) -> Unit = {}): TokenPinChangeOutcome =
        throw CardError.Format("SafeNet PIN change is unavailable")

    /** Public configured user-PIN maximum of the native ePass2003 profile. No PIN is sent and no attempt is spent. */
    fun ePassUserPINLimit(reader: String, expectedCertificate: ByteArray): TokenPinRetries =
        throw CardError.Format("ePass2003 PIN status is unavailable")

    /** Evidence-gated availability of the native ePass2003 user-PIN change (COS 40 08 18 and 40 30 18). */
    fun ePassPINChangeCapability(): TokenPinChangeCapability {
        val accepted = TokenPinChangeAcceptance.acceptedPlatforms.contains(TokenPinChangeAcceptance.currentPlatform)
        if (TokenPinChangeAcceptance.ownerValidating && accepted) return TokenPinChangeCapability(emptyList(), true)
        return TokenPinChangeCapability(TokenPinChangeEvidenceRegistry.ePass2003UserGateIssues, accepted)
    }

    /** Local proposal check against the ePass2003 user-role envelope, before a reader is opened. */
    fun validateEPassPINChange(current: String, new: String, confirmation: String): TokenPinInputIssue? =
        TokenPinChangeContract.validate(current, new, confirmation, TokenPinChangeEvidenceRegistry.ePass2003UserPolicy)

    /** One authenticated holder change of the ePass2003 user PIN. The same rules as [changeSafeNetUserPIN]. */
    fun changeEPassUserPIN(current: String, new: String, confirmation: String, reader: String,
        expectedCertificate: ByteArray, insertion: String, holderConsent: Boolean,
        progress: (TokenPinChangeStep) -> Unit = {}): TokenPinChangeOutcome =
        throw CardError.Format("ePass2003 PIN change is unavailable")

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
     * The MPass login with a native SafeNet md940 user-PIN certificate: one enveloping XAdES-T with SHA-1, the only
     * SHA-1 a SafeNet token ever signs. The browser bridge calls it for the exact MPass request and nothing else.
     * [enabled] is asked again after consent, before the PIN is sent.
     */
    fun signIDPrimeMPass(input: Document, consent: Consent, requester: String?, reader: String,
        expectedCertificateSha1: String, enabled: () -> Boolean): SignResult =
        throw UnsupportedTokenSignatureInput(TokenFamily.IDPRIME, XadesDigest.SHA1, mpass = true)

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

    /** Paired document requests only. The browser continues to use the RSA-only signDigestInfo. */
    fun signPairedCei(digestInfo: ByteArray, documentName: String, consent: Consent, computer: String,
                      reader: String?, expectedCertificateSha1: String): RawSignature = throw RomanianCeiError.Unavailable()

    /** Raw card signature over a DigestInfo (bridge `/sign/data` building block, CLI `sign-hex`). */
    fun signDigestInfo(
        digestInfo: ByteArray,
        documentName: String,
        consent: Consent,
        requester: String? = null,
        reader: String? = null,
        expectedCertificateSha1: String? = null,
        /** [PhoneSignerSignRequest.isMPassLogin]: only then a SafeNet user key signs SHA-1. */
        mpassLogin: Boolean = false,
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
    /** Legacy caller setting, retained for source compatibility. Recognition never permits eID fallback. */
    private val experimentalTokens: () -> Boolean = { false },
    /** Supported native USB profiles default on in the API; apps supply their stable opt-out. Always false for NFC. */
    private val nativeTokens: () -> Boolean = { true },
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
        withCard(reader, token = { token, _ -> token.certificates.map(token::summary) }, romanian = { card ->
            // The card says it is a Romanian CEI. Its signing certificate is a file: no PIN, no authentication.
            step(SigningStep.ReadingCertificate)
            listOf(CertificateSummary.eid(card.readSigningCertificate()))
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
        // A Romanian CEI's signature has no timestamp: the timestamp service is the Moldovan authority's, and
        // nothing about such a signature is sent to it. The signing time is this device's clock.
        val format = if (card.romanian) FORMAT_PADES_B else FORMAT_PADES_T
        val request = ConsentRequest(requester, listOf(input.name), format, summary)
        val raw = cardSigner(card, request, consent)
        // The card's key decides the signature: ECDSA over SHA-384 for a Romanian CEI.
        val signed = if (card.romanian) pades.signRomanian(input.bytes, certDer, raw, reason ?: PdfSignatureReason.Standard, placement)
            else if (reason != null) pades.sign(input.bytes, certDer, chainDer, raw, reason, placement)
            else if (placement == null) pades.sign(input.bytes, certDer, chainDer, raw)
            else pades.signVisible(input.bytes, certDer, chainDer, raw, placement)
        step(SigningStep.Done)
        SignResult(signed, summary, format)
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
        // The timestamp service and the references to the issuers' revocation lists are the Moldovan authorities':
        // a Romanian card signs the plain form only, and is asked nothing more once it has said which card it is.
    ): SignResult = withSigningCard(reader, expectedCertificateSha1, romanianCard = level == XadesLevel.BES) { card ->
        val summary = card.certificate
        val certDer = requireNotNull(summary.der)
        val format = "XAdES-${level.name}"
        val request = ConsentRequest(requester, files.map { it.name }, format, summary)
        val signed = if (card.romanian) {
            val signer = cardSigner(card, request, consent)
            // ECDSA over SHA-384, whatever digest the request named; an XML signature carries r and s side by side.
            xades.sign(files, XadesLevel.BES, packaging, certDer, emptyList(), { digest384 -> CeiSignature.raw(signer.sign(digest384)) }, XadesDigest.SHA384)
        } else {
            if (digest == XadesDigest.SHA384) throw CardError.Protocol("Unsupported signature digest")
            xades.sign(files, level, packaging, certDer, chainDer, cardSigner(card, request, consent), digest)
        }
        step(SigningStep.Done)
        SignResult(signed, summary, format)
    }

    override fun signIDPrimeMPass(input: Document, consent: Consent, requester: String?, reader: String,
        expectedCertificateSha1: String, enabled: () -> Boolean): SignResult = withSigningCard(reader, expectedCertificateSha1) { card ->
        val summary = card.certificate
        fun requireAllowed() {
            if (card.romanian || !enabled() || !summary.isIDPrime || summary.usesSignaturePin)
                throw UnsupportedTokenSignatureInput(TokenFamily.IDPRIME, XadesDigest.SHA1, mpass = true)
        }
        requireAllowed()
        val format = "XAdES-${XadesLevel.T.name}"
        val request = ConsentRequest(requester, listOf(input.name), format, summary)
        val signer = cardSigner(card, request, consent, idPrimeMPassSHA1 = true, afterConsent = ::requireAllowed)
        val signed = xades.sign(listOf(input), XadesLevel.T, XadesPackaging.Enveloping,
            requireNotNull(summary.der), chainDer, signer, XadesDigest.SHA1)
        step(SigningStep.Done)
        SignResult(signed, summary, format)
    }

    override fun signPairedCei(digestInfo: ByteArray, documentName: String, consent: Consent, computer: String,
                               reader: String?, expectedCertificateSha1: String): RawSignature {
        val digest = md.moldsign.core.phonesigner.PhoneSignerDigestPolicy.ceiDigest(digestInfo)
            ?: throw RomanianCeiError.Unavailable()
        return withSigningCard(reader, expectedCertificateSha1) { card ->
            if (!card.romanian) throw RomanianCeiError.Unavailable()
            val der = requireNotNull(card.certificate.der)
            val request = ConsentRequest(computer, listOf(documentName), "ECDSA", card.certificate)
            val signature = cardSigner(card, request, consent).sign(digest)
            step(SigningStep.Done)
            RawSignature(signature, der)
        }
    }

    override fun signDigestInfo(
        digestInfo: ByteArray,
        documentName: String,
        consent: Consent,
        requester: String?,
        reader: String?,
        expectedCertificateSha1: String?,
        mpassLogin: Boolean,
    ): RawSignature = withSigningCard(reader, expectedCertificateSha1) { card ->
        // A raw RSA signature is what the portals and a paired computer ask for: not something a CEI makes.
        if (card.romanian) throw RomanianCeiError.Unavailable()
        val certDer = requireNotNull(card.certificate.der)
        val request = ConsentRequest(requester, listOf(documentName), "PKCS#1", card.certificate)
        val sig = cardSigner(card, request, consent, idPrimeMPassSHA1 = mpassLogin).sign(digestInfo)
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

    // ------------------------------------------------------------------ token holder PIN change (TOK-18)

    override fun safeNetUserPINStatus(reader: String, expectedCertificate: ByteArray): TokenPinRetries = CARD_LOCK.withLock {
        openTokenReader(reader, TokenFamily.IDPRIME).use { transport ->
            val card = openIDPrime(transport)
            if (card.certificates.none { it.contentEquals(expectedCertificate) } ||
                card.summary(expectedCertificate).usesSignaturePin)
                throw CardError.CardChanged(Sha.sha1(expectedCertificate).toHex(), "")
            card.userPINStatus()
        }
    }

    override fun changeSafeNetUserPIN(current: String, new: String, confirmation: String, reader: String,
        expectedCertificate: ByteArray, insertion: String, holderConsent: Boolean,
        progress: (TokenPinChangeStep) -> Unit): TokenPinChangeOutcome = CARD_LOCK.withLock {
        validateSafeNetPINChange(current, new, confirmation)?.let { throw TokenPinChangeStop.Input(it) }
        val transport = openTokenReader(reader, TokenFamily.IDPRIME, insertion)
        val card = orClose(transport) { openIDPrime(transport) }
        card.changeUserPIN(current, new, confirmation, transport.readerName, insertion, expectedCertificate,
            holderConsent, enabled = nativeTokens, progress = progress).also(::recordPINChange)
    }

    override fun ePassUserPINLimit(reader: String, expectedCertificate: ByteArray): TokenPinRetries = CARD_LOCK.withLock {
        val transport = openTokenReader(reader, TokenFamily.EPASS2003)
        val card = orClose(transport) { openEPass2003(transport) }
        card.readUserPINLimit(transport.readerName, expectedCertificate, nativeTokens)
    }

    override fun changeEPassUserPIN(current: String, new: String, confirmation: String, reader: String,
        expectedCertificate: ByteArray, insertion: String, holderConsent: Boolean,
        progress: (TokenPinChangeStep) -> Unit): TokenPinChangeOutcome = CARD_LOCK.withLock {
        validateEPassPINChange(current, new, confirmation)?.let { throw TokenPinChangeStop.Input(it) }
        val transport = openTokenReader(reader, TokenFamily.EPASS2003, insertion)
        val card = orClose(transport) { openEPass2003(transport) }
        card.changeUserPIN(current, new, confirmation, transport.readerName, insertion, expectedCertificate,
            holderConsent, enabled = nativeTokens, progress = progress).also(::recordPINChange)
    }

    /**
     * The local reader [reader] (a slot ID, as everywhere in this service) with a [family] token in it. The card's
     * change and limit operations close the transport themselves; a refusal here closes it before any command.
     */
    private fun openTokenReader(reader: String, family: TokenFamily, insertion: String? = null): LocalReaderTransport {
        if (!nativeTokens()) throw UnsupportedTokenException(family)
        val transport = transports.open(reader)
        return orClose(transport) {
            if (transport !is LocalReaderTransport || reader.isBlank() || transport.readerId != reader) throw CardError.NoReader()
            if (insertion != null && transport.generation.toString() != insertion) throw TokenPinChangeStop.CardChanged
            transport
        }
    }

    private inline fun <T> orClose(transport: ApduTransport, block: () -> T): T =
        try { block() } catch (error: Exception) { transport.close(); throw error }

    private fun recordPINChange(outcome: TokenPinChangeOutcome) {
        val diagnostics = DiagnosticLog.shared
        if (diagnostics.isEnabled) {
            diagnostics.record("token.pin.change", "result" to DiagnosticValue.code(outcome.result.kind.id),
                "remaining" to DiagnosticValue.int(outcome.result.remaining ?: -1))
        }
    }

    // ------------------------------------------------------------------ card session

    /**
     * Only signing and certificate discovery opt in to token sessions and to a Romanian CEI ([romanian]). The card
     * says which identity card it is, no setting does: a CEI never reaches the Moldovan mutual authentication, and
     * a Moldovan card that names itself is not asked CEI questions.
     */
    private fun <T> withCard(reader: String?, token: ((UsbSigningToken, () -> Unit) -> T)? = null,
                             localReaderOnly: Boolean = false, generation: Long? = null,
                             romanian: ((RomanianCeiCard) -> T)? = null,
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
                if (EPass2003Card.matches(atr)) {
                    if (!nativeTokens() || token == null || !transport.supportsExtendedApdus())
                        throw UnsupportedTokenException(TokenFamily.EPASS2003)
                    step(SigningStep.ReadingCertificate)
                    openEPass2003(transport).use { token(it, ::disconnect) }
                } else if (IDPrimeCard.matches(atr)) {
                    if (!nativeTokens() || token == null) throw UnsupportedTokenException(TokenFamily.IDPRIME)
                    step(SigningStep.ReadingCertificate)
                    openIDPrime(transport).use { token(it, ::disconnect) }
                } else {
                    TokenRecognizer.requireEid(atr)
                    val cei = when {
                        // The protected channel of one NFC presentation, opened with the card access number.
                        transport is RomanianCeiSession -> RomanianCeiCard.resume(transport)
                        RomanianCEI.isMoldovan(atr) -> null
                        // Read-only questions to a card in a reader: never a PIN, never an authentication.
                        else -> RomanianCeiCard.probe(transport)
                    }
                    if (cei != null) {
                        diagnostics.record("card.profile", "profile" to DiagnosticValue.code("ro-cei"))
                        // PIN change, PIN status and file decryption are the Moldovan card's.
                        val session = romanian ?: throw RomanianCeiError.Unavailable()
                        step(SigningStep.Authenticating)
                        session(cei)
                    } else if (RomanianCEI.isRomanian(atr)) {
                        // It says it is a CEI and its signing certificate cannot be read. Not a Moldovan card either.
                        throw RomanianCeiError.Unavailable()
                    } else {
                        val card = CosmoXCard(transport, log)
                        step(SigningStep.Authenticating)
                        card.authenticate()
                        block(card)
                    }
                }
            }
        } catch (error: Exception) {
            diagnostics.record("card.session.failed", "error" to DiagnosticValue.code(DiagnosticLog.codeFor(error)), "ms" to elapsed())
            throw error
        } finally {
            if (progressFlow.value != SigningStep.Done) step(SigningStep.Idle)
        }.also { diagnostics.record("card.session.done", "ms" to elapsed()) }
    }

    /**
     * All card types supply the same document formats with one authenticated signature. A [romanian] card signs a
     * 48-byte SHA-384 digest with ECDSA and answers with the DER signature; the others sign a DigestInfo with RSA.
     */
    private class SigningCard(val certificate: CertificateSummary, val romanian: Boolean = false, val sign: (ByteArray, CharArray) -> ByteArray)

    /** [romanianCard]: false for what a Romanian CEI does not make; it is then refused before any of its files is read. */
    private fun <T> withSigningCard(reader: String?, expectedSha1: String?, romanianCard: Boolean = true, block: (SigningCard) -> T): T =
        withCard(reader, token = { token, disconnect ->
            if (reader.isNullOrBlank() || expectedSha1.isNullOrBlank()) {
                throw CardError.Protocol("Select the USB token and certificate first")
            }
            // SHA-1 is the existing wallet/bridge routing identifier. The approved DER binds the actual key.
            val der = token.certificates.singleOrNull { Sha.sha1(it).toHex().equals(expectedSha1.trim(), ignoreCase = true) }
                ?: throw CardError.CardChanged(expectedSha1, "")
            val summary = token.summary(der)
            block(SigningCard(summary) { digestInfo, pin ->
                if (!nativeTokens()) throw UnsupportedTokenException(token.family)
                if (!der.contentEquals(summary.der)) throw CardError.CardChanged(expectedSha1, "")
                val signature = token.sign(digestInfo, der, pin, nativeTokens)
                // Remove token power before timestamping or any network call, also on exceptional exit.
                disconnect()
                step(SigningStep.Signing)
                signature
            })
        }, romanian = { card ->
            if (!romanianCard) throw RomanianCeiError.Unavailable()
            step(SigningStep.ReadingCertificate)
            val der = card.readSigningCertificate()
            // Another card than the one approved, a Moldovan identity included: stop before a PIN is asked for.
            CosmoXCard.checkIdentity(der, expectedSha1)
            block(SigningCard(CertificateSummary.eid(der), romanian = true) { digest, pin ->
                // The card's certificate is compared once more, then the PIN goes to it. No timestamp step follows.
                card.signSha384(digest, der, pin) { step(SigningStep.Signing) }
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
    private fun cardSigner(card: SigningCard, request: ConsentRequest, consent: Consent,
                           idPrimeMPassSHA1: Boolean = false, afterConsent: () -> Unit = {}): RawSigner {
        var invoked = false
        return RawSigner { digestInfo ->
            if (invoked) throw CardError.Protocol("A signing session can sign only once")
            invoked = true
            val input = digestInfo.copyOf()
            if (request.certificate.isUsbToken) {
                val algorithm = PhoneSignerDigestPolicy.algorithm(input)
                    ?: throw CardError.Protocol("Unsupported token signature input")
                request.certificate.checkTokenSignature(algorithm == XadesDigest.SHA256, idPrimeMPassSHA1 = idPrimeMPassSHA1)
            }
            val pin = when (val answer = consent.obtain(request)) {
                is ConsentResult.Pin -> answer.pin
                ConsentResult.Cancelled -> throw CardError.Cancelled()
            }
            try {
                afterConsent()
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

        /** The PDF signature of a Romanian identity card: without a timestamp, as the validator names it. */
        const val FORMAT_PADES_B = "PAdES-B-B"

        /** Process-wide: UI and bridge requests queue behind it (MAC-11 equivalent). */
        private val CARD_LOCK = ReentrantLock()

        /** Share the same reader lock with optional, PIN-free document reads. */
        fun <T> withReaderSession(transports: TransportProvider, reader: String, block: (ApduTransport) -> T): T =
            CARD_LOCK.withLock {
                transports.open(reader).use { transport ->
                    TokenRecognizer.requireEid(transport.answerToReset())
                    block(transport)
                }
            }
    }
}
