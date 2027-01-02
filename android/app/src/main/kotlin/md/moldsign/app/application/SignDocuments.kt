package md.moldsign.app.application

import android.net.Uri
import kotlinx.coroutines.CancellationException
import md.moldsign.core.BatchConsent
import md.moldsign.core.CardError
import md.moldsign.core.CertificateSummary
import md.moldsign.core.Consent
import md.moldsign.core.Document
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampDocument
import md.moldsign.core.PdfStampPlacement
import md.moldsign.core.SignFormat
import md.moldsign.core.SignResult
import md.moldsign.core.SigningService
import md.moldsign.core.isPdf
import java.io.IOException

/**
 * One document in the format of its row. A PDF signature carries [reason], unless the stamp names its own; the
 * XML formats have no reason. A PDF signature asked for another kind of file is refused by the core as before.
 */
internal fun SigningService.signItem(input: Document, item: SignItem, reason: PdfSignatureReason, consent: Consent,
                                     reader: String?, expectedCertificateSha1: String?): SignResult =
    if (item.format.xadesLevel == null && input.isPdf())
        signPdf(input, consent, reason, stampFor(input, item), reader = reader, expectedCertificateSha1 = expectedCertificateSha1)
    else sign(input, item.format, consent, reader = reader, expectedCertificateSha1 = expectedCertificateSha1, placement = item.stamp)

/**
 * The row's stamp for this document. A stamp that is not bound to a document was made on another file of the queue
 * ("apply to all"): pages this document does not have are left out, so a shorter file is still signed and stamped.
 * Pages that were given a place of their own keep it; the places of pages this document lacks go with those pages.
 */
internal fun stampFor(input: Document, item: SignItem): PdfStampPlacement? {
    val stamp = item.stamp ?: return null
    if (stamp.documentSHA256 != null) return stamp
    val pages = PdfStampDocument.pageSizes(input.bytes)?.size ?: return stamp
    return stamp.fitted(pages)
}

/**
 * One stamp for every PDF of the queue ("the same stamp for all"). The document the stamp was placed on keeps it,
 * bound to its bytes. Every other PDF gets it without that binding and on the pages it has, so the queue and the
 * editor show what [stampFor] signs: pages 5–7 of a long document are the last page of a two-page one. [pageCount]
 * answers null for a file that is not read (yet, or at all); its stamp keeps the pages chosen until it is.
 */
internal fun batchStamps(items: List<SignItem>, source: SignItem, stamp: PdfStampPlacement?,
                         pageCount: (SignItem) -> Int?): List<SignItem> = items.map { item ->
    when {
        item.format != SignFormat.PadesT -> item
        item.doc.uri == source.doc.uri -> item.copy(stamp = stamp)
        stamp == null -> item.copy(stamp = null)
        else -> item.copy(stamp = pageCount(item)?.let { stamp.fitted(it) } ?: stamp.copy(documentSHA256 = null))
    }
}

/**
 * The queue as [card] can sign it (spec/country-profiles.md): a Romanian identity card signs the plain forms, so
 * "XAdES with time" and "XAdES with validation data" become plain XAdES. The timestamp service and those data
 * are the Moldovan authorities'. A stamp that shows a handwritten signature stays only for the card it was read
 * from. Nothing else changes, and nothing changes for a Moldovan card.
 */
internal fun List<SignItem>.fittedTo(card: CertificateSummary?): List<SignItem> = map { it.fittedTo(card) }

internal fun SignItem.fittedTo(card: CertificateSummary?): SignItem =
    if (card == null) this else fitted(card.isRomanianCEI, card.der)

/** [certificate] is null while a Romanian card is expected and not read yet: then only the format is fitted. */
internal fun SignItem.fitted(romanian: Boolean, certificate: ByteArray?): SignItem {
    val format = format.available(romanian)
    val stamp = if (romanian && certificate == null) stamp
        else stamp?.takeUnless { it.isHandwritten && !(romanian && it.isHandwritingOf(certificate)) }
    return if (format == this.format && stamp === this.stamp) this else copy(format = format, stamp = stamp)
}

/** Executes on the caller's worker dispatcher; emits results without owning UI state or localized copy. */
class SignDocuments(
    private val signing: SigningService,
    private val data: DocumentDataProvider,
    private val outputs: DocumentOutputStore,
    private val outputName: (SignItem) -> String = { SignFormat.outputName(it.doc.name, it.format) },
    /** The reason from Settings, read once per batch. */
    private val reason: () -> PdfSignatureReason = { PdfSignatureReason.Standard },
) {
    sealed interface Event {
        val item: SignItem
        data class Started(override val item: SignItem) : Event
        data class Saved(override val item: SignItem, val name: String, val uri: Uri, val certificate: md.moldsign.core.CertificateSummary? = null) : Event
        data class Failed(override val item: SignItem, val error: Throwable) : Event
    }

    fun execute(items: List<SignItem>, reader: String, certificate: CertificateSummary,
                authorize: Consent, emit: (Event) -> Unit) =
        executeBound(items, reader, certificate.sha1Hex, certificate, authorize, emit)

    fun execute(items: List<SignItem>, reader: String, certificateSHA1: String,
                authorize: Consent, emit: (Event) -> Unit) =
        executeBound(items, reader, certificateSHA1, null, authorize, emit)

    private fun executeBound(items: List<SignItem>, reader: String, certificateSHA1: String,
                             selected: CertificateSummary?, authorize: Consent, emit: (Event) -> Unit) {
        val reason = reason()
        // What the chosen card makes of each format: a Romanian card's PDF signature has no timestamp, and the
        // request that asks for the PIN says so.
        val romanian = selected?.isRomanianCEI == true
        BatchConsent(
            authorize,
            documentNames = items.map { it.doc.name },
            batchFormat = items.map { it.format.label(romanian) }.distinct().joinToString(" · "),
            expectedCertificateSha1 = certificateSHA1,
            allowedFormats = items.map { it.format.label(romanian) }.toSet(),
        ).use { batch ->
            for (item in items) {
                // The core asks afresh for each SafeNet document. Bind every request to the selected PIN type.
                val consent = Consent { live ->
                    if (selected == null && live.certificate.isUsbToken)
                        throw CardError.Protocol("Select a token certificate before signing")
                    selected?.requireSameCard(live.certificate)
                    if (live.certificate.isIDPrime && (live.documentNames != listOf(item.doc.name) || live.format != item.format.label))
                        throw CardError.Cancelled()
                    batch.obtain(live)
                }
                emit(Event.Started(item))
                val saved = try {
                    val result = signing.signItem(data.document(item.doc), item, reason, consent, reader, certificateSHA1)
                    val name = outputName(item)
                    val uri = outputs.save(name, if (item.format.xadesLevel == null) "application/pdf" else "application/xml", result.output)
                    Event.Saved(item, name, uri, result.certificate)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: CardError.Cancelled) {
                    throw error
                } catch (error: Exception) {
                    emit(Event.Failed(item, error))
                    if (selected?.isUsbToken != true &&
                        (error is CardError.Format || error is CardError.Network || error is IOException)) continue
                    throw error
                }
                // Presentation failures must not be misclassified as signing failures or retried.
                emit(saved)
            }
        }
    }
}
