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
