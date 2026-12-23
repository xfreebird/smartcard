package md.moldsign.app.application

import android.net.Uri
import md.moldsign.core.Document
import md.moldsign.core.PdfStampPlacement
import md.moldsign.core.PdfStampRect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * "Apply to all queued PDFs" puts one stamp on documents with different numbers of pages. A stamp that is not bound
 * to a document is fitted to the one being signed; a stamp made on that very document is used as it is.
 */
@RunWith(RobolectricTestRunner::class)
class StampForDocumentTest {
    private fun pdf(pages: Int): Document {
        val kids = (0 until pages).joinToString(" ") { "${3 + it} 0 R" }
        val text = StringBuilder("%PDF-1.7\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
        text.append("2 0 obj\n<< /Type /Pages /Kids [$kids] /Count $pages >>\nendobj\n")
        for (page in 0 until pages) text.append("${3 + page} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>\nendobj\n")
        // No cross-reference table: the reader finds the objects by scanning, which is enough to count pages.
        text.append("trailer\n<< /Root 1 0 R >>\n%%EOF\n")
        return Document("file.pdf", text.toString().toByteArray(Charsets.ISO_8859_1))
    }

    private fun item(stamp: PdfStampPlacement?) =
        SignItem(PickedDocument(Uri.parse("test://file.pdf"), "file.pdf", 10, "application/pdf"), stamp = stamp)

    @Test
    fun aStampCopiedFromAnotherDocumentKeepsThePagesThisOneHas() {
        val copied = PdfStampPlacement(page = 4).selecting(listOf(4, 5, 6), preferred = 4)
        assertNull(copied.documentSHA256)
        assertEquals(listOf(4, 5, 6), stampFor(pdf(10), item(copied))!!.stampedPages(10))
        assertEquals(listOf(4, 5), stampFor(pdf(6), item(copied))!!.stampedPages(6))
        val short = stampFor(pdf(2), item(copied))!!
        assertEquals(1, short.page)
        assertEquals(emptyList<Int>(), short.otherPages)
    }

    /** The queue shows what signing does: each PDF gets the pages it has, the source keeps its own stamp. */
    @Test
    fun theSameStampForAllIsFittedToEachDocument() {
        fun row(name: String, format: md.moldsign.core.SignFormat = md.moldsign.core.SignFormat.PadesT) =
            SignItem(PickedDocument(Uri.parse("test://$name"), name, 10, "application/pdf"), format = format)
        val long = row("long.pdf"); val short = row("short.pdf"); val unread = row("unread.pdf")
        val xml = row("other.pdf", md.moldsign.core.SignFormat.XadesT)
        val pages = mapOf(short.doc.uri to 2, long.doc.uri to 24)
        val chosen = PdfStampPlacement(page = 4).selecting(listOf(4, 5, 6), preferred = 4).boundTo(pdf(24).bytes)

        val result = batchStamps(listOf(long, short, unread, xml), long, chosen) { pages[it.doc.uri] }
        assertSame("the document it was placed on keeps it, bound", chosen, result[0].stamp)
        assertEquals(listOf(1), result[1].stamp!!.stampedPages(2))
        assertNull(result[1].stamp!!.documentSHA256)
        assertEquals("a file that is not read keeps the pages chosen", listOf(4, 5, 6), result[2].stamp!!.stampedPages(24))
        assertNull(result[2].stamp!!.documentSHA256)
        assertNull("only PDF signatures carry a stamp", result[3].stamp)
        // What the row shows is what is signed.
        assertEquals(result[1].stamp, stampFor(pdf(2), result[1]))
        assertEquals(result[1].stamp, stampFor(pdf(2), result[2]))

        // Pages 1, 2 and 6 with the field on page 6: the two that exist stay.
        val mixed = PdfStampPlacement(page = 5).selecting(listOf(0, 1, 5), preferred = 5)
        assertEquals(listOf(0, 1), batchStamps(listOf(long, short), long, mixed) { pages[it.doc.uri] }[1].stamp!!.stampedPages(2))
        // No stamp is no stamp for every PDF.
        val stamped = batchStamps(listOf(long, short), long, chosen) { pages[it.doc.uri] }
        assertEquals(listOf(null, null), batchStamps(stamped, long, null) { pages[it.doc.uri] }.map { it.stamp })
    }

    private val topLeft = PdfStampRect(0.05, 0.05, 0.3, 0.1)
    private val bottomRight = PdfStampRect(0.65, 0.85, 0.3, 0.1)
    private val noPlaces = emptyMap<Int, PdfStampRect>()

    /** A place of its own on pages 1 and 3, copied to documents of other lengths. */
    @Test
    fun aCopiedStampKeepsThePlacesOfThePagesThisDocumentHas() {
        val copied = PdfStampPlacement(x = 0.25, y = 0.5, width = 0.3, height = 0.1).selecting(listOf(0, 2), preferred = 0)
            .placing(topLeft, 0).placing(bottomRight, 2)
        // As long or longer: both places.
        assertEquals(copied, stampFor(pdf(3), item(copied)))
        assertEquals(copied, stampFor(pdf(10), item(copied)))
        // Shorter: page 1 alone, where it stood there, as one place.
        val short = stampFor(pdf(2), item(copied))!!
        assertEquals(listOf(0), short.stampedPages(2))
        assertEquals(topLeft, short.place)
        assertEquals(noPlaces, short.pagePlaces)
        short.validate()
        // None of its pages: the last page, where the stamp stood on the page it was made on.
        val far = PdfStampPlacement(page = 6).selecting(listOf(4, 6), preferred = 6).placing(topLeft, 4).placing(bottomRight, 6)
        val last = stampFor(pdf(2), item(far))!!
        assertEquals(listOf(1), last.stampedPages(2))
        assertEquals(bottomRight, last.place)
        assertEquals(noPlaces, last.pagePlaces)
        // All pages stays all pages, with the places of the pages that exist.
        val every = PdfStampPlacement(page = 1, allPages = true).placing(topLeft, 0).placing(bottomRight, 4)
        val three = stampFor(pdf(3), item(every))!!
        assertTrue(three.allPages)
        assertEquals(mapOf(0 to topLeft), three.pagePlaces)
        assertEquals(every.place, three.placeOn(2))
        // Made on this very document: as it is.
        val bound = copied.boundTo(pdf(3).bytes)
        assertSame(bound, stampFor(pdf(3), item(bound)))
    }

    /** "Apply to all queued PDFs" with places of their own: each row shows, and signs, the places its document has. */
    @Test
    fun theSameStampForAllCarriesEachPagesPlace() {
        fun row(name: String) = SignItem(PickedDocument(Uri.parse("test://$name"), name, 10, "application/pdf"), format = md.moldsign.core.SignFormat.PadesT)
        val long = row("long.pdf"); val short = row("short.pdf"); val unread = row("unread.pdf")
        val pages = mapOf(long.doc.uri to 3, short.doc.uri to 2)
        val chosen = PdfStampPlacement(x = 0.25, y = 0.5, width = 0.3, height = 0.1).selecting(listOf(0, 2), preferred = 0)
            .placing(topLeft, 0).placing(bottomRight, 2).boundTo(pdf(3).bytes)

        val result = batchStamps(listOf(long, short, unread), long, chosen) { pages[it.doc.uri] }
        assertSame("the document it was placed on keeps it, bound, with both places", chosen, result[0].stamp)
        val fitted = result[1].stamp!!
        assertEquals(listOf(0), fitted.stampedPages(2))
        assertEquals(topLeft, fitted.place)
        assertEquals(noPlaces, fitted.pagePlaces)
        assertNull(fitted.documentSHA256)
        assertEquals("a file that is not read keeps the places until it is", chosen.pagePlaces, result[2].stamp!!.pagePlaces)
        assertNull(result[2].stamp!!.documentSHA256)
        // What the row shows is what is signed, also for the row that was not read.
        assertEquals(fitted, stampFor(pdf(2), result[1]))
        assertEquals(fitted, stampFor(pdf(2), result[2]))
        assertEquals(chosen.copy(documentSHA256 = null), stampFor(pdf(3), result[2]))
    }

    @Test
    fun aStampMadeOnThisDocumentAndAFileWithoutPagesAreLeftAlone() {
        val document = pdf(2)
        val bound = PdfStampPlacement(page = 4).boundTo(document.bytes)
        assertSame(bound, stampFor(document, item(bound)))
        val copied = PdfStampPlacement(page = 4)
        assertSame(copied, stampFor(Document("file.pdf", "not a PDF".toByteArray()), item(copied)))
        assertNull(stampFor(document, item(null)))
    }
}
