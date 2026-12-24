package md.moldsign.core

import java.io.ByteArrayOutputStream
import java.nio.charset.StandardCharsets.ISO_8859_1
import java.util.zip.DeflaterOutputStream
import org.junit.Assert.*
import org.junit.Test

/** Small hand-written PDFs isolate damaged streams from an otherwise readable page tree. */
class PdfRecoveryEdgesTest {
    private val catalog = "1 0 obj <</Type/Catalog/Pages 2 0 R>> endobj\n"
    private val pages = "2 0 obj <</Type/Pages/Kids[3 0 R]>> endobj\n" +
        "3 0 obj <</Type/Page/MediaBox[0 0 100 200]>> endobj\n"
    private val header = "%PDF-1.7\n" + catalog + pages
    private val trailer = "trailer <</Root 1 0 R>>\n%%EOF\n"
    private fun pdf(text: String) = PdfStructure(text.toByteArray(ISO_8859_1))

    private fun objectStream(number: Int, payload: String, params: String) =
        "$number 0 obj <</Type/ObjStm $params>> stream\r\n$payload\r\nendstream\nendobj\n"

    private fun packed(data: ByteArray): String {
        val bytes = ByteArrayOutputStream()
        DeflaterOutputStream(bytes).use { it.write(data) }
        return bytes.toByteArray().toHex().chunked(8).joinToString(" \n") + ">ignored"
    }

    @Test fun rebuiltObjectStreamsDecodeAllPngRowFiltersInSequence() {
        // The five four-byte rows of "4 0 5 5 true (stamp)" encoded as None, Sub, Up, Average, Paeth.
        val data = "00342030200135eb15eb023f52404503e6df250804410cfdb9".decodeHex()
        val filters = "/Filter [/AHx /Fl] /DecodeParms [null <</Predictor 15 /Columns 4>>]"
        val encoded = packed(data)
        for (length in listOf("", "/Length -1", "/Length 1", "/Length 99999", "/Length 7 0 R")) {
            val file = header + objectStream(6, encoded, "/N 2 /First 8 $filters $length") +
                "7 0 obj " + encoded.length + " endobj\n" + trailer
            val document = pdf(file)
            assertTrue(document.rebuilt)
            assertTrue(document.usesXRefStream)
            assertEquals("true", document.obj(4).serialized)
            assertEquals("stamp", document.obj(5).textValue)
            val change = PdfIncrement(document)
            change.put(change.allocate(), "(new item)")
            val reopened = PdfStructure(document.bytes + change.finish(document.bytes.size))
            assertFalse(reopened.rebuilt)
            assertEquals("stamp", reopened.obj(5).textValue)
            assertEquals("new item", reopened.obj(8).textValue)
        }
    }

    @Test fun reconstructionKeepsTheLatestDefinitionAndSkipsFakeHeadersInStreams() {
        val fake = "1 0 obj (not a catalog) endobj\n777 0 obj null endobj"
        for (length in listOf("", "/Length 0", "/Length " + fake.length)) {
            val pdf = pdf(header + "9 0 obj <<$length>> stream\n$fake\nendstream\nendobj\n" +
                "4 0 obj (original) endobj\n" +
                objectStream(6, "4 0 5 6 (next) (old)", "/N 2 /First 8") +
                objectStream(7, "4 0 (latest)", "/N 1 /First 4") +
                "5 2 obj (last) endobj\n" +
                "trailer <</Root 2 0 R /Info 9 0 R /ID [(a)(b)]>>\n" + trailer)
            assertTrue(pdf.rebuilt)
            assertEquals(1L, pdf.root().number)
            assertEquals("latest", pdf.obj(4).textValue)
            assertEquals("last", pdf.obj(5).textValue)
            assertEquals(2L, pdf.generation(5))
            assertSame(PdfValue.Null, pdf.obj(777))
            assertEquals(10L, pdf.nextObjectNumber)
            assertEquals("9 0 R", pdf.trailer["/Info"]?.serialized)
            assertEquals("[(a)(b)]", pdf.trailer["/ID"]?.serialized)
        }
    }

