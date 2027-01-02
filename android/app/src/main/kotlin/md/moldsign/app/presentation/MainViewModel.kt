package md.moldsign.app.presentation

import md.moldsign.core.TokenFamily
import md.moldsign.core.protection.CertificateFileProtection
import md.moldsign.core.protection.ProtectionHeader
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import md.moldsign.app.application.DocumentProtection
import md.moldsign.app.application.ProtectDocument
import md.moldsign.app.application.ImportDocuments
import md.moldsign.app.application.DeleteSavedDocuments
import md.moldsign.app.application.AppContainer
import md.moldsign.app.application.AppDiagnostics

import md.moldsign.app.MoldSignApp
import md.moldsign.app.R
import md.moldsign.app.application.TokenPinChangeEnd
import md.moldsign.app.application.TokenPinTarget
import md.moldsign.app.application.AppStatus
import md.moldsign.app.application.DocumentDataProvider
import md.moldsign.app.infrastructure.LiveDocumentDataProvider
import md.moldsign.app.application.DocumentAccess
import md.moldsign.app.application.PickedDocument
import md.moldsign.app.application.SignItem
import md.moldsign.app.application.VerifyOutcome
import md.moldsign.app.infrastructure.AndroidDocumentAccess
import md.moldsign.core.Consent
import md.moldsign.core.ConsentResult

import md.moldsign.app.application.SignDocuments
import md.moldsign.app.application.fittedTo

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Log
import androidx.annotation.StringRes
import androidx.core.net.toUri
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.AndroidViewModel
import md.moldsign.app.pin.CardUnlockSession
import md.moldsign.core.IdentityDocument
import md.moldsign.core.TravelDocumentException
import md.moldsign.core.TravelDocumentFailure
import md.moldsign.core.TravelDocumentReader
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import md.moldsign.app.phonesigner.ComputerSigningCard
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.withLock
import md.moldsign.app.bridge.BridgeService
import md.moldsign.core.ActivityEntry
import md.moldsign.core.CertificateSummary
import md.moldsign.core.CardError
import md.moldsign.core.ReaderSlot
import md.moldsign.core.WalletCard
import md.moldsign.core.savedPinAction
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.invalidatesSavedPin
import md.moldsign.core.Document
import md.moldsign.core.SignFormat
import md.moldsign.core.ValidationReport
import md.moldsign.core.Verdict
import java.io.File
import java.util.UUID

