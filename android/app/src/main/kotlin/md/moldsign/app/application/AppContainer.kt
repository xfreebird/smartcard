package md.moldsign.app.application

import md.moldsign.app.R
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.infrastructure.ActivityLog
import md.moldsign.app.infrastructure.ProtectedFileStore
import md.moldsign.app.infrastructure.SignedFileStore
import md.moldsign.app.infrastructure.UsbReaderGateway
import md.moldsign.app.infrastructure.demo.DemoReaderGateway
import md.moldsign.app.infrastructure.demo.DemoSigningService
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive

import android.app.Application
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import md.moldsign.app.phonesigner.AndroidPhoneSignerPeripheral
import md.moldsign.app.phonesigner.ComputerSigning
import md.moldsign.app.phonesigner.PhoneSignerDeviceName
import md.moldsign.app.phonesigner.PhoneSignerKeyStore
import md.moldsign.app.phonesigner.PhoneSignerPhone
import md.moldsign.app.phonesigner.PhoneSignerRadioFactory
import md.moldsign.app.pin.PinVault
import md.moldsign.app.presentation.appString
import md.moldsign.core.BridgeCard
import md.moldsign.core.CardError
import md.moldsign.core.CardSigningService
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ChainCerts
import md.moldsign.core.MdTrustServices
import md.moldsign.core.PadesCmsSigner
import md.moldsign.core.PinChangeError
import md.moldsign.core.ReaderSlot
import md.moldsign.core.SigningService
import md.moldsign.core.StatusLight
import md.moldsign.core.WalletCard
import md.moldsign.core.WalletState
import md.moldsign.core.XadesDocumentSigner
import md.moldsign.core.phonesigner.PhoneSignerFailure
import md.moldsign.core.phonesigner.PhoneSignerFailureCode
import java.util.concurrent.atomic.AtomicInteger

/** What the status light shows (docs/10 §0.1): the light plus the wallet it was computed from (for its text). */
data class AppStatus(val light: StatusLight, val wallet: WalletState, val busy: Boolean)

