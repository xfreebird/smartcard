package md.moldsign.app.nfc

import md.moldsign.app.application.*
import md.moldsign.core.*
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * The card access numbers of saved Romanian identity cards, as signing over NFC uses them: the number kept for
 * a card, a number the card accepted (kept from then on, with the saved card), a number the card refused.
 */
interface AccessNumberBook {
    fun number(certificate: ByteArray): String?
    fun accepted(number: String, certificate: CertificateSummary)
    fun rejected(certificate: ByteArray)
}

/**
 * PIN first; then one uninterrupted ISO-DEP connection for the public identity and every document of the
 * batch. The card is released with the last document's signature, before its timestamp is fetched. A Romanian
 * identity card's signatures have no timestamp: nothing is fetched for them.
 *
 * The card says which card it is (spec/country-profiles.md). A Moldovan card is read as before. A Romanian
 * identity card is opened with its access number and signs the whole batch over that one protected channel.
 * When a card nobody had named turns out to be Romanian, the scan ends before anything secret was sent, the PIN
 * sheet returns with a row for the access number, and the card is presented once more.
 */
class NfcSignDocuments(private val controller: NfcSigningController, private val broker: ConsentBroker,
    private val data: DocumentDataProvider, private val outputs: DocumentOutputStore,
    /** Tests replace the signers to stay off the network. */
    private val pades: PadesSigner = PadesCmsSigner(MdTrustServices()),
    private val xades: XadesSigner = XadesDocumentSigner(MdTrustServices()),
    /** The reason from Settings, read once per batch. */
    private val reason: () -> PdfSignatureReason = { PdfSignatureReason.Standard },
    private val numbers: AccessNumberBook? = null) {

    /** A card that was not expected to be Romanian said that it is. Not an error of any document. */
    private class RomanianCardAnnounced : Exception()

    fun execute(items: List<SignItem>, selected: CertificateSummary?,
        identified: (CertificateSummary) -> Unit, emit: (SignDocuments.Event) -> Unit) {
        if (selected?.isUsbToken == true) throw CardError.NoCard()
        // Read inputs before collecting a PIN or enabling the antenna.
        val inputs = items.map { data.document(it.doc) }
        val reason = reason()
        val expected = selected?.der?.copyOf()
        val names = items.map { it.doc.name }
        var announced = false
        var carried: CharArray? = null
        var remember = false
        try {
            // At most twice: the second time only after a card announced itself, and then with its access number.
            repeat(2) {
                val romanian = selected?.isRomanianCEI == true || announced
                val queue = if (romanian) items.map { it.fitted(true, expected) } else items
                val kept = if (romanian && expected != null) numbers?.number(expected) else null
                val entry = broker.obtainEntry(PinRequest(null, names, queue.map { it.format.label(romanian) }.distinct().joinToString(" · "),
                    selected, expectsRomanianCard = announced, asksAccessNumber = romanian && kept == null), carried, remember)
                    ?: throw CardError.Cancelled()
                carried?.fill('\u0000')
                carried = null
                try {
                    if (selected != null && expected == null) throw CardError.Protocol("Missing selected certificate")
                    present(items, inputs, reason, selected, expected, entry.pin, entry.accessNumber ?: kept,
                        romanian, typed = entry.accessNumber != null, identified, emit)
                    return
                } catch (_: RomanianCardAnnounced) {
                    // Nothing of the first sheet is kept but the PIN the person typed, if it can be a CEI's, and
                    // the wish to remember it. What is remembered in the end is the PIN the card accepts.
                    remember = broker.remembers()
                    broker.discardRemembered()
                    announced = true
                    carried = if (RomanianCEI.acceptsPin(entry.pin)) entry.pin.copyOf() else null
                } finally { entry.pin.fill('\u0000') }
            }
            // The card asked for its number twice. Nothing is tried a third time.
            throw RomanianCeiError.AccessNumberRequired()
        } finally { carried?.fill('\u0000') }
    }

    private fun present(items: List<SignItem>, inputs: List<Document>, reason: PdfSignatureReason,
        selected: CertificateSummary?, expected: ByteArray?, pin: CharArray, number: String?, romanian: Boolean, typed: Boolean,
        identified: (CertificateSummary) -> Unit, emit: (SignDocuments.Event) -> Unit) {
        var session: NfcSigningController.Session? = null
        var card: ContactlessEid.Card? = null
        var kept = false
        try {
            items.indices.forEach { index ->
                emit(SignDocuments.Event.Started(items[index]))
                var item = items[index]
                try {
                    val live = session ?: controller.open().also { session = it }
                    try {
                        // The card is identified once: later documents use the same, never closed, connection.
                        val tapped = card ?: identify(live, selected, expected, number, romanian).also {
                            card = it
                            identified(it.certificate)
                            live.identified()
                        }
                        val summary = tapped.certificate
                        val certificate = requireNotNull(summary.der)
                        item = item.fittedTo(summary)
                        val last = index == items.lastIndex
                        // A Romanian card keeps its protected channel between documents; its close is not the end.
                        val transport = if (tapped.session != null) tapped.transport else live.shared()
                        val service = CardSigningService(TransportProvider { transport },
                            MutableStateFlow(ReaderState.CardPresent("NFC")), pades, xades, chainDer = ChainCerts.chain,
                            onCardSignature = { if (last) live.cardSigned() else live.cardSignedMoreFollow(index + 1, items.size) },
                            onProgress = live::step, nativeTokens = { false })
                        val consent = Consent { request ->
                            if (!request.certificate.der!!.contentEquals(certificate)) throw CardError.CardChanged(summary.sha1Hex, request.certificate.sha1Hex)
                            ConsentResult.Pin(pin.copyOf())
                        }
                        // The core reads the certificate again on the card and compares it before VERIFY.
                        val result = service.signItem(inputs[index], item, reason, consent, null, summary.sha1Hex)
                        val name = SignFormat.outputName(item.doc.name, item.format)
                        val uri = outputs.save(name, if (item.format.xadesLevel == null) "application/pdf" else "application/xml", result.output)
                        live.documentSaved(last)
                        emit(SignDocuments.Event.Saved(item, name, uri, result.certificate))
                        // The number opened this card and the card signed: from now on only the PIN is asked for.
                        if (typed && !kept && summary.isRomanianCEI && number != null) { kept = true; numbers?.accepted(number, summary) }
                    } catch (announced: RomanianCardAnnounced) {
                        live.romanianCardAnnounced()
                        throw announced
                    } catch (error: Throwable) { live.failure(error); throw error }
                } catch (announced: RomanianCardAnnounced) {
                    throw announced
                } catch (error: Exception) {
                    // A number the card refuses is not kept: it is asked for again with the next signature.
                    if (error is RomanianCeiError.AccessNumberRejected || error is RomanianCeiError.AccessNumberRequired)
                        (card?.certificate?.der ?: expected)?.let { numbers?.rejected(it) }
                    if (error !is CardError.Cancelled && error !is kotlinx.coroutines.CancellationException)
                        emit(SignDocuments.Event.Failed(item, error))
                    throw error // No automatic authentication/PIN retry, including later batch documents.
                }
            }
        } finally {
            card?.session?.end()
            session?.close()
        }
    }

    /**
     * Which card this is, before any PIN: the Moldovan card's public certificate, or a Romanian card opened with
     * its access number. The certificate of a chosen identity must be exactly the one on the card.
     */
    private fun identify(live: NfcSigningController.Session, selected: CertificateSummary?, expected: ByteArray?,
                         number: String?, romanian: Boolean): ContactlessEid.Card {
        val history = live.answerToReset()
        // The card says it is of the other country than the identity chosen, or than the card that announced
        // itself a moment ago: it cannot be that card, and it is asked nothing that is meant for the other.
        val another = if (romanian) RomanianCEI.isMoldovan(history) else selected != null && RomanianCEI.isRomanian(history)
        if (another) throw CardError.CardChanged(selected?.sha1Hex.orEmpty(), "")
        val tapped = try {
            ContactlessEid.identify(live, number, expectingRomanian = romanian)
        } catch (needed: RomanianCeiError.AccessNumberRequired) {
            if (selected != null) throw CardError.CardChanged(selected.sha1Hex, "")
            throw RomanianCardAnnounced()
        }
        if (expected != null && !java.security.MessageDigest.isEqual(expected, tapped.certificate.der)) {
            tapped.session?.end()
            throw CardError.CardChanged(Sha.sha1(expected).toHex(), tapped.certificate.sha1Hex)
        }
        return tapped
    }
}
