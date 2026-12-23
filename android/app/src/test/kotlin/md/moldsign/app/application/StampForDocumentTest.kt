package md.moldsign.app.application

import android.net.Uri
import md.moldsign.core.Document
import md.moldsign.core.PdfStampPlacement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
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