    @Test fun damagedMembersAreIsolatedFromTheReadableCatalog() {
        val encoded = packed("4 0 true".toByteArray())
        val damaged = listOf(
            "4 0 true" to "/N 1", "4 0 true" to "/First 4", "4 0 true" to "/N -1 /First 4",
            "4 0 true" to "/N 1000001 /First 4", "4 0 true" to "/N 1 /First -1",
            "4 0 true" to "/N 1 /First 50", "x 0 true" to "/N 1 /First 4",
            "4 x true" to "/N 1 /First 4", "4 99 true" to "/N 1 /First 5",
            "2147483648 0 true" to "/N 1 /First 13", "4 0 true" to "/N 1 /First 4 /Filter /Unsupported",
            "4 0 true" to "/N 1 /First 4 /Filter /FlateDecode",
            encoded to "/N 1 /First 4 /Filter [/ASCIIHexDecode /FlateDecode] /DecodeParms [null <</Predictor 15 /Columns 1>>]",
        )
        for ((payload, params) in damaged) {
            val document = pdf(header + objectStream(6, payload, params) + trailer)
            assertSame(params, PdfValue.Null, document.obj(4))
            assertEquals(1, StampPdf.pageCount(document.bytes))
        }
    }

    @Test fun brokenReferencesAreDistinctFromMissingObjectsAndCyclesStop() {
        val file = TestPdf.build(listOf(1 to "<</Pages 2 0 R>>", 2 to "3 0 R", 3 to "2 0 R",
            4 to "invalid", 5 to "42"), root = 1)
        val document = PdfStructure(file)
        assertSame(PdfValue.Null, document.objOrNull(50))
        assertNull(document.objOrNull(4))
        assertNull(document.resolveOrNull(document.catalog()["/Pages"]))
        assertNull(document.resolveOrNull(PdfValue.Ref(4, 0)))
        assertEquals(42L, document.resolveOrNull(PdfValue.Ref(5, 0))?.intValue)
        assertThrows(CardError.Format::class.java) { document.resolve(PdfValue.Ref(2, 0)) }
        assertThrows(CardError.Format::class.java) { document.obj(100, depth = 32) }
        assertNull(StampPdf.pageCount(file))
    }

    @Test fun invalidXrefStreamHeadersRebuildWithoutLosingTheOriginalPages() {
        val prefix = header + "trailer <</Root 1 0 R>>\n"
        for (params in listOf("", "/W [1 2]", "/W [1 0 1]", "/W [1 9 1]", "/W [-1 1 1]",
            "/W [1 1 1] /Index [0]", "/W [1 1 1] /Index [-1 1]", "/W [1 1 1] /Index [0 -1]",
            "/W [1 1 1] /Index [2147483648 1]", "/W [1 1 1] /Index [0 2147483648]")) {
            val document = pdf(prefix + "4 0 obj <</Type/XRef /Size 5 $params>>stream\nabc\nendstream\nendobj\n" +
                "startxref\n" + prefix.length + "\n%%EOF")
            assertTrue(params, document.rebuilt)
            assertEquals(1, StampPdf.pageCount(document.bytes))
        }
    }

    @Test fun xrefStreamCanOmitTypeAndGenerationFieldsAndListNonContiguousObjects() {
        val offsets = listOf("1 0 obj", "2 0 obj", "3 0 obj").map { header.indexOf(it) }
        val payload = (offsets + listOf(0, 0)).map { it.toChar() }.joinToString("")
        // The second definition for object 1 must not displace the first. Object 6 has offset zero.
        val document = pdf(header + "4 0 obj <</Type/XRef /Root 1 0 R /W [0 1 0] /Index [1 3 1 1 6 2]>>" +
            "stream\n$payload\nendstream\nendobj\nstartxref\n" + header.length + "\n%%EOF\n")
        assertFalse(document.rebuilt)
        assertTrue(document.usesXRefStream)
        assertEquals(1, StampPdf.pageCount(document.bytes))
        assertSame(PdfValue.Null, document.obj(6))
        assertEquals(7L, document.nextObjectNumber)
    }

    @Test fun incrementalUpdateOffsetsRespectTheHeaderAndEachObjectBoundary() {
        val prefix = "mail\n"
        val document = pdf(prefix + header + trailer)
        assertEquals(prefix.length, document.origin)
        val update = PdfIncrement(document)
        update.put(4, "(abc)")
        update.put(5, "(abcabc)")
        assertNull(update.position("missing", 4))
        assertNull(update.position("abc", 6))
        val addition = update.finish(document.bytes.size)
        val text = PdfParser.latin1(addition)
        assertEquals(text.indexOf("abcabc"), update.position("abc", 5))
        val reopened = PdfStructure(prefix.toByteArray() + document.bytes + addition)
        assertFalse(reopened.rebuilt)
        assertEquals("abcabc", reopened.obj(5).textValue)
        assertNull(PdfStructure.find("", addition, 0, addition.size))
        assertNull(PdfStructure.find("abc", addition, -1, addition.size))
        assertNull(PdfStructure.find("abc", addition, 0, text.indexOf("abc") + 2))
        assertEquals(text.lastIndexOf("abc"), PdfStructure.findLast("abc", addition))
    }
}