/** Manual DI: one instance of every app service (docs/09 §1 "App services"). */
class AppContainer(
    val app: Application,
    val userDemoMode: Boolean = false,
    signingFactory: ((ReaderGateway) -> SigningService)? = null,
    readerFactory: (Application, CoroutineScope) -> ReaderGateway = ::UsbReaderGateway,
    val previewData: PreviewDataProvider = md.moldsign.app.infrastructure.demo.DemoDataProvider(),
    demoSigningFactory: (() -> SigningService)? = null,
    nfcFactory: (Application) -> md.moldsign.app.nfc.NfcSigningController = { md.moldsign.app.nfc.NfcSigningController(it) },
    phoneSignerStore: (Application) -> PhoneSignerKeyStore = { PhoneSignerKeyStore(it) },
    phoneSignerRadio: (Application) -> PhoneSignerRadioFactory = { app ->
        { availabilityChanged, accepted -> AndroidPhoneSignerPeripheral(app, availabilityChanged, accepted) }
    },
    /** Timestamps and revocation data. Tests answer in place of the public services. */
    trustServices: () -> md.moldsign.core.TrustServices = { MdTrustServices() },
    /** Where the access numbers of saved Romanian cards are kept. Tests seal with a key in memory. */
    accessNumberStore: (Application) -> md.moldsign.app.pin.CardAccessNumbers = { md.moldsign.app.pin.CardAccessNumbers(it) },
) {
    private val nativeTokenPreferences = md.moldsign.app.infrastructure.NativeTokenPreferences(app)
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    val readerMonitor: ReaderGateway = if (userDemoMode) DemoReaderGateway() else readerFactory(app, scope)
    val pinVault = PinVault(app)
    val consentBroker = ConsentBroker(pinVault::authorizeSave)
    internal val pendingPinSave = MutableStateFlow<PinToSave?>(null)
    private val pinSaveLock = Any()

    fun offerPinSave(candidate: PinToSave) = synchronized(pinSaveLock) {
        val account = candidate.certificate.pinAccountId
        if (isDemo || !scope.isActive || account == null || !candidate.approval(account)) { candidate.pin.fill('\u0000'); return@synchronized }
        if (pendingPinSave.value === candidate) return@synchronized
        pendingPinSave.value?.pin?.fill('\u0000')
        pendingPinSave.value = candidate
    }

    internal fun discardPendingPinSave() = synchronized(pinSaveLock) {
        pendingPinSave.value?.pin?.fill('\u0000')
        pendingPinSave.value = null
    }
    val stampBroker = StampBroker(app)
    val stampPreferences = StampPreferences(app)
    val diagnostics = AppDiagnostics(app)
    val identityVault = md.moldsign.app.pin.IdentityVault(app)
    val savedCardIdentities by lazy { md.moldsign.app.pin.SavedCardIdentities(app) }

    /**
     * The card access number of a saved Romanian identity card, kept on this device after the card accepted it
     * over NFC (spec/country-profiles.md). Only for a card that is saved here; forgotten when the card refuses it.
     */
    private val keptAccessNumbers = accessNumberStore(app)
    val accessNumbers = object : md.moldsign.app.nfc.AccessNumberBook {
        override fun number(certificate: ByteArray): String? = if (isDemo) null else keptAccessNumbers.number(certificate)
        override fun accepted(number: String, certificate: CertificateSummary) {
            val der = certificate.der ?: return
            if (!isDemo && savedCardIdentities.cards.value.any { der.contentEquals(it.der) }) keptAccessNumbers.save(number, der)
        }
        override fun rejected(certificate: ByteArray) = keptAccessNumbers.forget(certificate)
    }
    val nfc = nfcFactory(app)
    val browserNfc = md.moldsign.app.nfc.NfcBrowserCoordinator(nfc, app).also { browser ->
        // A browser service may start before MainActivity. Seed the same public selection.
        if (!userDemoMode) browser.seed(savedCardIdentities.cards.value.firstOrNull {
            it.sha1Hex == savedCardIdentities.defaultCardId.value
        })
    }
    val activity = ActivityLog(app, scope, if (userDemoMode) "demo-activity" else "activity")
    val signedFiles = SignedFileStore(app)

    /**
     * Both modes execute the same batch policy; demo persistence accepts only provider-owned sample bytes. Demo
     * outputs stay in app-private storage: the DEMO files never join real signed documents in Downloads/eSemnBun.
     */
    fun signingWorkflow(data: DocumentDataProvider): SignDocuments = if (userDemoMode) {
        SignDocuments(signingService, previewData,
            DocumentOutputStore { name, _, _ -> ProtectedFileStore(app).save(name, previewData.outputBytes()) },
            outputName = { previewData.outputName(it.doc.name) })
    } else SignDocuments(signingService, data, signedFiles, reason = { stampPreferences.reason })

    private val trust = trustServices()

    /** Documents over NFC: the same signers, reason and timestamp service as for a card in a reader. */
    internal fun nfcSigning(data: DocumentDataProvider) = md.moldsign.app.nfc.NfcSignDocuments(nfc, consentBroker, data, signedFiles,
        PadesCmsSigner(trust), XadesDocumentSigner(trust), reason = { stampPreferences.reason }, numbers = accessNumbers)

    /** Never log keys, PINs or SM payloads here (F-06 / SEC-04): CosmoXCard only emits step names. */
    val signingService: SigningService = if (userDemoMode) demoSigningFactory?.invoke() ?: DemoSigningService() else signingFactory?.invoke(readerMonitor) ?: CardSigningService(
        transports = readerMonitor.transportProvider,
        readerState = readerMonitor.state,
        pades = PadesCmsSigner(trust),
        xades = XadesDocumentSigner(trust),
        chainDer = ChainCerts.chain,
        log = { Log.d(TAG, it) },
        nativeTokens = { nativeTokensEnabled },
        // Unsupported recognized profiles must not receive eID commands.
        experimentalTokens = { true },
    )

    /** Installed by the active bridge for the lifetime of its in-memory portal batches. */
    @Volatile internal var forgetBrowserPin: ((String) -> Unit)? = null
    @Volatile private var changingPin = false

    /**
     * Changes the PIN of a card in a reader. Fictional cards, those of demo mode and those of a debug preview alike,
     * show the steps and send nothing: a preview keeps the real signing service, which must never see their readers.
     */
    fun changeCardPin(current: CharArray, new: CharArray, selected: WalletCard,
                      progress: (md.moldsign.core.PinChangeStep) -> Unit): md.moldsign.core.CardPinStatus? {
        val service = if (isDemo && !userDemoMode) DemoSigningService() else signingService
        fun invalidateBatches() {
            if (isDemo) return
            val id = selected.certificate?.sha1Hex ?: return
            computerSigning.forgetBatch(id)
            forgetBrowserPin?.invoke(id)
        }
        return try {
            service.changePin(current, new, selected, progress).also { invalidateBatches() }
        } catch (error: PinChangeError) {
            if (error.mainPinMayHaveChanged) invalidateBatches()
            throw error
        }
    }

    /** PIN change of a USB token in a reader of this phone. Never through NFC, a browser or a computer. */
    val tokenPins = TokenPinChanger(this)

    /** Stable native ePass2003/IDPrime support, independent of other experimental profiles. */
    var nativeTokensEnabled: Boolean
        get() = nativeTokenPreferences.enabled
        set(value) {
            nativeTokenPreferences.enabled = value
            if (!isDemo) rereadCards()
        }

    private val _wallet = MutableStateFlow(WalletState())

    /**
     * "Sign on a computer" (spec/phone-signer.md, PS-09): the paired computers and the Bluetooth link. It serves only
     * while the activity is on screen, and never in demo mode.
     */
    val phoneSigner = PhoneSignerPhone(phoneSignerStore(app), scope, { PhoneSignerDeviceName.of(app) }, phoneSignerRadio(app))

    /** Approval, PIN and card for a paired computer's request; the screen's model says which card signs. */
    val computerSigning = ComputerSigning(consentBroker, nfc, signingService, numbers = accessNumbers,
        whileBusy = { job ->
            whileBusy {
                // A PIN change may have started after the computer's initial idle check.
                if (changingPin) throw PhoneSignerFailure(PhoneSignerFailureCode.Busy)
                job()
            }
        }, isBusy = { _busy.value },
        signed = { document, computer ->
            activity.browser(document, ok = true, app.appString(R.string.computer_activity_signed, computer))
        },
        wrongPin = { id -> scope.launch { pinVault.delete(id) } },
        rememberCard = { if (!isDemo) savedCardIdentities.save(it) }, savePin = ::offerPinSave)

    /** The activity came to the screen or left it: computers are served only in between. */
    fun setComputerSigningActive(active: Boolean) {
        if (!active) computerSigning.forgetBatch()
        phoneSigner.setForeground(active && !isDemo)
    }

    /** Readers, inserted cards (one per reader, with a generation) and the card used for signing (docs/09 §3.1b). */
    val wallet: StateFlow<WalletState> = _wallet.asStateFlow()

    private val _busy = MutableStateFlow(false)
    private val busyJobs = AtomicInteger(0)

    /** A signature (from the app or a browser request) is running: the blue light. */
    val busy: StateFlow<Boolean> = _busy.asStateFlow()

    /** The activity is on screen: bridge requests then use the PIN sheet directly, without a heads-up notification. */
    @Volatile var inForeground = false

    val status: StateFlow<AppStatus> = combine(_wallet, _busy) { w, b -> AppStatus(w.light(b), w, b) }
        .stateIn(scope, SharingStarted.Eagerly, AppStatus(StatusLight.Idle, WalletState(), busy = false))

    /** PIN-less certificate read of one card. The debug demo mode swaps it for fake cards. */
    @Volatile private var certificateSource: (WalletCard) -> List<CertificateSummary> = { signingService.certificates(it.readerId) }

    @Volatile private var followMonitor = true

    fun start() {
        activity.prune()
        // Copies of files shared to "Semnează" (AND-07) only live for one session.
        if (!userDemoMode) scope.launch(Dispatchers.IO) { SharedDocumentSession.removeEarlierSessions(app.cacheDir) }
        readerMonitor.start()
        scope.launch { readerMonitor.readers.collect { if (followMonitor) apply(it) } }
    }

    /**
     * Reconciles the wallet with the monitor (Apple `AppModel.apply`): a card whose generation is unchanged keeps
     * its certificate; a new card or generation is read once, PIN-less, so the UI greets the holder (docs/09 §3.7).
     * Never retried in a loop (6985 trap, R-07): only a new generation or "Recitește cardul" reads again.
     */
    private var pendingSnapshot: List<ReaderSlot>? = null
    private fun apply(snapshot: List<ReaderSlot>) {
        if (_busy.value) { pendingSnapshot = snapshot; return }
        var toRead = emptyList<WalletCard>()
        _wallet.update { w -> w.reconcile(snapshot).also { toRead = it.toRead }.state }
        toRead.forEach(::readCertificate)
    }

    /** Readers whose certificate is being read. */
    private val reading: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()

    private fun readCertificate(card: WalletCard) = scope.launch(Dispatchers.IO) {
        reading += card.readerId
        // The card says which card it is: the signing service reads a Romanian identity card as it reads any other.
        val result = try { runCatching { certificateSource(card) } } finally { reading -= card.readerId }
        result.exceptionOrNull()?.let { Log.w(TAG, "certificate read failed: ${it.javaClass.simpleName}") }
        // Ignored by WalletState when the card was removed or replaced meanwhile (generation check).
        _wallet.update { w -> result.fold({ w.withCertificates(card, it) }, { w.withProblem(card, it) }) }
    }

    private var readerRecovery: Job? = null

    /**
     * Back on screen: find a token or reader that lost power while the phone was locked, and repeat a public
     * certificate read that got no answer meanwhile. Three attempts, since a reader can take seconds to return. Never
     * during an operation, never with a PIN; a card that did answer, with a refusal too, is not asked again (R-07).
     */
    fun recoverReaders() {
        readerRecovery?.cancel()
        if (isDemo) return
        readerRecovery = scope.launch {
            for (wait in listOf(0L, 1_000L, 3_000L)) {
                delay(wait)
                if (isDemo) return@launch
                if (_busy.value) continue
                val silent = _wallet.value.cards.filter { it.problem.gotNoAnswer }
                if (wait > 0 && silent.isEmpty() && _wallet.value.cards.any { it.certificates.isNotEmpty() }) return@launch
                readerMonitor.recover()
                silent.filter { it.readerId !in reading }.forEach(::readCertificate)
            }
        }
    }

    fun pauseReaderRecovery() { readerRecovery?.cancel() }

    private val Throwable?.gotNoAnswer: Boolean
        get() = this is CardError.CardNotResponding || this is CardError.NoCard || this is CardError.NoReader

    /** "Recitește cardul": forget what is known about the inserted cards and read them again. */
    fun rereadCards() {
        var toRead = emptyList<WalletCard>()
        _wallet.update { w -> w.forgetCertificates().also { toRead = it.toRead }.state }
        toRead.forEach(::readCertificate)
    }

    fun selectCard(readerId: String) {
        _wallet.update { it.select(readerId) }
    }

    fun selectCertificate(card: WalletCard, certificate: CertificateSummary) {
        _wallet.update { it.selectCertificate(card, certificate) }
    }

    /** Runs a card job with the blue status light on. */
    suspend fun <T> whileBusy(block: suspend () -> T): T {
        beginBusy()
        try {
            return block()
        } finally {
            endBusy()
        }
    }

    @Synchronized fun beginBusy() {
        busyJobs.incrementAndGet()
        _busy.value = true
    }

    /** Reserve an idle reader before dispatching a PIN change to the card worker. */
    @Synchronized internal fun tryBeginPinChange(): Boolean {
        if (busyJobs.get() != 0) return false
        changingPin = true
        beginBusy()
        return true
    }

    internal fun endPinChange() {
        changingPin = false
        endBusy()
    }

    fun endBusy() {
        _busy.value = busyJobs.decrementAndGet() > 0
        if (!_busy.value) pendingSnapshot?.let { pendingSnapshot = null; apply(it) }
    }

    /**
     * The cards a browser may sign with: every ready card whose certificate DER is known (not the demo cards). A
     * Romanian identity card is never listed to a portal; the Moldovan cards beside it are served as always.
     */
    fun bridgeCards(): List<BridgeCard> {
        if (isDemo || changingPin) return emptyList()
        if (browserNfc.enabled.value) return browserNfc.cards()
        val wallet = _wallet.value
        val selected = wallet.selectedCard?.readerId
        return wallet.cards.sortedByDescending { it.readerId == selected }.flatMap { card ->
            card.certificates.mapNotNull { certificate ->
                if (certificate.der == null || certificate.isRomanianCEI) null else BridgeCard(card.readerId, certificate)
            }
        }
    }

    /**
     * Debug demo mode only (`src/debug/.../DemoMode.kt`; release builds ship a no-op): stops following the USB
     * monitor and shows [state]; "Recitește cardul" then reads through [source].
     */
    @Volatile var isDemo = userDemoMode
        private set

    internal var demoSavedCards: List<CertificateSummary> = emptyList()
        private set

    /** Fictional tokens with a "saved" PIN for a debug preview. Null outside one: the real vault is shown. */
    internal val demoSavedTokens = MutableStateFlow<List<CertificateSummary>?>(null)

    internal fun showDemo(state: WalletState, saved: List<CertificateSummary> = emptyList(),
                          savedTokens: List<CertificateSummary> = emptyList(),
                          source: (WalletCard) -> CertificateSummary) {
        isDemo = true
        demoSavedCards = saved
        demoSavedTokens.value = savedTokens
        setComputerSigningActive(false)
        readerMonitor.stop()
        followMonitor = false
        certificateSource = { listOf(source(it)) }
        _wallet.value = state
    }

    fun stop() {
        setComputerSigningActive(false)
        nfc.cancel()
        consentBroker.discardRemembered()
        discardPendingPinSave()
        consentBroker.cancelPending()
        stampBroker.cancelPending()
        readerMonitor.stop()
        followMonitor = false
        scope.cancel()
    }

    private companion object {
        const val TAG = "MoldSign"
    }
}
