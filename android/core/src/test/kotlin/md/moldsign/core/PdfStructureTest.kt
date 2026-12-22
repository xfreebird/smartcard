package md.moldsign.core

import java.nio.charset.StandardCharsets.ISO_8859_1
import java.util.zip.Deflater
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** The structure reader and the update writer where the corpus (see [PdfCorpusTest]) does not reach. */
class PdfStructureTest {
    private val pages = listOf(2 to "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", 3 to "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>")

    private fun zlib(data: ByteArray): ByteArray {
        val deflater = Deflater()
        deflater.setInput(data)
        deflater.finish()
        val out = ByteArray(data.size + 64)
        val count = deflater.deflate(out)
        deflater.end()
        return out.copyOf(count)
    }

    @Test
    fun inflateStopsAtTheLimitAndAtBrokenData() {
        val data = ByteArray(10_000) { (it % 7).toByte() }
        val packed = zlib(data)
        assertArrayEquals(data, PdfStructure.inflate(packed))
        // The checksum at the end is not read, so a stream cut right after its data still counts.
        assertArrayEquals(data, PdfStructure.inflate(packed.copyOf(packed.size - 4)))
        assertNull("data that ends early", PdfStructure.inflate(packed.copyOf(packed.size - 8)))
        assertNull("not a zlib header", PdfStructure.inflate(byteArrayOf(0x1F, 0x8B.toByte()) + packed.copyOfRange(2, packed.size)))
        assertNull("a preset dictionary", PdfStructure.inflate(byteArrayOf(0x78, 0xBB.toByte()) + packed.copyOfRange(2, packed.size)))
        assertNull(PdfStructure.inflate(ByteArray(1)))
        assertArrayEquals(data, PdfStructure.inflate(packed, limit = data.size))
        assertNull("one byte more than the limit", PdfStructure.inflate(packed, limit = data.size - 1))
        assertArrayEquals(ByteArray(0), PdfStructure.inflate(zlib(ByteArray(0))))
    }

    @Test
    fun bytesAbove7FInNamesAndIdentifiersAreWrittenBackUnchanged() {
        // Names and literal strings are bytes, not text: a rewritten catalog and the copied /ID keep theirs.
        val pdf = TestPdf.build(listOf(1 to "<< /Type /Catalog /Pages 2 0 R /Caf\u00E9 (x) /Lang /fr\u00E9 >>") + pages, root = 1,
            trailerExtra = "/ID [(\u0080\u0081\u00FE\u00FF abc) (\u00E9\u00E8)]")
        val document = PdfStructure(pdf)
        val update = PdfIncrement(document)
        update.put(1, PadesCmsSigner.addingEsic(document.catalog()).serialized)
        val appended = String(update.finish(pdf.size), ISO_8859_1)
        assertTrue(appended, appended.contains("/Caf\u00E9(x)/Lang/fr\u00E9/Extensions"))
        assertTrue(appended, appended.contains("/ID [(\u0080\u0081\u00FE\u00FF abc)(\u00E9\u00E8)]"))
        val again = PdfStructure(pdf + appended.toByteArray(ISO_8859_1))
        assertFalse(again.rebuilt)
        assertEquals("x", again.catalog()["/Caf\u00E9"]?.textValue)
        assertEquals(document.trailer["/ID"]?.serialized, again.trailer["/ID"]?.serialized)
    }

    @Test
    fun catalogKeysKeepTheirSpellingAndPlace() {
        val pdf = TestPdf.build(listOf(1 to "<< /Type /Catalog /Acro#46orm << /Fields [] >> /Pages 2 0 R /Extensions << /ADBE << /BaseVersion /1.7 /ExtensionLevel 3 >> >> >>") + pages, root = 1)
        val catalog = PdfStructure(pdf).catalog()
        assertEquals("a name written with an escape is the same name", "<</Fields[]>>", catalog["/AcroForm"]?.serialized)
        val changed = PadesCmsSigner.addingEsic(catalog.with("/AcroForm", PdfValue.Ref(9, 0)))
        assertEquals("<</Type/Catalog/Acro#46orm 9 0 R/Pages 2 0 R/Extensions<</ADBE<</BaseVersion/1.7/ExtensionLevel 3>>" +
            "/ESIC<</BaseVersion/1.7/ExtensionLevel 2>>>>>>", changed.serialized)
        assertEquals("already there: nothing is added twice", changed.serialized, PadesCmsSigner.addingEsic(changed).serialized)
        // An /Extensions entry kept in another object is left alone.
        val indirect = catalog.with("/Extensions", PdfValue.Ref(7, 0))
        assertEquals(indirect.serialized, PadesCmsSigner.addingEsic(indirect).serialized)
    }

    @Test
    fun textStringsAreReadAndWrittenInBothForms() {
        fun parsed(text: String) = PdfParser(text.toByteArray(ISO_8859_1)).value()
        assertEquals("Signature1", parsed("(Signature1)").textValue)
        assertEquals("a(b)c\n\\", parsed("(a\\(b\\)c\\n\\\\)").textValue)
        assertEquals("A B", parsed("(\\101\\40B)").textValue)
        assertEquals("Signature2", parsed("<5369676E617475726532>").textValue)
        assertEquals("Ștefan", parsed("<FEFF02180074006500660061006E>").textValue)
        assertEquals("(Verificat \\(juridic\\))", PdfValue.text("Verificat (juridic)").serialized)
        assertEquals("<FEFF0410>", PdfValue.text("А").serialized)
        assertEquals("А", parsed(PdfValue.text("А").serialized).textValue)
    }

    @Test
    fun aRebuiltFileGetsACompleteTableWithoutPrev() {
        val pdf = TestPdf.build(listOf(1 to "<< /Type /Catalog /Pages 2 0 R >>") + pages, root = 1)
        val broken = String(pdf, ISO_8859_1).replace(Regex("startxref\n\\d+"), "startxref\n7").toByteArray(ISO_8859_1)
        val document = PdfStructure(broken)
        assertTrue(document.rebuilt)
        val update = PdfIncrement(document)
        val added = update.allocate()
        update.put(added, "<</Test true>>")
        val appended = String(update.finish(broken.size), ISO_8859_1)
        assertFalse(appended.contains("/Prev"))
        for (number in 1..4) assertTrue("object $number is listed", appended.contains("\n$number 1\n"))
        val again = PdfStructure(broken + appended.toByteArray(ISO_8859_1))
        assertFalse("the result has sound cross-references", again.rebuilt)
        assertEquals("<</Test true>>", again.obj(added).serialized)
        assertEquals(1, StampPdf.pageCount(broken + appended.toByteArray(ISO_8859_1)))
    }
}
