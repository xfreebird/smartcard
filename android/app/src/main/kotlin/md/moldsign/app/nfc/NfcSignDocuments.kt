package md.moldsign.app.nfc

import md.moldsign.app.application.*
import md.moldsign.core.*
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * PIN first; then one uninterrupted ISO-DEP connection for the public identity and every document of the
 * batch. The card is released with the last document's signature, before its timestamp is fetched.
 */
class NfcSignDocuments(private val controller: NfcSigningController, private val broker: ConsentBroker,
    private val data: DocumentDataProvider, private val outputs: DocumentOutputStore,
    /** Tests replace the signers to stay off the network. */
    private val pades: PadesSigner = PadesCmsSigner(MdTrustServices()),
    private val xades: XadesSigner = XadesDocumentSigner(MdTrustServices()),
    /** The reason from Settings, read once per batch. */
    private val reason: () -> PdfSignatureReason = { PdfSignatureReason.Standard }) {
    fun execute(items: List<SignItem>, selected: CertificateSummary?,
        identified: (CertificateSummary) -> Unit, emit: (SignDocuments.Event) -> Unit) {
        if (selected?.isUsbToken == true) throw CardError.NoCard()
        // Read inputs before collecting a PIN or enabling the antenna.
        val inputs = items.map { data.document(it.doc) }
        val reason = reason()
        val answer = broker.obtainPin(PinRequest(null, items.map { it.doc.name },
            items.map { it.format.label }.distinct().joinToString(" · "), selected))
        val pin = (answer as? ConsentResult.Pin)?.pin ?: throw CardError.Cancelled()
        val expected = selected?.der?.copyOf()
        if (selected != null && expected == null) { pin.fill('\u0000'); throw CardError.Protocol("Missing selected certificate") }
        var session: NfcSigningController.Session? = null
        var card: CertificateSummary? = null
        try {
            items.zip(inputs).forEachIndexed { index, (item, input) ->
                emit(SignDocuments.Event.Started(item))
                try {
                    val live = session ?: controller.open().also { session = it }
                    try {
                        // The card is identified once: later documents use the same, never closed, connection.
                        val summary = card ?: ContactlessCertificateReader.readIdentity(live, expected).also {
                            card = it
                            identified(it)
                            live.identified()
                        }
                        val certificate = requireNotNull(summary.der)
                        val last = index == items.lastIndex
                        val service = CardSigningService(TransportProvider { live.shared() },
                            MutableStateFlow(ReaderState.CardPresent("NFC")), pades, xades, chainDer = ChainCerts.chain,
                            onCardSignature = { if (last) live.cardSigned() else live.cardSignedMoreFollow(index + 1, items.size) },
                            onProgress = live::step, nativeTokens = { false })
                        val consent = Consent { request ->
                            if (!request.certificate.der!!.contentEquals(certificate)) throw CardError.CardChanged(summary.sha1Hex, request.certificate.sha1Hex)
                            ConsentResult.Pin(pin.copyOf())
                        }
                        // The core reads the certificate again on the card and compares it before VERIFY.
                        val result = service.signItem(input, item, reason, consent, null, summary.sha1Hex)
                        val name = SignFormat.outputName(item.doc.name, item.format)
                        val uri = outputs.save(name, if (item.format.xadesLevel == null) "application/pdf" else "application/xml", result.output)
                        live.documentSaved(last)
                        emit(SignDocuments.Event.Saved(item, name, uri, result.certificate))
                    } catch (error: Throwable) { live.failure(error); throw error }
                } catch (error: Exception) {
                    if (error !is CardError.Cancelled && error !is kotlinx.coroutines.CancellationException)
                        emit(SignDocuments.Event.Failed(item, error))
                    throw error // No automatic authentication/PIN retry, including later batch documents.
                }
            }
        } finally {
            pin.fill('\u0000')
            session?.close()
        }
    }
}