class MainViewModel @JvmOverloads constructor(
    app: Application,
    private val documents: DocumentAccess = AndroidDocumentAccess(app),
    private val container: AppContainer = (app as MoldSignApp).container,
    private val documentData: DocumentDataProvider =
        if (container.userDemoMode) container.previewData else LiveDocumentDataProvider(documents),
    private val signDocuments: SignDocuments = container.signingWorkflow(documentData),
    protection: DocumentProtection? = null,
) : AndroidViewModel(app) {

    private val importer = ImportDocuments(documents)
    private val deletion = DeleteSavedDocuments { documents.delete(it.toUri()) }
    private val protection = protection ?: ProtectDocument(documents, ::saveProtectedDocument)

    suspend fun protectDocument(uri: Uri, password: CharArray, decrypt: Boolean, keySize: Int): Uri =
        protection.process(uri, password, decrypt, keySize)

    suspend fun protectionHeader(uri: Uri) = withContext(Dispatchers.IO) {
        ProtectionHeader.detect(documents.readPrefix(uri, ProtectionHeader.PREFIX_SIZE))
    }

    suspend fun importRecipient(uri: Uri,
        policy: md.moldsign.core.protection.CertificateRecipientPolicy = md.moldsign.core.protection.CertificateRecipientPolicy.ENCRYPTION_CERTIFICATE): X509Certificate = withContext(Dispatchers.IO) {
        val bytes = documents.readBytes(uri, 65536)
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(bytes.inputStream()) as X509Certificate
        CertificateFileProtection.recipientKey(cert,policy)
        cert
    }

    suspend fun encryptForRecipient(uri: Uri, certificate: X509Certificate,
        policy: md.moldsign.core.protection.CertificateRecipientPolicy = md.moldsign.core.protection.CertificateRecipientPolicy.ENCRYPTION_CERTIFICATE): Uri =
        if (policy == md.moldsign.core.protection.CertificateRecipientPolicy.CARD_PUBLIC_KEY)
            protection.encryptForCardPublicKey(uri,certificate) else protection.encryptForRecipient(uri, certificate)

    fun protectionPreviewState(scenario: String) =
        if (container.isDemo && md.moldsign.app.DemoMode.supportsResultPreview) container.previewData.protectionPreview(scenario) else null

    suspend fun protectionPreview(decrypt: Boolean): Uri = withContext(Dispatchers.IO) {
        check(container.isDemo && md.moldsign.app.DemoMode.supportsResultPreview)
        val bytes = container.previewData.protectedOutputBytes(decrypt)
        val name = if (decrypt) "decrypted-Contract.txt" else "Contract.txt.symmetric.p7m"
        try { saveProtectedDocument(name, bytes, decrypt) } finally { bytes.fill(0) }
    }

    suspend fun protectionDocumentName(uri: Uri): String = documents.describe(uri).name

    suspend fun exportPublicCertificate(bytes: ByteArray, target: Uri): Boolean = withContext(Dispatchers.IO) {
        check(!container.isDemo && bytes.size <= 65536)
        CertificateFactory.getInstance("X.509").generateCertificate(bytes.inputStream())
        documents.writeBytes(target,bytes)
    }

    suspend fun encryptionIdentities(policy: md.moldsign.core.protection.CertificateRecipientPolicy = md.moldsign.core.protection.CertificateRecipientPolicy.ENCRYPTION_CERTIFICATE): Pair<String?,List<md.moldsign.core.protection.CardEncryptionIdentity>> = withContext(Dispatchers.IO) {
        check(!container.isDemo)
        val selected = container.wallet.value.selectedCard ?: throw CardError.NoCard()
        val reader = selected.readerId
        val expected = selected.certificate?.der?.copyOf()
        val identities = container.whileBusy { container.signingService.encryptionIdentities(reader,policy) }
        container.wallet.value.selectedCard?.let { current ->
            if (current.readerId != reader || (expected != null && current.certificate?.der?.let { !it.contentEquals(expected) } == true))
                throw CardError.CardChanged(selected.certificate?.sha1Hex.orEmpty(), current.certificate?.sha1Hex.orEmpty())
        }
        reader to identities
    }
    suspend fun decryptProtectedFile(uri: Uri, identity: md.moldsign.core.protection.CardEncryptionIdentity, pin: CharArray, reader: String?): Uri = withContext(Dispatchers.IO) {
        check(!container.isDemo)
        protection.decryptWithCard(uri) { bytes ->
            container.whileBusy { container.signingService.decryptFile(bytes, identity, pin, reader) }
        }
    }

    data class ShortcutRequest(val id: String, val destination: md.moldsign.app.AppShortcuts.Destination, val documentID: String? = null)
    private val _shortcutRequest = MutableStateFlow<ShortcutRequest?>(null)
    val shortcutRequest = _shortcutRequest.asStateFlow()
    fun receiveShortcut(destination: md.moldsign.app.AppShortcuts.Destination, documentID: String? = null) {
        _shortcutRequest.value = ShortcutRequest(java.util.UUID.randomUUID().toString(), destination, documentID)
    }
    fun consumeShortcut(id: String) {
        if (_shortcutRequest.value?.id == id) _shortcutRequest.value = null
    }

    private val _widgetDocument = MutableStateFlow<String?>(null)
    val widgetDocument = _widgetDocument.asStateFlow()
    fun selectWidgetDocument(id: String?) {
        _widgetDocument.value = id?.takeIf { candidate ->
            md.moldsign.app.widget.DocumentsWidget.showsRecents(getApplication()) &&
                savedDocuments.value.any { it.id == candidate && it.signedOutput && it.ok }
        }
    }
    fun consumeWidgetDocument() { _widgetDocument.value = null }

    val demoMode: Boolean = container.userDemoMode
    // ---------------------------------------------------------------- Romanian identity card: photo and handwritten signature

    /**
     * What a Romanian identity card showed when it was read with its access number, or what was unlocked from
     * this device: the holder's data and photo, and the handwritten signature a stamp can show. Held in memory
     * only, for the card it belongs to, until removal, screen lock or the end of the app session.
     */
    private val _ceiImages = MutableStateFlow<md.moldsign.core.RomanianImages?>(null)
    val ceiImages = _ceiImages.asStateFlow()
    private var ceiInsertion: Pair<String, Long>? = null
    private var ceiGeneration = 0
    /** The number that opened the card over NFC for [ceiImages], until the card is saved. Never logged. */
    private var ceiAccessNumber: String? = null

    fun lockCei() {
        ceiGeneration++
        ceiInsertion = null
        if (_ceiImages.value != null && !_working.value) {
            _signItems.update { rows -> rows.map { if (it.stamp?.isHandwritten == true) it.copy(stamp = null) else it } }
        }
        ceiAccessNumber = null
        _ceiImages.value?.certificate?.sha1Hex?.let(unlockSession::forget)
        _ceiImages.value = null
    }

    private fun revealCei(images: md.moldsign.core.RomanianImages) {
        val current = _ceiImages.value
        if (current?.certificate?.der?.contentEquals(images.certificate.der) != true ||
            !current.handwriting.contentEquals(images.handwriting)) lockCei()
        _ceiImages.value = images
        trackCeiInsertion(container.wallet.value.readyCards)
        // The card's face and the saved cards show the same details as for a Moldovan card.
        images.document?.let { unlockSession.cache(images.certificate.sha1Hex, it, identityLockGeneration.value) }
    }

    private fun trackCeiInsertion(cards: List<WalletCard>) {
        val images = _ceiImages.value ?: return
        val slot = cards.firstOrNull { it.certificate?.der.contentEquals(images.certificate.der) }
        val insertion = slot?.let { it.readerId to it.generation }
        if (ceiInsertion != null && ceiInsertion != insertion) lockCei()
        else ceiInsertion = insertion
    }

    /** The handwritten signature of [card] as a stamp, when it was read or unlocked for exactly this card. */
    internal fun handwritingOf(card: CertificateSummary?): md.moldsign.core.RomanianImages? =
        ceiImages.value?.takeIf { card?.isRomanianCEI == true && it.handwriting != null && it.certificate.der.contentEquals(card.der) }

    /** The access number this device keeps for [card], to read its photo again without asking. Never shown in a log. */
    internal fun keptAccessNumber(card: CertificateSummary?): String? =
        card?.takeIf { it.isRomanianCEI }?.der?.let(container.accessNumbers::number)

    /**
     * Reads the photo and the handwritten signature of a Romanian card: [card], or the one chosen for signing.
     * In the reader that holds it, or held to the phone. No PIN is asked for or sent. The card must be that card.
     *
     * Through a reader this is one attempt: a card that does not give them there answers with
     * [md.moldsign.core.RomanianCeiError.ContactlessOnly], which says nothing against the number. Nothing is
     * tried again by itself.
     */
    suspend fun <T> hubOperation(readerId: String?, action: (md.moldsign.core.ApduTransport, () -> Unit) -> T): T {
        check(!container.isDemo && !container.busy.value && !working.value)
        return container.whileBusy {
            withContext(Dispatchers.IO) {
                val job = coroutineContext[kotlinx.coroutines.Job]!!
                val checkActive = { if (!job.isActive) throw kotlinx.coroutines.CancellationException() }
                if (readerId == null) container.nfc.openSensitive().use { session ->
                    try { action(session, checkActive) }
                    catch (error: Throwable) { session.failure(error); throw error }
                } else {
                    check(container.wallet.value.cards.any { it.readerId == readerId && it.isReady && it.certificate?.isRomanianCEI == true })
                    md.moldsign.core.CardSigningService.withReaderSession(container.readerMonitor.transportProvider, readerId) {
                        action(it, checkActive)
                    }
                }
            }
        }
    }

    suspend fun readRomanianImages(can: String, card: CertificateSummary? = null, registration: Boolean = false,
                                 share: ((ByteArray) -> Unit)? = null): Boolean {
        check(!container.isDemo && !container.busy.value && !working.value && md.moldsign.core.RomanianCEI.accepts(can))
        val generation = ceiGeneration
        val nfc = signingMethod.value == SigningMethod.NFC
        val chosen = currentSigningCards().selected
        val expected = if (registration) {
            check(nfc && card == null && chosen.certificate == null)
            null
        } else (card ?: chosen.certificate)?.takeIf { it.isRomanianCEI } ?: throw md.moldsign.core.RomanianCeiError.Unavailable()
        if (share != null && (expected == null || currentComputerCard()?.certificate?.der.contentEquals(expected.der) != true)) return false
        val images = container.whileBusy {
            withContext(Dispatchers.IO) {
                if (nfc) container.nfc.openSensitive().use { session ->
                    try { md.moldsign.core.RomanianCEI.readImages(session, can, expected, forPhone = share != null) }
                    catch (error: Throwable) { session.failure(error); throw error }
                } else {
                    // The reader that holds exactly this card, whichever card is shown on Sign.
                    requireNotNull(expected)
                    val reader = container.wallet.value.cards.firstOrNull { it.isReady && it.certificate?.der.contentEquals(expected.der) == true }
                        ?: throw CardError.NoCard()
                    md.moldsign.core.CardSigningService.withReaderSession(container.readerMonitor.transportProvider, reader.readerId) {
                        md.moldsign.core.RomanianCEI.readImages(it, can, expected, forPhone = share != null)
                    }
                }
            }
        }
        // The number opened this card: it is kept with the saved card, as after a signature.
        if (generation != ceiGeneration) return false
        if (registration) {
            if (signingMethod.value != SigningMethod.NFC || currentSigningCards().selected.certificate != null ||
                !directory.save(images.certificate)) return false
            signChoice.value = SigningCard(saved = images.certificate)
        }
        if (nfc) container.accessNumbers.accepted(can, images.certificate)
        if (share != null) {
            if (currentComputerCard()?.certificate?.der.contentEquals(images.certificate.der) != true) return false
            share(requireNotNull(images.phonePayload))
            return true
        }
        revealCei(images)
        if (nfc) ceiAccessNumber = can
        return true
    }

    /** Keeps what the card showed on this device, behind the screen lock, with the saved card. */
    suspend fun saveCei(activity: FragmentActivity): Boolean = identityChanges.withLock {
        val images = ceiImages.value ?: return@withLock false
        if (container.isDemo || images.document == null) return@withLock false
        val card = images.certificate
        val previous = knownCards.value.firstOrNull { it.sha1Hex == card.sha1Hex }
        if (previous != null && !previous.der.contentEquals(card.der)) return@withLock false
        val details = images.savedDetails()
        val record = java.nio.ByteBuffer.allocate(4 + details.size).putInt(details.size).put(details).array()
        try {
            if (!container.identityVault.saveCei(activity, card, record)) return@withLock false
        } finally { record.fill(0); details.fill(0) }
        if (directory.save(card)) {
            // The card is a saved card now: the number that opened it over NFC stays with it.
            ceiAccessNumber?.let { container.accessNumbers.accepted(it, card) }
            return@withLock true
        }
        container.identityVault.delete(card.sha1Hex)
        false
    }

    suspend fun saveInk(activity: FragmentActivity, card: CertificateSummary): Boolean = identityChanges.withLock {
        if (container.isDemo) return@withLock false
        val ink = handwritingOf(card)?.handwriting ?: return@withLock false
        val generation = ceiGeneration
        if (!container.identityVault.saveInk(activity, card, ink)) return@withLock false
        if (generation == ceiGeneration && directory.save(card)) return@withLock true
        container.identityVault.deleteInk(card.sha1Hex)
        false
    }

    suspend fun unlockInk(activity: FragmentActivity, card: CertificateSummary): Boolean = identityChanges.withLock {
        if (container.isDemo || !card.isRomanianCEI || knownCards.value.none { card.der.contentEquals(it.der) })
            return@withLock false
        val generation = ceiGeneration
        val ink = container.identityVault.loadInk(activity, card) ?: return@withLock false
        if (generation != ceiGeneration) { ink.fill(0); return@withLock false }
        val details = ceiImages.value?.takeIf { it.document != null && card.der.contentEquals(it.certificate.der) }?.savedDetails()
        try {
            revealCei(md.moldsign.core.RomanianImages.restore(card, details, ink))
        } finally { details?.fill(0) }
        true
    }

    fun forgetInk(id: String) {
        if (container.isDemo || container.busy.value) return
        runJob(busyLight = false) {
            identityChanges.withLock {
                if (ceiImages.value?.certificate?.sha1Hex == id) lockCei()
                container.identityVault.deleteInk(id)
            }
        }
    }

    private suspend fun unlockCei(activity: FragmentActivity, card: CertificateSummary): Boolean {
        val generation = ceiGeneration
        val record = container.identityVault.loadCei(activity, card) ?: return false
        try {
            val buffer = java.nio.ByteBuffer.wrap(record)
            val size = buffer.int
            require(size in 1..buffer.remaining())
            val details = ByteArray(size).also(buffer::get)
            // Previous builds appended the signature to this record. New ones store only the photo here.
            val signature = ByteArray(buffer.remaining()).also(buffer::get).takeIf { it.isNotEmpty() }
            if (generation != ceiGeneration) return false
            revealCei(md.moldsign.core.RomanianImages.restore(card, details, signature))
            return true
        } finally { record.fill(0) }
    }

    val status: StateFlow<AppStatus> = container.status
    enum class SigningMethod { NFC, Reader }
    private val _signingMethod = MutableStateFlow(if (container.isDemo || container.browserNfc.enabled.value) SigningMethod.NFC else SigningMethod.Reader)
    val signingMethod = _signingMethod.asStateFlow()
    private val _nfcIdentity = MutableStateFlow<md.moldsign.core.CertificateSummary?>(null)
    val nfcIdentity = _nfcIdentity.asStateFlow()
    // The reader wallet is a live hardware inventory. Only explicitly remembered identities
    // belong in the NFC pickers, even if a forgotten card is still in its reader.
    private val directory get() = container.savedCardIdentities
    val knownCards: StateFlow<List<CertificateSummary>> = if (container.isDemo) MutableStateFlow(emptyList()) else directory.cards

    // Swiping on Sign does not change the preferred card, the browser or a paired computer.
    private val signChoice = MutableStateFlow<SigningCard?>(null)
    private fun currentSigningCards() = signingCards(
        container.wallet.value, if (container.isDemo) container.demoSavedCards else knownCards.value, nfcIdentity.value,
        signingMethod.value == SigningMethod.NFC, signChoice.value, container.isDemo,
    )
    internal val signCards = combine(container.wallet, knownCards, nfcIdentity, signingMethod, signChoice) {
        wallet, known, preferred, method, choice ->
        signingCards(wallet, if (container.isDemo) container.demoSavedCards else known, preferred,
            method == SigningMethod.NFC, choice, container.isDemo)
    }.stateIn(viewModelScope, SharingStarted.Eagerly, currentSigningCards())

    internal fun selectSigningCard(card: SigningCard) {
        if (working.value || container.busy.value) return
        if (card in currentSigningCards().pages) signChoice.value = card
    }

    val defaultCardId: StateFlow<String?> = if (container.isDemo) MutableStateFlow(null) else directory.defaultCardId
    val savedInkIds = (if (container.isDemo) kotlinx.coroutines.flow.flowOf(emptySet()) else container.identityVault.inkAccounts)
        .stateIn(viewModelScope, SharingStarted.Eagerly, emptySet())
    val savedDetailIds = (if (container.isDemo) kotlinx.coroutines.flow.flowOf(emptySet()) else container.identityVault.accounts)
        .stateIn(viewModelScope, SharingStarted.Eagerly, emptySet())
    private val unlockSession = CardUnlockSession(app) {
        lockCei()
        container.phoneSigner.preview.value?.let(container.phoneSigner::cancelPreview)
        container.computerSigning.forgetBatch()
    }
    val unlockedDetails = unlockSession.documents
    val identityLockGeneration = unlockSession.generation
    val detailNfcPhase = container.nfc.detailPhase
    val identityPreviewAvailable: Boolean get() = !container.isDemo
    val identityVaultAvailable: Boolean get() = !container.isDemo && container.identityVault.isAvailable()
    private val previewReader = CardPreviewReader(container)
    val savedPinIds = (if (container.isDemo) kotlinx.coroutines.flow.flowOf(emptySet()) else combine(container.pinVault.accounts,
        container.demoSavedTokens) { saved, preview -> preview?.mapNotNull { it.pinAccountId }?.toSet() ?: saved })
        .stateIn(viewModelScope, SharingStarted.Eagerly, emptySet())
    internal val savedTokenCards = (if (container.isDemo) kotlinx.coroutines.flow.flowOf(emptyList()) else combine(container.pinVault.tokens,
        container.demoSavedTokens) { saved, preview -> preview ?: saved })
        .stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())
    private val identityChanges = kotlinx.coroutines.sync.Mutex()
    private val _pendingPinSave = container.pendingPinSave
    val pendingPinSave = _pendingPinSave.asStateFlow()
    val browserNfc get() = container.browserNfc
    fun identifyBrowserCard() {
        if (container.isDemo || working.value || container.busy.value) return
        viewModelScope.launch {
            container.whileBusy {
                try {
                    kotlinx.coroutines.withContext(Dispatchers.IO) { container.browserNfc.identify() }
                    container.browserNfc.certificate.value?.let { learned(it) }
                } catch (error: Exception) { show(error) }
            }
        }
    }
    val nfcPhase = container.nfc.phase
    val nfcBatch = container.nfc.batch
    val nfcAvailable get() = container.isDemo || container.nfc.available
    val progress = combine(signingMethod, container.signingService.progress, container.nfc.progress) { method, usb, nfc ->
        if (method == SigningMethod.NFC && !container.isDemo) nfc else usb
    }.stateIn(viewModelScope, SharingStarted.Eagerly, md.moldsign.core.SigningStep.Idle)
    fun selectSigningMethod(method: SigningMethod) {
        if (working.value || container.busy.value || (method == SigningMethod.NFC && !nfcAvailable)) return
        if (method != signingMethod.value) {
            signChoice.value = null
            lockCei()
        }
        _signingMethod.value = method
        if (!container.isDemo) {
            container.browserNfc.setEnabled(method == SigningMethod.NFC)
            if (method == SigningMethod.Reader) defaultCardId.value?.let(::selectMatchingReader)
        }
    }

    /** A user-selected USB attach launch opens its signing workspace without interrupting a live operation. */
    internal fun readerAttached() {
        if (working.value || container.busy.value) return
        selectSigningMethod(SigningMethod.Reader)
        showSignEvents.trySend(Unit)
    }

    @Volatile private var choseAnotherCard = false
    private var explicitReader: Pair<String, Long>? = null

    private fun chooseCard(card: CertificateSummary?) {
        _nfcIdentity.value = card
        container.browserNfc.choose(card)
    }

    private fun applyDefault(id: String) {
        val card = knownCards.value.firstOrNull { it.sha1Hex == id } ?: return
        signChoice.value = null
        choseAnotherCard = false
        explicitReader = null
        directory.selectDefault(id)
        chooseCard(card)
        selectMatchingReader(id)
    }

    private fun selectMatchingReader(id: String) {
        if (signingMethod.value != SigningMethod.Reader) return
        val wallet = container.wallet.value
        val manual = explicitReader
        if (manual != null && wallet.cards.any { it.readerId == manual.first && it.generation == manual.second }) return
        explicitReader = null
        val expected = knownCards.value.firstOrNull { it.sha1Hex == id }?.der ?: return
        if (!expected.contentEquals(wallet.selectedCard?.certificate?.der))
            wallet.readyCards.firstOrNull { it.certificate?.isUsbToken != true && expected.contentEquals(it.certificate?.der) }?.let { container.selectCard(it.readerId) }
    }

    fun setDefaultCard(id: String) {
        if (!working.value && !container.busy.value && !container.isDemo) applyDefault(id)
    }

    fun selectNfcCard(card: CertificateSummary?) {
        if (working.value || container.busy.value || container.isDemo) return
        if (card != null) {
            if (card.isUsbToken) return
            if (knownCards.value.any { it.sha1Hex == card.sha1Hex && it.der.contentEquals(card.der) })
                applyDefault(card.sha1Hex)
        } else {
            // An explicit one-off scan must never offer the default card's saved PIN.
            signChoice.value = null
            choseAnotherCard = true
            chooseCard(null)
        }
    }

    fun selectBrowserCard(card: CertificateSummary) {
        if (card.isUsbToken || knownCards.value.none { it.sha1Hex == card.sha1Hex && it.der.contentEquals(card.der) }) return
        selectSigningMethod(SigningMethod.NFC)
        setDefaultCard(card.sha1Hex)
    }

    fun useReaderCardForNfc(id: String) {
        if (working.value || container.busy.value || container.isDemo || !nfcAvailable) return
        val certificate = container.wallet.value.selectedCard?.certificate?.takeIf { !it.isUsbToken && it.sha1Hex == id && it.der != null } ?: return
        learned(certificate)
    }

    fun cancelNfc() { container.nfc.cancel() }

    private fun learned(certificate: CertificateSummary) {
        if (!directory.save(certificate)) return
        applyDefault(certificate.sha1Hex)
        _signingMethod.value = SigningMethod.NFC
        container.browserNfc.setEnabled(true)
    }

    // Only an explicit read from the identity sheet reaches the document applet.
    suspend fun readCardDetails(method: SigningMethod, documentNumber: String, birthDate: String,
        expiryDate: String, expectedId: String? = null, expectedHolderId: String? = null): CardPreview = readPreview(expectedId) { expected ->
        if (!TravelDocumentReader.validInput(documentNumber, birthDate, expiryDate))
            throw TravelDocumentException(TravelDocumentFailure.INVALID_INPUT)
        when (method) {
            SigningMethod.Reader -> previewReader.usb(documentNumber, birthDate, expiryDate, expected, expectedHolderId)
            SigningMethod.NFC -> {
                val holder = TravelDocumentReader.boundHolderID(expected, expectedHolderId)
                previewReader.nfc(expected) { transport ->
                    TravelDocumentReader.read(transport, documentNumber, birthDate, expiryDate, expectedHolderID = holder)
                }
            }
        }
    }

    suspend fun completeNfcRead(document: IdentityDocument, expectedId: String? = null): CardPreview =
        readPreview(expectedId) { expected -> previewReader.nfc(expected) { document } }

    /** The certificate with this identifier among the saved cards and the card chosen for signing. */
    internal fun signingCertificate(id: String): CertificateSummary? = findCertificate(id)

    private fun findCertificate(id: String): CertificateSummary? =
        knownCards.value.firstOrNull { it.sha1Hex == id }
            ?: currentSigningCards().selected.certificate?.takeIf { it.sha1Hex == id }
            ?: container.wallet.value.selectedCard?.certificate?.takeIf { it.sha1Hex == id }

    private suspend fun readPreview(expectedId: String?, block: (CertificateSummary?) -> CardPreview): CardPreview {
        check(!container.isDemo && !working.value && !container.busy.value)
        val expected = expectedId?.let { findCertificate(it) ?: throw CardError.NoCard() }
        if (expected?.isUsbToken == true) throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
        return container.whileBusy { withContext(Dispatchers.IO) { block(expected) } }
    }

    suspend fun saveCardDetails(activity: FragmentActivity, preview: CardPreview): Boolean = identityChanges.withLock {
        if (container.isDemo) return@withLock false
        val generation = identityLockGeneration.value
        val certificate = preview.certificate
        val id = certificate.sha1Hex
        val previous = knownCards.value.firstOrNull { it.sha1Hex == id }
        if (previous != null && !previous.der.contentEquals(certificate.der)) return@withLock false
        if (!container.identityVault.save(activity, certificate, preview.document)) return@withLock false
        if (!directory.save(certificate)) return@withLock false
        unlockSession.cache(id, preview.document, generation)
        if (defaultCardId.value == id) {
            choseAnotherCard = false
            chooseCard(certificate)
        }
        true
    }

    suspend fun unlockDetails(activity: FragmentActivity, id: String): Boolean = identityChanges.withLock {
        if (container.isDemo) return@withLock false
        if (unlockedDetails.value.containsKey(id)) return@withLock true
        val generation = identityLockGeneration.value
        val certificate = knownCards.value.firstOrNull { it.sha1Hex == id } ?: return@withLock false
        if (certificate.isRomanianCEI) return@withLock try {
            unlockCei(activity, certificate)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) { false }
        val document = try {
            container.identityVault.load(activity, certificate)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // The optional home-screen preview must not block signing if a key is unavailable.
            null
        } ?: return@withLock false
        unlockSession.cache(id, document, generation)
    }

    private fun shareableCard(der: ByteArray): CertificateSummary? =
        currentComputerCard()?.certificate?.takeIf { card ->
            !card.isUsbToken && !_working.value && !container.busy.value && der.contentEquals(card.der) &&
                card.sha1Hex in savedDetailIds.value && knownCards.value.any { der.contentEquals(it.der) }
        }

    /** A computer request always needs fresh local approval, even for a visible portrait. */
    internal suspend fun loadComputerDocument(activity: FragmentActivity, der: ByteArray): IdentityDocument? =
        identityChanges.withLock {
            val generation = identityLockGeneration.value
            val card = shareableCard(der) ?: return@withLock null
            val document = container.identityVault.load(activity, card) ?: return@withLock null
            if (generation != identityLockGeneration.value || shareableCard(der) == null) return@withLock null
            document
        }

    /** Call when opening a credential form, before it presents PIN input or waits for the owner. */
    internal fun pinSaveAuthority(): (String) -> Boolean = container.pinVault.authorizeSave()

    /** The same, and withdrawn when the device locks before the PIN is stored. */
    internal fun unlockedPinSaveAuthority(): (String) -> Boolean {
        val lock = identityLockGeneration.value
        val save = pinSaveAuthority()
        return { save(it) && lock == identityLockGeneration.value }
    }

    private val canReplaceSavedPin: Boolean
        get() = !_working.value && !container.busy.value && pendingConsent.value == null && pendingStamp.value == null

    /** [replacing] writes over the PIN already saved for this card. The PIN in the card stays as it is. */
    suspend fun setCardPin(activity: FragmentActivity, id: String, pin: CharArray,
                           approval: (String) -> Boolean = pinSaveAuthority(), replacing: Boolean = false): Boolean {
        try {
            if (!approval(id) || container.isDemo) return false
            return identityChanges.withLock {
                if (replacing && (!canReplaceSavedPin || id !in container.pinVault.accounts.first())) return@withLock false
                val card = findCertificate(id)?.takeUnless { it.isUsbToken } ?: return@withLock false
                // Each card's own rule: a Romanian identity card signs with six to twelve characters, letters and
                // signs included; a Moldovan one with four to eight digits. Nothing else is kept for either.
                val fits = if (card.isRomanianCEI) md.moldsign.core.RomanianCEI.acceptsPin(pin)
                    else pin.size in 4..8 && pin.all { it in '0'..'9' }
                if (!fits) return@withLock false
                // Explicit setup only stores the PIN. It must never consume an attempt on the card.
                if (!container.pinVault.save(activity, id, pin, text(R.string.pin_remember), card.commonName, approval))
                    return@withLock false
                directory.save(card)
            }
        } finally { pin.fill('\u0000') }
    }

    fun forgetDetails(id: String) {
        if (container.isDemo || container.busy.value) return
        runJob(busyLight = false) { identityChanges.withLock { deleteDetails(id) } }
    }

    private suspend fun deleteDetails(id: String) {
        if (ceiImages.value?.certificate?.sha1Hex == id) lockCei()
        container.identityVault.delete(id)
        unlockSession.forget(id)
    }

    fun forgetPin(id: String) {
        container.demoSavedTokens.value?.let { shown -> container.demoSavedTokens.value = shown.filter { it.pinAccountId != id } }
        if (container.isDemo || container.busy.value) return
        container.pinVault.revokeSave(id)
        runJob(busyLight = false) { identityChanges.withLock { deletePin(id) } }
    }

    suspend fun useSavedPin(activity: androidx.fragment.app.FragmentActivity, prompt: md.moldsign.app.application.ConsentBroker.PendingConsent,
                            accessNumber: String? = null) {
        val certificate = prompt.request.certificate ?: return
        if (container.isDemo) return
        val pin = runCatching { container.pinVault.load(activity, certificate, text(R.string.pin_use_saved),
            certificate.commonName, prompt::permitsSavedPin) }.getOrNull()
        if (pin != null) prompt.answerSaved(pin, accessNumber)
    }
    suspend fun savePin(activity: androidx.fragment.app.FragmentActivity, pending: md.moldsign.app.application.PinToSave) {
        try {
            identityChanges.withLock {
                if (_pendingPinSave.value === pending && !container.isDemo &&
                    container.pinVault.save(activity, pending.certificate, pending.pin,
                        text(R.string.pin_remember), pending.certificate.commonName,
                        { account -> _pendingPinSave.value === pending && pending.approval(account) })) {
                    directory.save(pending.certificate)
                }
            }
        } catch (_: Exception) {
            _message.value = UiMessage.Text(R.string.pin_save_failed)
        } finally { pending.pin.fill('\u0000'); _pendingPinSave.compareAndSet(pending, null) }
    }
    /** The step of a running token PIN change. */
    val tokenPinStep = container.tokenPins.step
    fun tokenPinAvailability(target: TokenPinTarget) = container.tokenPins.availability(target)
    fun tokenPinIssue(certificate: CertificateSummary, current: String, new: String, confirmation: String) =
        container.tokenPins.validate(certificate, current, new, confirmation)
    suspend fun tokenPinAttempts(target: TokenPinTarget) = container.tokenPins.attempts(target)
    fun cancelTokenPinChange(): Boolean = container.tokenPins.cancel()
    /** Fictional cards may show the save step; a phone without a biometric lock may not. */
    val canSaveNewTokenPin: Boolean get() = container.isDemo || container.pinVault.isAvailable()

    /** Changes the user PIN of a token in the reader. Sent at most once; the arrays are wiped. */
    suspend fun changeTokenPin(target: TokenPinTarget, current: CharArray, new: CharArray, confirmation: CharArray): TokenPinChangeEnd {
        if (!_working.compareAndSet(false, true)) {
            listOf(current, new, confirmation).forEach { it.fill('\u0000') }
            return TokenPinChangeEnd.Unavailable
        }
        try {
            return container.tokenPins.change(target, current, new, confirmation).also {
                if (it is TokenPinChangeEnd.Stopped && it.reason is md.moldsign.core.TokenPinChangeStop.CardChanged) container.rereadCards()
            }
        } finally { _working.value = false }
    }

    /** A separate step after a confirmed change, never automatic. */
    suspend fun saveNewTokenPin(activity: FragmentActivity, certificate: CertificateSummary, pin: CharArray): Boolean =
        identityChanges.withLock { container.tokenPins.saveNew(activity, certificate, pin, text(R.string.pin_remember)) }

    suspend fun setTokenPin(activity: FragmentActivity, certificate: CertificateSummary, pin: CharArray,
                            approval: (String) -> Boolean): Boolean =
        identityChanges.withLock { container.tokenPins.saveTyped(activity, certificate, pin, text(R.string.pin_remember), approval) }

    /** Replaces only the PIN kept on this device. Works without the token, which is never asked. */
    suspend fun replaceTokenPin(activity: FragmentActivity, certificate: CertificateSummary, pin: CharArray,
                                approval: (String) -> Boolean): Boolean {
        try {
            return identityChanges.withLock { canReplaceSavedPin &&
                container.tokenPins.replaceSaved(activity, certificate, pin, text(R.string.pin_remember), approval) }
        } finally { pin.fill('\u0000') }
    }

    /** How a PIN change ended, for its sheet. */
    sealed class PinChangeOutcome {
        /** All three of the card's PINs are the new one; [status] is null when the card could not be read once more. */
        data class Changed(val status: md.moldsign.core.CardPinStatus?, val saved: md.moldsign.core.SavedPinAction) : PinChangeOutcome()
        /** The card stopped the change, or the app refused the two PINs before sending anything. */
        data class Stopped(val error: md.moldsign.core.PinChangeError, val saved: md.moldsign.core.SavedPinAction) : PinChangeOutcome()
        /** The card or the reader failed before anything was changed. */
        data class Failed(val error: Exception) : PinChangeOutcome()
        /** No card in a reader of this phone. */
        object Unavailable : PinChangeOutcome()
    }
    private val _pinChangeStep = MutableStateFlow<md.moldsign.core.PinChangeStep?>(null)
    /** The step of a running PIN change. */
    val pinChangeStep = _pinChangeStep.asStateFlow()

    /** The sheet belongs to one insertion. The monitor can be ahead of the wallet while another operation finishes. */
    internal fun isCurrentPinChangeCard(card: WalletCard): Boolean {
        val wallet = container.wallet.value
        // The PIN of a Romanian identity card is changed with its issuer's own software, not here.
        if (card.certificate?.isRomanianCEI == true) return false
        if (signingMethod.value != SigningMethod.Reader || !card.isReady || card.certificate?.isUsbToken == true || card.generation <= 0 ||
            card.readerId.isBlank() || card.certificate?.sha1Hex.isNullOrBlank() || currentSigningCards().selected.reader != card) return false
        if (!container.isDemo && card.certificate?.der?.isNotEmpty() != true) return false
        val readers = if (container.isDemo) wallet.readers else container.readerMonitor.readers.value
        return readers.any { it.id == card.readerId && it.generation == card.generation && it.state == ReaderSlot.State.Card }
    }

    /**
     * Changes the PIN of the card in the reader. Never over NFC: the change is several commands in one session and
     * the card must not leave between them. Nothing is retried. A PIN saved for this card follows the PIN that
     * signs: replaced after a confirmation, deleted when that is not possible. Both arrays are wiped.
     */
    suspend fun changeCardPin(activity: FragmentActivity, card: WalletCard, current: CharArray, new: CharArray,
                              approval: (String) -> Boolean = pinSaveAuthority()): PinChangeOutcome {
        val kept = new.copyOf() // the service wipes what it is given; a saved PIN needs the new one afterwards
        try {
            try {
                md.moldsign.core.CardPinRules.validateChange(current, new)
            } catch (e: md.moldsign.core.PinChangeError) {
                return PinChangeOutcome.Stopped(e, md.moldsign.core.SavedPinAction.KEEP)
            }
            val certificate = card.certificate ?: return PinChangeOutcome.Unavailable
            if (!isCurrentPinChangeCard(card) || !_working.compareAndSet(false, true)) return PinChangeOutcome.Unavailable
            val reserved = container.tryBeginPinChange()
            try {
                if (!reserved) return PinChangeOutcome.Unavailable
                _pinChangeStep.value = md.moldsign.core.PinChangeStep.CheckingCard
                val status = withContext(Dispatchers.IO) {
                    if (!isCurrentPinChangeCard(card)) throw CardError.NoCard()
                    container.changeCardPin(current, new, card) { _pinChangeStep.value = it }
                }
                return PinChangeOutcome.Changed(status, followSavedPin(activity, md.moldsign.core.SavedPinAction.REPLACE, kept, certificate, approval))
            } catch (e: md.moldsign.core.PinChangeError) {
                return PinChangeOutcome.Stopped(e, followSavedPin(activity, e.savedPinAction, kept, certificate, approval))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // No card, another card, a lost reader: nothing was changed.
                Log.w(TAG, "PIN change failed: ${e.javaClass.simpleName}")
                if (e is CardError.CardChanged) container.rereadCards()
                return PinChangeOutcome.Failed(e)
            } finally {
                // Keep the reader reserved until the old saved PIN has been replaced or discarded.
                if (reserved) container.endPinChange()
                _pinChangeStep.value = null
                _working.value = false
            }
        } finally {
            current.fill('\u0000')
            new.fill('\u0000')
            kept.fill('\u0000')
        }
    }

    /** Only a card that already has a saved PIN gets the new one saved; a PIN that cannot be replaced is deleted. */
    private suspend fun followSavedPin(activity: androidx.fragment.app.FragmentActivity, action: md.moldsign.core.SavedPinAction,
                                       new: CharArray, certificate: CertificateSummary,
                                       approval: (String) -> Boolean): md.moldsign.core.SavedPinAction {
        if (!approval(certificate.sha1Hex) || action == md.moldsign.core.SavedPinAction.KEEP || container.isDemo) return md.moldsign.core.SavedPinAction.KEEP
        discardPendingPin(certificate.sha1Hex)
        if (certificate.sha1Hex !in savedPinIds.value) return md.moldsign.core.SavedPinAction.KEEP
        return identityChanges.withLock {
            val replaced = action == md.moldsign.core.SavedPinAction.REPLACE && runCatching {
                container.pinVault.save(activity, certificate.sha1Hex, new, text(R.string.pin_remember), certificate.commonName, approval)
            }.getOrDefault(false)
            if (!approval(certificate.sha1Hex)) md.moldsign.core.SavedPinAction.KEEP
            else if (replaced) md.moldsign.core.SavedPinAction.REPLACE
            else { container.pinVault.delete(certificate.sha1Hex); md.moldsign.core.SavedPinAction.DELETE }
        }
    }

    fun forgetCard(id: String) {
        if (container.isDemo || working.value || container.busy.value) return
        container.pinVault.revokeSave(id)
        runJob(busyLight = false) {
            forgetIdentity(id)
            _message.value = UiMessage.Text(R.string.card_forgotten)
        }
    }

    private suspend fun forgetIdentity(id: String) = identityChanges.withLock {
        deletePin(id)
        deleteDetails(id)
        container.identityVault.deleteInk(id)
        if (container.wallet.value.selectedCard?.certificate?.sha1Hex == id) explicitReader = null
        if (signedCertificate.value?.sha1Hex == id) signedCertificate.value = null
        if (signChoice.value?.certificate?.sha1Hex == id) signChoice.value = null
        // The access number was kept with the saved card and goes with it.
        knownCards.value.firstOrNull { it.sha1Hex == id }?.der?.let(container.accessNumbers::rejected)
        directory.delete(id)
        if (_nfcIdentity.value?.sha1Hex == id) chooseCard(knownCards.value.firstOrNull { it.sha1Hex == defaultCardId.value })
        container.browserNfc.forget(id)
    }

    private suspend fun deletePin(id: String) {
        container.pinVault.delete(id)
        container.computerSigning.forgetBatch()
        discardPendingPin(id)
    }

    private fun discardPendingPin(id: String) {
        _pendingPinSave.value?.takeIf { it.certificate.pinAccountId == id }?.let { pending ->
            if (_pendingPinSave.compareAndSet(pending, null)) pending.pin.fill('\u0000')
        }
    }
    val pendingConsent = container.consentBroker.pending
    val pendingStamp = container.stampBroker.pending
    internal val stampPreferences get() = container.stampPreferences
    var browserStampsEnabled: Boolean
        get() = container.stampBroker.enabled
        set(value) { container.stampBroker.enabled = value }
    var nativeTokensEnabled: Boolean
        get() = container.nativeTokensEnabled
        set(value) { container.nativeTokensEnabled = value }

    /** Written into PDF signatures made in the app without a stamp; a stamp carries its own (Settings). */
    var signatureReason: md.moldsign.core.PdfSignatureReason
        get() = container.stampPreferences.reason
        set(value) { container.stampPreferences.reason = value }

    /** The diagnostic log's switch and file (spec/diagnostics.md §1). */
    val diagnostics get() = container.diagnostics

    /** Fictional cards have no device to report on. */
    val deviceReportAvailable get() = !container.isDemo

    private val _deviceReport = MutableStateFlow<String?>(null)

    /** The report read last in this run of the app. Kept here, not in saved state: it can be long. */
    val deviceReport: StateFlow<String?> = _deviceReport.asStateFlow()

    /**
     * Reads the report about the device in the USB reader (spec/diagnostics.md §2) and puts the app's own line
     * before it; null when no device answered. No PIN and no authentication: the core sends only its probe's
     * commands. A device the app could not read is the one a report is wanted for; else the card in use.
     */
    suspend fun readDeviceReport(): String? {
        if (container.isDemo || _working.value || container.busy.value) return null
        val wallet = container.wallet.value
        val reader = (wallet.cards.firstOrNull { it.problem != null } ?: wallet.selectedCard)?.readerId
        val report = try {
            container.diagnostics.appLine + "\n" +
                container.whileBusy { withContext(Dispatchers.IO) { container.signingService.probeDevice(reader) } }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            md.moldsign.core.DiagnosticLog.shared.record("probe.failed", error)
            null
        }
        _deviceReport.value = report
        return report
    }
    val bridgeRunning = BridgeService.running
    val bridgeStartupFailed = BridgeService.startupFailed

    private val _bridgeNameBlocked = MutableStateFlow(false)
    /**
     * This network does not lead the bridge's name to this phone (AND-17): a site opened in the phone's browser
     * finds no card. The usual cause is DNS Rebind Protection in the router. The in-app browser is not affected.
     */
    val bridgeNameBlocked: StateFlow<Boolean> = _bridgeNameBlocked.asStateFlow()
    private var bridgeNameCheck: kotlinx.coroutines.Job? = null

    /** Asks the system resolver, off the main thread. [fixture]: a fictional answer for captures, without a lookup. */
    fun checkBridgeName(fixture: Boolean? = null) {
        bridgeNameCheck?.cancel()
        if (demoMode || fixture != null) { _bridgeNameBlocked.value = fixture == true; return }
        bridgeNameCheck = viewModelScope.launch {
            val status = withContext(Dispatchers.IO) {
                md.moldsign.core.BridgeNameCheck.run(md.moldsign.app.application.BridgeNameProbe.resolver)
            }
            // Offline says nothing about the router: no notice.
            _bridgeNameBlocked.value = status == md.moldsign.core.BridgeNameCheck.Status.BLOCKED
        }
    }
    val pinVaultAvailable: Boolean get() = !demoMode && container.pinVault.isAvailable()
    val activity: StateFlow<List<ActivityEntry>> = container.activity.entries
    val savedDocuments: StateFlow<List<ActivityEntry>> = container.activity.signedDocuments

    private val _signedResults = MutableStateFlow<List<Pair<String, Uri>>>(emptyList())
    val signedResults = _signedResults.asStateFlow()
    private val signedCertificate = MutableStateFlow<CertificateSummary?>(null)
    fun clearSignedResults() {
        if (working.value) return
        signedCertificate.value = null
        _signedResults.value = emptyList()
    }

    /** Screenshot fixture only; never invokes a card or signing service. [named] replaces the demo's own documents. */
    internal fun previewCompletedResults(named: List<Pair<String, ByteArray>>? = null) {
        if (!md.moldsign.app.DemoMode.supportsResultPreview || !container.isDemo) return
        runJob(busyLight = true) {
            val fixtures = md.moldsign.app.infrastructure.ProtectedFileStore(getApplication())
            if (named != null) _signedResults.value = named.map { (name, bytes) -> name to fixtures.save(name, bytes) }
            else _signedResults.value = container.previewData.completedNames().map { name ->
                val fileName = container.previewData.outputName(name)
                fileName to fixtures.save(fileName, container.previewData.outputBytes())
            }
        }
    }


    /** Screenshot fixture only: fictional details as if their owner had just unlocked them. */
    internal fun previewCardDetails(id: String, document: IdentityDocument) {
        if (md.moldsign.app.DemoMode.supportsResultPreview) unlockSession.cache(id, document, unlockSession.generation.value)
    }

    /** Debug screenshot snapshot. The release source set disables the guard at compile time. */
    internal fun previewVerification(name: String, reports: List<md.moldsign.core.ValidationReport>) {
        if (!md.moldsign.app.DemoMode.supportsResultPreview || !container.isDemo) return
        verifyJob?.cancel()
        val doc = container.previewData.verificationPreview(name)
        val outcome = VerifyOutcome(reports)
        _verifyDoc.value = doc
        _verifyDetached.value = emptyList()
        _verifyOutcome.value = outcome
        _verifiedDocuments.value = listOf(doc to outcome)
    }

    internal fun previewSigningFailure() {
        if (!md.moldsign.app.DemoMode.supportsResultPreview || !container.isDemo) return
        viewModelScope.launch {
            _signItems.first { it.isNotEmpty() }
            _signItems.update { items -> items.mapIndexed { index, item ->
                if (index == 0) item.copy(error = md.moldsign.core.CardError.Network("TSA")) else item
            } }
        }
    }

    private val _signItems = MutableStateFlow<List<SignItem>>(emptyList())
    val signItems: StateFlow<List<SignItem>> = _signItems.asStateFlow()

    // Only public metadata is consulted here. The document reader is started by the
    // optional details sheet, never as part of a signature or by displaying results.
    val signedCardForDetails: StateFlow<String?> = combine(
        signedCertificate, knownCards, savedDetailIds, signItems,
        signCards.map { it.selected.certificate },
    ) { signed, registered, saved, queue, selected ->
        val der = signed?.der ?: return@combine null
        signed.sha1Hex.takeIf { id ->
            !signed.isUsbToken && selected?.isUsbToken != true && queue.isEmpty() && id !in saved && der.contentEquals(selected?.der) &&
                registered.any { it.sha1Hex == id && der.contentEquals(it.der) }
        }
    }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    private var verifyJob: kotlinx.coroutines.Job? = null
    private val _verifiedDocuments = MutableStateFlow<List<Pair<PickedDocument, VerifyOutcome>>>(emptyList())
    val verifiedDocuments = _verifiedDocuments.asStateFlow()

    fun pickMultipleForVerify(uris: List<Uri>) {
        if (demoMode) { pickForVerify(uris.firstOrNull()); return }
        verifyJob?.cancel()
        verifyJob = viewModelScope.launch {
            _verifiedDocuments.value = emptyList()
            _verifyDoc.value = null
            _verifyOutcome.value = null
            for (uri in uris) {
                documents.keepAccess(uri)
                _verifyDoc.value = documents.describe(uri)
                _verifyDetached.value = emptyList()
                _verifyOutcome.value = null
                runVerify(firstRun = true)
            }
        }
    }

    private val _verifyDoc = MutableStateFlow<PickedDocument?>(null)
    val verifyDoc: StateFlow<PickedDocument?> = _verifyDoc.asStateFlow()

    private val _verifyDetached = MutableStateFlow<List<PickedDocument>>(emptyList())
    val verifyDetached: StateFlow<List<PickedDocument>> = _verifyDetached.asStateFlow()

    private val _verifyOutcome = MutableStateFlow<VerifyOutcome?>(null)
    val verifyOutcome: StateFlow<VerifyOutcome?> = _verifyOutcome.asStateFlow()

    private val _message = MutableStateFlow<UiMessage?>(null)
    val message: StateFlow<UiMessage?> = _message.asStateFlow()

    private val _working = MutableStateFlow(false)
    val working: StateFlow<Boolean> = _working.asStateFlow()

    private val showSignEvents = Channel<Unit>(Channel.CONFLATED)

    /** One event per batch of files from the share sheet: the UI goes to the Semnează tab (delivered once, even if late). */
    val showSign: Flow<Unit> = showSignEvents.receiveAsFlow()

    init {
        if (demoMode) seedPreviewDocuments()
        else if (!container.isDemo) {
            directory.reload()
            viewModelScope.launch {
                combine(container.wallet, working, container.busy) { wallet, active, busy ->
                    wallet.readyCards.takeUnless { active || busy }
                }.collect { cards -> if (cards != null) trackCeiInsertion(cards) }
            }
            chooseCard(knownCards.value.firstOrNull { it.sha1Hex == defaultCardId.value })
            viewModelScope.launch {
                defaultCardId.collect { id ->
                    if (!choseAnotherCard) chooseCard(knownCards.value.firstOrNull { it.sha1Hex == id })
                }
            }
            viewModelScope.launch {
                // Old PIN records may precede certificate metadata. Reattach only an exact
                // historical account, never another card with the same name.
                combine(container.wallet.map { it.readyCards }.distinctUntilChanged(), savedPinIds) { cards, pins ->
                    cards to pins
                }.collect { (cards, pins) ->
                    identityChanges.withLock {
                        for (card in cards) {
                            val certificate = card.certificate ?: continue
                            if (!certificate.isUsbToken && certificate.sha1Hex in pins && knownCards.value.none { it.sha1Hex == certificate.sha1Hex } &&
                                certificate.sha1Hex in container.pinVault.accounts.first()) directory.save(certificate)
                        }
                    }
                }
            }
            viewModelScope.launch {
                // A default can change during a card removal, while the reader is busy.
                // Reconcile again on return to idle, without disturbing an active signature.
                combine(container.wallet.map { it.readyCards }.distinctUntilChanged(), defaultCardId,
                    working, container.busy) { _, id, working, busy ->
                    id.takeUnless { working || busy }
                }.collect { id -> if (id != null) selectMatchingReader(id) }
            }
        }
    }

    // ---------------------------------------------------------------- Sign on a computer (PS-09)

    /** Paired computers, the live link and the connection sheet (spec/phone-signer.md). */
    val phoneSigner get() = container.phoneSigner

    /** Nothing is paired, identified or served while the app shows fictional cards. */
    val computerSigningAvailable get() = !container.isDemo

    /** Something this phone can sign with for a computer: a token or card in a reader, or a card known over NFC. */
    data class ComputerChoice(val certificate: CertificateSummary, val reader: WalletCard?, val selected: Boolean)

    val computerChoices: StateFlow<List<ComputerChoice>> = combine(signingMethod, nfcIdentity, container.wallet) { method, nfc, wallet ->
        val usesReader = method == SigningMethod.Reader
        // The session advertises a CEI only to computers that negotiated CEI document signing.
        wallet.cards.filter { it.problem == null }.flatMap { card ->
            card.certificates.filter { it.der != null }.map { certificate ->
                ComputerChoice(certificate, card, usesReader && card.readerId == wallet.selectedCard?.readerId && card.certificate === certificate)
            }
        } + listOfNotNull(nfc?.takeIf { !container.isDemo && nfcAvailable && !it.isUsbToken && it.der != null }?.let { ComputerChoice(it, null, !usesReader) })
    }.stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    fun selectComputerChoice(choice: ComputerChoice) {
        if (_working.value || container.busy.value) return
        val reader = choice.reader
        if (reader == null) { selectSigningMethod(SigningMethod.NFC); return }
        selectSigningMethod(SigningMethod.Reader)
        selectCard(reader.readerId)
        if (reader.choices.isNotEmpty()) selectCertificate(reader, choice.certificate)
    }

    /** The card a paired computer is told about and signs with: the one chosen for signing on this phone. */
    val computerCard: StateFlow<ComputerSigningCard?> = combine(signingMethod, nfcIdentity, container.wallet) { _, _, _ -> currentComputerCard() }
        .stateIn(viewModelScope, SharingStarted.Eagerly, null)

    private fun currentComputerCard(): ComputerSigningCard? = if (container.isDemo) null else when (signingMethod.value) {
        SigningMethod.NFC -> nfcIdentity.value?.takeIf { !it.isUsbToken && it.der != null }?.let { ComputerSigningCard(it, null) }
        SigningMethod.Reader -> container.wallet.value.selectedCard?.let { card ->
            card.certificate?.takeIf { it.der != null }?.let { ComputerSigningCard(it, card.readerId) }
        }
    }

    init {
        container.computerSigning.card = ::currentComputerCard
        container.computerSigning.idle = { !_working.value }
        container.phoneSigner.certificate = { currentComputerCard()?.certificate?.der }
        container.phoneSigner.tokenFamily = { der ->
            currentComputerCard()?.certificate?.takeIf { it.der.contentEquals(der) }?.let {
                if (it.isEPass2003) TokenFamily.EPASS2003 else if (it.isIDPrime) TokenFamily.IDPRIME else null
            }
        }
        container.phoneSigner.sign = container.computerSigning::sign
        container.phoneSigner.previewAvailable = { der -> shareableCard(der) != null }
        viewModelScope.launch {
            // Connected computers hear at once that the phone signs with another card, or with none.
            computerCard.map { it?.certificate?.sha1Hex }.distinctUntilChanged().drop(1).collect { container.phoneSigner.cardChanged() }
        }
        viewModelScope.launch {
            container.computerSigning.failures.collect { (document, error) ->
                container.activity.browser(document, ok = false, errorText(getApplication(), error))
                show(error)
            }
        }
    }

    /** `esemnbun://pair?…` from a scanned connection code. True when it was one, valid or not. */
    fun receivePairingLink(url: String): Boolean = !container.isDemo && container.phoneSigner.receive(url)

    private fun seedPreviewDocuments() {
        _signItems.value = container.previewData.inputs().map(::SignItem)
    }

    fun consumeMessage() {
        _message.value = null
    }

    /** Shows [error]; a diagnostic log that is on notes its code, never its text. */
    private fun show(error: Throwable) {
        AppDiagnostics.shown(error)
        _message.value = UiMessage.Error(error)
    }

    // ---------------------------------------------------------------- card wallet

    fun selectCard(readerId: String) {
        if (_working.value || container.busy.value) return
        signChoice.value = null
        container.selectCard(readerId)
        if (container.isDemo || signingMethod.value != SigningMethod.Reader) return
        val selected = container.wallet.value.selectedCard?.takeIf { it.readerId == readerId } ?: return
        explicitReader = readerId to selected.generation
        // Browsing live reader slots must not quietly re-register a forgotten card.
        selected.certificate?.takeUnless { it.isUsbToken }?.let { card ->
            if (knownCards.value.any { it.sha1Hex == card.sha1Hex && it.der.contentEquals(card.der) })
                applyDefault(card.sha1Hex)
        }
    }

    /** Sign has a temporary carousel selection, independent of the browser and paired computer. */
    internal fun selectSigningCertificate(card: WalletCard, certificate: CertificateSummary) {
        if (_working.value || container.busy.value || container.isDemo || signingMethod.value != SigningMethod.Reader) return
        if (currentSigningCards().selected.reader != card || card.choices.isEmpty() || certificate.der == null) return
        val selected = container.wallet.value.select(card.readerId).selectCertificate(card, certificate).selectedCard ?: return
        if (selected.readerId != card.readerId || selected.generation != card.generation ||
            selected.choices !== card.choices || !selected.isReady) return
        try { certificate.requireSameCard(selected.certificate ?: return) } catch (_: CardError.CardChanged) { return }
        signChoice.value = SigningCard(reader = selected)
    }

    fun selectCertificate(card: WalletCard, certificate: CertificateSummary) {
        if (_working.value || container.busy.value || container.isDemo || signingMethod.value != SigningMethod.Reader) return
        container.selectCertificate(card, certificate)
        val selected = container.wallet.value.selectedCard ?: return
        if (selected.readerId == card.readerId && selected.generation == card.generation && selected.isReady)
            explicitReader = card.readerId to card.generation
    }

    fun rereadCards() = container.rereadCards()

    fun requestUsbPermission(readerId: String?) = container.readerMonitor.requestPermission(readerId)

    // ---------------------------------------------------------------- Semnează

    fun receiveDroppedForSigning(uris: List<Uri>, releasePermission: () -> Unit = {}) {
        if (demoMode) { releasePermission(); seedPreviewDocuments(); return }
        viewModelScope.launch {
            val copies = try { withContext(Dispatchers.IO) { importer.copyShared(uris) } }
            finally { releasePermission() }
            if (copies.isEmpty()) _message.value = UiMessage.Text(R.string.share_unreadable)
            else addForSigning(copies)
        }
    }

    fun addForSigning(uris: List<Uri>) {
        if (demoMode) { seedPreviewDocuments(); return }
        if (uris.isEmpty()) return
        viewModelScope.launch {
            val docs = importer.pick(uris)
            _signItems.update { items -> items + docs.filter { d -> items.none { it.doc.uri == d.uri } }.map(::SignItem) }
        }
    }

    /**
     * Files shared to "Semnează" (SEND / SEND_MULTIPLE). The sender's read grant only lasts while our task lives, so each
     * file is copied into the app's cache first (emptied at process start); the list then works like picked documents.
     */
    fun receiveShared(uris: List<Uri>) {
        if (demoMode) { seedPreviewDocuments(); showSignEvents.trySend(Unit); return }
        viewModelScope.launch {
            val copies = withContext(Dispatchers.IO) { importer.copyShared(uris) }
            if (copies.isEmpty()) {
                _message.value = UiMessage.Text(R.string.share_unreadable)
                return@launch
            }
            addForSigning(copies)
            showSignEvents.trySend(Unit)
        }
    }

    /** "Salvează ca…": copies a signed file to the place the user picked in the system dialog. */
    fun saveCopy(source: Uri?, target: Uri?) {
        if (demoMode && container.activity.entries.value.none {
                it.documentUri == source?.toString() && it.title.startsWith("DEMO-")
            }) return
        source ?: return
        target ?: return
        viewModelScope.launch {
            val ok = withContext(Dispatchers.IO) {
documents.copy(source, target)
            }
            _message.value = UiMessage.Text(if (ok) R.string.copy_saved else R.string.copy_failed)
        }
    }

    fun setFormat(item: SignItem, format: SignFormat) {
        _signItems.update { items -> items.map { if (it.doc.uri == item.doc.uri) it.copy(format = format) else it } }
    }

    fun removeGroup() {
        if (_working.value) return
        _signItems.update { emptyList() }
    }

    fun remove(item: SignItem) {
        _signItems.update { items -> items.filterNot { it.doc.uri == item.doc.uri } }
    }

    /**
     * Signs every listed document with the card selected in the wallet and one PIN entry. The core reads that
     * card's certificate and compares its SHA-1 before the PIN sheet opens (identity guard, docs/09 §3.1b): a
     * swapped card fails with CardError.CardChanged and the wallet is re-read.
     * The format chosen per file goes to the core as is (`SigningService.sign`): a PDF can be PAdES-T or a detached
     * XAdES over its bytes. A Romanian identity card signs the plain forms: the queue is fitted to it first.
     * Each outcome is logged in the activity list.
     * The result is saved by `SignedFileStore` and the activity entry points at it; "Salvează ca…" in Activity copies it elsewhere.
     * NFC collects the same consent first, then binds the public certificate before any PIN command.
     * Both methods use the certificate-keyed biometric vault and delete invalid saved PINs.
     */
    /**
     * The stamp placed on [source] for every PDF of the queue. It is there at once, as chosen: signing fits a stamp
     * made on another document itself (`stampFor`), so nothing waits for the files. Then each row gets the pages
     * its own document has, which is what the row and its editor show; the files are read off the main thread.
     */
    fun setBatchStamp(source: SignItem, stamp: md.moldsign.core.PdfStampPlacement?) {
        // A handwritten signature belongs to one card and one document: it is never spread over the queue.
        if (stamp?.isHandwritten == true) return
        if (_working.value) return
        _signItems.update { list -> md.moldsign.app.application.batchStamps(list, source, stamp) { null } }
        val copied = stamp?.copy(documentSHA256 = null) ?: return
        val others = _signItems.value.filter { it.format == md.moldsign.core.SignFormat.PadesT && it.doc.uri != source.doc.uri }
        if (others.isEmpty()) return
        viewModelScope.launch {
            val counts = withContext(Dispatchers.IO) {
                others.associate { item ->
                    item.doc.uri to runCatching { md.moldsign.core.PdfStampDocument.pageSizes(documentData.document(item.doc).bytes)?.size }.getOrNull()
                }
            }
            // Only a row that still holds this stamp: one edited or removed meanwhile keeps what it was given.
            _signItems.update { list ->
                list.map { item ->
                    val count = counts[item.doc.uri]
                    if (count != null && item.stamp == copied) item.copy(stamp = copied.fitted(count)) else item
                }
            }
        }
    }

    fun setStamp(item: SignItem, stamp: md.moldsign.core.PdfStampPlacement?) {
        if (_working.value) return
        if (stamp?.isHandwritten == true && handwritingOf(currentSigningCards().selected.certificate) == null) return
        _signItems.update { list -> list.map { if (it.doc.uri == item.doc.uri) it.copy(stamp = stamp) else it } }
    }

    fun sign() = signItems(_signItems.value)

    /** Retry only the failed document, with a fresh explicit consent/PIN session. */
    fun retry(item: SignItem) {
        val current = _signItems.value.firstOrNull { it.doc.uri == item.doc.uri && it.error != null } ?: return
        signItems(listOf(current))
    }

    private fun signItems(queued: List<SignItem>) {
        if (queued.isEmpty() || _working.value) return
        clearSignedResults()
        if (container.isDemo && !demoMode) return
        val status = container.status.value
        val selection = currentSigningCards()
        val card = selection.selected.reader
        val certificate = card?.certificate
        // Demo explores both choices through the isolated simulated signing service.
        // It must never open a real NFC session or request a real PIN.
        val nfc = signingMethod.value == SigningMethod.NFC && !container.isDemo
        val selectedNfc = selection.selected.certificate
        if (selection.waitingForCard) {
            _message.value = UiMessage.Text(R.string.home_card_insert)
            return
        }
        if ((!nfc && (card?.isReady != true || certificate == null)) || container.busy.value) {
            _message.value = UiMessage.Status(status)
            return
        }
        if (nfc && !container.nfc.enabled) { _message.value = UiMessage.Text(R.string.nfc_enable); return }
        // What the chosen card cannot make is changed before anything is asked: the queue shows what is signed.
        val chosen = if (nfc) selectedNfc else certificate
        val items = queued.fittedTo(chosen)
        if (items != queued) _signItems.update { list -> list.map { row -> items.firstOrNull { it.doc.uri == row.doc.uri } ?: row } }
        runJob(busyLight = true) {
            var lastSaved: Uri? = null
            var successfulCertificate: md.moldsign.core.CertificateSummary? = null
            var attemptedCertificate = if (nfc) selectedNfc else certificate
            val consent = if (demoMode) Consent { ConsentResult.Cancelled } else container.consentBroker.consent
            val emit: (SignDocuments.Event) -> Unit = { event ->
                val item = event.item
                when (event) {
                    is SignDocuments.Event.Started -> _signItems.update { list ->
                        list.map { if (it.doc.uri == item.doc.uri) it.copy(error = null) else it }
                    }
                    is SignDocuments.Event.Saved -> {
                        successfulCertificate = event.certificate
                        if (!container.isDemo) event.certificate?.let { signed ->
                            if (directory.save(signed) && nfc) {
                                if (signChoice.value != null) signChoice.value = SigningCard(saved = signed)
                                else {
                                    choseAnotherCard = false
                                    chooseCard(signed)
                                }
                            }
                        }
                        container.activity.document(event.name, event.uri, ok = true,
                            // What the card made: a Romanian card's PDF signature has no timestamp.
                            if (demoMode) text(R.string.demo_mode_result)
                            else text(R.string.activity_signed, item.format.label(event.certificate?.isRomanianCEI == true)), signedOutput = true)
                        _signedResults.update { it + (event.name to event.uri) }
                        lastSaved = event.uri
                        _signItems.update { list -> list.filterNot { it.doc.uri == item.doc.uri } }
                    }
                    is SignDocuments.Event.Failed -> {
                        AppDiagnostics.shown(event.error)
                        _signItems.update { list -> list.map { if (it.doc.uri == item.doc.uri) it.copy(error = event.error) else it } }
                        log(item.doc, ok = false, text(R.string.activity_failed, item.format.label(attemptedCertificate?.isRomanianCEI == true),
                            errorText(getApplication(), event.error)))
                    }
                }
            }
            try {
                if (nfc) container.nfcSigning(documentData).execute(items, selectedNfc, { attemptedCertificate = it }, emit)
                else signDocuments.execute(items, card!!.readerId, certificate!!, consent, emit)
                successfulCertificate?.let { cert ->
                    container.consentBroker.afterSuccess(cert)?.let { candidate ->
                        container.offerPinSave(candidate)
                    }
                }
            } catch (error: Exception) {
                if (error.invalidatesSavedPin) attemptedCertificate?.pinAccountId?.let { account ->
                    identityChanges.withLock { deletePin(account) }
                }
                throw error
            } finally { container.consentBroker.discardRemembered() }
            if (!container.isDemo && _signedResults.value.size == items.size && _signItems.value.isEmpty()) {
                signedCertificate.value = successfulCertificate
            }
            // The list of signed documents is the one confirmation. A demo still says that nothing real was signed.
            if (demoMode) lastSaved?.let { _message.value = UiMessage.Saved(R.string.demo_mode_result, it) }
        }
    }

    // ---------------------------------------------------------------- Verifică

    /** A demo preview never opens a supplied file or writes a verification event to history. */
    fun showVerificationSample() {
        if (!demoMode) return
        _verifyDoc.value = container.previewData.verificationInput()
        _verifyDetached.value = emptyList()
        _verifyOutcome.value = VerifyOutcome.Sample
    }

    /** Picking a file verifies it at once (offline, no card, no PIN); the result stays on screen. */
    fun pickForVerify(uri: Uri?) {
        uri ?: return
        if (demoMode) return showVerificationSample()
        documents.keepAccess(uri)
        verifyJob?.cancel()
        verifyJob = viewModelScope.launch {
            _verifyDoc.value = documents.describe(uri)
            _verifyDetached.value = emptyList()
            _verifyOutcome.value = null
            runVerify(firstRun = true)
        }
    }

    /** Android drag grants last only while the drop is active, so copy the URI before releasing the grant. */
    fun receiveDroppedForVerify(uri: Uri, releasePermission: () -> Unit = {}) = receiveDroppedForVerify(listOf(uri), releasePermission)

    fun receiveDroppedForVerify(uris: List<Uri>, releasePermission: () -> Unit = {}) {
        if (demoMode) { releasePermission(); pickForVerify(uris.firstOrNull()); return }
        verifyJob?.cancel()
        verifyJob = viewModelScope.launch {
            val cached = try { withContext(Dispatchers.IO) { uris.mapNotNull { documents.copyToCache(it) } } }
            finally { releasePermission() }
            if (cached.isEmpty()) _message.value = UiMessage.Text(R.string.share_unreadable)
            else pickMultipleForVerify(cached)
        }
    }

    fun clearVerifyResults() {
        verifyJob?.cancel()
        _verifiedDocuments.value = emptyList()
        _verifyDoc.value = null
        _verifyDetached.value = emptyList()
        _verifyOutcome.value = null
    }

    fun removeVerifiedDocument(uri: Uri) {
        _verifiedDocuments.update { entries -> entries.filterNot { it.first.uri == uri } }
        if (_verifyDoc.value?.uri == uri) {
            verifyJob?.cancel()
            _verifyDoc.value = null
            _verifyDetached.value = emptyList()
            _verifyOutcome.value = null
        }
    }

    fun clearVerifyDoc() { _verifyDoc.value?.uri?.let(::removeVerifiedDocument) }

    /** The signed documents a detached XAdES signature refers to (matched by file name); verifies again. */
    fun addVerifyDocuments(uris: List<Uri>) {
        if (demoMode) return
        if (uris.isEmpty() || _verifyDoc.value == null) return
        verifyJob?.cancel()
        verifyJob = viewModelScope.launch {
            val docs = importer.pick(uris)
            _verifyDetached.update { list -> list.filterNot { existing -> docs.any { it.name == existing.name } } + docs.distinctBy { it.name } }
            runVerify(firstRun = false)
        }
    }

    private suspend fun runVerify(firstRun: Boolean) {
        val doc = _verifyDoc.value ?: return
        val before = _verifyOutcome.value
        try {
            val outcome = withContext(Dispatchers.IO) {
                val attached = _verifyDetached.value.map { documentData.document(it) }
                VerifyOutcome(container.signingService.verify(documentData.document(doc), attached))
            }
            _verifyOutcome.value = outcome
            _verifiedDocuments.update { entries -> entries.filterNot { it.first.uri == doc.uri } + (doc to outcome) }
            // one activity entry per file: the first result, or the final one once the missing documents were added
            if (firstRun || (before?.missingDocuments?.isNotEmpty() == true && outcome.missingDocuments.isEmpty())) {
                log(doc, ok = outcome.verdict == Verdict.Valid, text(verifiedActivity(outcome.verdict)))
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            _verifyOutcome.value = null
            log(doc, ok = false, text(R.string.activity_verify_failed, errorText(getApplication(), e)))
            if (_signItems.value.none { it.error === e }) show(e)
        }
    }

    private fun verifiedActivity(verdict: Verdict) = when (verdict) {
        Verdict.Valid -> R.string.activity_verified
        Verdict.Invalid -> R.string.activity_verified_invalid
        Verdict.Unconfirmed -> R.string.activity_verified_unconfirmed
        Verdict.NoSignature -> R.string.activity_verified_none
    }

    // ---------------------------------------------------------------- Activitate

    /** Re-read the current file for the details sheet, without changing Verify or appending history. */
    suspend fun inspectSavedDocument(uri: Uri, detached: List<Uri> = emptyList()): VerifyOutcome =
        if (demoMode) VerifyOutcome.Sample else withContext(Dispatchers.IO) {
            val doc = documents.describe(uri)
            md.moldsign.app.DemoMode.signatureReports(doc.name)?.let { return@withContext VerifyOutcome(it) }
            val companions = detached.map { companion ->
                val described = documents.describe(companion)
                documentData.document(described)
            }
            VerifyOutcome(container.signingService.verify(documentData.document(doc), companions))
        }

    /** Re-checks that every document entry is still reachable (called when the list is shown). */
    fun pruneActivity() {
        container.activity.prune()
    }

    /** "Golește lista", after the confirmation dialog. */
    fun deleteSavedDocuments(entries: List<ActivityEntry>) = viewModelScope.launch {
        val current = savedDocuments.value
        val result = withContext(Dispatchers.IO) {
            deletion.execute(entries, current)
        }
        container.activity.removeSignedDocuments(result.deletedIds)
        if (result.failed) _message.value = UiMessage.Text(R.string.saved_delete_failed)
    }

    suspend fun saveProtectedDocument(name: String, bytes: ByteArray, decrypted: Boolean): Uri = withContext(Dispatchers.IO) {
        val uri = md.moldsign.app.infrastructure.ProtectedFileStore(getApplication()).save(name, bytes)
        container.activity.document(name, uri, ok = true, subtitle = text(if (decrypted) R.string.protect_decrypted else R.string.protect_encrypted),
            protectionOperation = if (decrypted) "decrypt" else "encrypt")
        uri
    }

    fun clearActivity() = container.activity.clear()

    private fun log(doc: PickedDocument, ok: Boolean, subtitle: String) = container.activity.document(doc.name, doc.uri, ok, subtitle)

    private fun text(res: Int, vararg args: Any): String = getApplication<Application>().appString(res, *args)

    /** Keeps read access across restarts so activity entries can be opened later (and pruned when it is revoked). */
    // ---------------------------------------------------------------- Browser / Card

    fun setBridge(enabled: Boolean) {
        val ctx = getApplication<Application>()
        if (enabled && !container.isDemo) BridgeService.start(ctx) else BridgeService.stop(ctx)
    }

    override fun onCleared() {
        // No screen is left to ask the owner: computers are answered "busy" and told about no card.
        container.phoneSigner.sign = null
        container.phoneSigner.previewAvailable = null
        unlockSession.close()
        container.phoneSigner.certificate = { null }
        container.phoneSigner.tokenFamily = { null }
        container.computerSigning.card = { null }
        container.computerSigning.idle = { false }
        container.nfc.cancel()
        container.consentBroker.cancelPending()
        container.consentBroker.discardRemembered()
        container.discardPendingPinSave()
        super.onCleared()
    }

    private fun runJob(busyLight: Boolean, block: suspend () -> Unit) {
        if (_working.value) return
        _working.value = true
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) {
                    if (busyLight) container.whileBusy { block() } else block()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: CardError.Cancelled) {
                // silent (docs/09 §3.3)
            } catch (e: CardError.CardChanged) {
                // Another card is in the reader now: nothing was sent to it; show who is there and let the user retry.
                if (_signItems.value.none { it.error === e }) show(e)
                if (signingMethod.value == SigningMethod.Reader) container.rereadCards()
            } catch (e: CardError) {
                Log.w(TAG, "card operation failed: ${AppDiagnostics.code(e)}")
                if (_signItems.value.none { it.error === e }) show(e)
            } catch (e: NotImplementedError) {
                if (_signItems.value.none { it.error === e }) show(e)
            } catch (e: Exception) {
                if (signingMethod.value == SigningMethod.NFC) Log.w(TAG, "NFC operation failed: ${e.javaClass.simpleName}")
                else Log.w(TAG, "operation failed: ${AppDiagnostics.code(e)}")
                if (_signItems.value.none { it.error === e }) show(e)
            } finally {
                _working.value = false
            }
        }
    }

    companion object {
        private const val TAG = "MoldSign"


    }
}
