package md.moldsign.app.nfc

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import md.moldsign.core.*

/** Public browser identity survives RF removal. Every request opens a fresh, bound NFC session. */
class NfcBrowserCoordinator(private val controller: NfcSigningController, context: android.content.Context) {
    private val identity = MutableStateFlow<CertificateSummary?>(null)
    val certificate = identity.asStateFlow()
    private val preferences = context.getSharedPreferences("browser_authentication", android.content.Context.MODE_PRIVATE)
    private val method = MutableStateFlow(controller.available && preferences.getBoolean("nfc", true))
    val enabled = method.asStateFlow()
    fun setEnabled(nfc: Boolean) {
        method.value = nfc && controller.available
        preferences.edit().putBoolean("nfc", method.value).apply()
    }
    // Websites and paired computers are served by Moldovan cards only: a Romanian identity card is never offered to them.
    private val CertificateSummary.servesBrowsers get() = !isUsbToken && !isRomanianCEI
    fun seed(certificate: CertificateSummary?) { identity.compareAndSet(null, certificate?.takeIf { it.servesBrowsers }) }
    /** A Romanian card chosen for signing documents changes nothing here: the browser keeps its Moldovan card. */
    fun choose(certificate: CertificateSummary?) {
        if (certificate == null || certificate.servesBrowsers) identity.value = certificate
    }

    fun forget(id: String) { identity.update { it?.takeUnless { card -> card.sha1Hex == id } } }

    fun select(certificate: CertificateSummary?) {
        if (certificate != null && !certificate.servesBrowsers) return
        choose(certificate)
        setEnabled(true)
    }
    fun cards(): List<BridgeCard> = if (enabled.value && controller.available)
        identity.value?.let { listOf(BridgeCard("nfc:${it.sha1Hex}", it)) } ?: emptyList() else emptyList()

    fun identify() {
        controller.open().use { session ->
            try {
                val certificate = ContactlessCertificateReader.readIdentity(session, null)
                select(certificate)
            }
            catch (error: Throwable) { session.failure(error); throw error }
        }
    }

    fun sign(card: BridgeCard, request: ConsentRequest, consent: Consent,
             fallback: SigningService, operation: (SigningService, Consent) -> SignResult): SignResult {
        if (!card.readerId.startsWith("nfc:")) {
            if (enabled.value) throw CardError.Cancelled()
            return operation(fallback, consent)
        }
        if (!card.certificate.servesBrowsers || !enabled.value || identity.value?.sha1Hex != card.certificate.sha1Hex) throw CardError.Cancelled()
        card.certificate.requireSameCard(request.certificate)
        val answer = consent.obtain(request)
        val pin = (answer as? ConsentResult.Pin)?.pin ?: throw CardError.Cancelled()
        try {
            if (!enabled.value) throw CardError.Cancelled()
            controller.open().use { session ->
                try {
                    val summary = ContactlessCertificateReader.readIdentity(session, card.der)
                    session.identified()
                    val service = CardSigningService(TransportProvider { session },
                        MutableStateFlow(ReaderState.CardPresent("NFC")), chainDer = ChainCerts.chain,
                        onCardSignature = session::cardSigned, onProgress = session::step, nativeTokens = { false })
                    val authorized = Consent { live ->
                        if (live.certificate.der?.contentEquals(card.der) != true)
                            throw CardError.CardChanged(summary.sha1Hex, live.certificate.sha1Hex)
                        ConsentResult.Pin(pin.copyOf())
                    }
                    return operation(service, authorized)
                } catch (error: Throwable) { session.failure(error); throw error }
            }
        } finally { pin.fill('\u0000') }
    }
}
