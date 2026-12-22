package md.moldsign.core

import java.io.File
import java.nio.charset.StandardCharsets.ISO_8859_1
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Numbers and references a file can put where the reader does arithmetic or follows them. Each of these ends in a
 * file read another way or in [PdfSigningFailure.DAMAGED]: never in a StackOverflowError, an OutOfMemoryError or
 * another exception, which would end the app. Ported from Swift `PDFHostileInputTests`. `spec/pdf/corpus` holds
 * well-formed and plainly broken files; these are made to break a reader.
 */
class PdfHostileInputTest {
    private val largest = "9223372036854775807"
    private val catalog = "<< /Type /Catalog /Pages 2 0 R >>"
    private val pages = "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
    private val page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>"

    private val identity = TestEidCard("TEST SEMNATAR")
    private val signer = PadesCmsSigner(object : TrustServices {
        private val token = File(SpecFiles.repoRoot, "swift/MoldSignKit/Tests/MoldSignKitTests/Fixtures/tstoken.der").takeIf { it.isFile }?.readBytes()
            ?: Der.seq(Der.oid("2A864886F70D010702".decodeHex()), Der.tlv(0xA0, Der.seq(Der.integer(3))))

        override fun timestamp(messageImprint: ByteArray): ByteArray = token
        override fun fetchCrl(url: String): ByteArray = throw UnsupportedOperationException()
        override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = throw UnsupportedOperationException()
    })

    private fun bytes(text: String): ByteArray = text.toByteArray(ISO_8859_1)

    /** zlib data made of one stored block: no compressor is needed to write it. */
    private fun stored(data: ByteArray): ByteArray {
        var a = 1
        var b = 0
        for (byte in data) {
            a = (a + (byte.toInt() and 0xFF)) % 65521
            b = (b + a) % 65521
        }
        val length = data.size
        val inverse = length.inv()
        return byteArrayOf(0x78, 0x01, 0x01, length.toByte(), (length shr 8).toByte(), inverse.toByte(), (inverse shr 8).toByte()) +
            data + byteArrayOf((b shr 8).toByte(), b.toByte(), (a shr 8).toByte(), a.toByte())
    }

    /**
     * Three plain objects and a cross-reference stream (object 4) for them. [parameters] goes into the stream's
     * dictionary; with [rows] each entry is written as a PNG row of kind "None", as a predictor expects.
     */
    private fun withCrossReferenceStream(parameters: String, rows: Boolean, length: String? = null): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        out.write(bytes("%PDF-1.7\n"))
        val offsets = arrayListOf(0)
        for ((number, body) in listOf(1 to catalog, 2 to pages, 3 to page)) {
            offsets += out.size()
            out.write(bytes("$number 0 obj\n$body\nendobj\n"))
        }
        offsets += out.size()
        val table = java.io.ByteArrayOutputStream()
        offsets.forEachIndexed { number, offset ->
            if (rows) table.write(0)
            table.write(if (number == 0) 0 else 1)
            for (shift in intArrayOf(24, 16, 8, 0)) table.write((offset shr shift) and 0xFF)
            table.write(if (number == 0) byteArrayOf(0xFF.toByte(), 0xFF.toByte()) else byteArrayOf(0, 0))
        }
        val data = stored(table.toByteArray())
        out.write(bytes("4 0 obj\n<< /Type /XRef /Size 5 /W [1 4 2] /Root 1 0 R /Length ${length ?: data.size.toString()} " +
            "/Filter /FlateDecode $parameters >>\nstream\n"))
        out.write(data)
        out.write(bytes("\nendstream\nendobj\nstartxref\n${offsets[4]}\n%%EOF\n"))
        return out.toByteArray()
    }

    /** [pdf] with everything after its last `startxref` line replaced, so its table cannot be found. */
    private fun withoutTable(pdf: ByteArray, ending: String): ByteArray {
        val keyword = PdfStructure.findLast("startxref\n", pdf)!! + 10
        return pdf.copyOf(keyword) + bytes(ending)
    }

    private fun typeOf(document: PdfStructure, number: Long): String? = document.obj(number).dictValue?.get("/Type")?.nameValue

    /**
     * What the app does with the file: count its pages for the stamp editor, then sign it. Either both work and the
     * result is a sound file with a valid signature, or signing says "damaged" before the card is asked.
     */
    private fun signsOrIsRefused(pdf: ByteArray, name: String): Boolean {
        val counted = StampPdf.pageCount(pdf)
        PdfStampDocument.pageSizes(pdf)
        var asked = false
        val signed = try {
            signer.sign(pdf, identity.certificate, ChainCerts.chain, RawSigner { asked = true; identity.sign(it) })
        } catch (error: CardError.Format) {
            assertEquals(name, PdfSigningFailure.DAMAGED, error.message)
            assertFalse("$name: nothing may be signed", asked)
            return false
        }
        assertNotNull("$name: a file that signs has pages to count", counted)
        assertArrayEquals("$name: the original bytes must stay", pdf, signed.copyOf(pdf.size))
        assertFalse("$name: the signed file must have sound cross-references", PdfStructure(signed).rebuilt)
        val reports = OfflineValidator().verifyPdf(signed)
        assertEquals(name, 1, reports.size)
        assertTrue("$name: ${reports.map { it.details }}", reports.all { it.integrityOk && it.signatureOk })
        return true
    }

    @Test
    fun anOrdinaryPredictorIsRead() {
        val plain = PdfStructure(withCrossReferenceStream("", rows = false))
        assertFalse(plain.rebuilt)
        assertTrue(plain.usesXRefStream)
        val file = withCrossReferenceStream("/DecodeParms << /Predictor 12 /Columns 7 >>", rows = true)
        val predicted = PdfStructure(file)
        assertFalse("the test's own file must be a valid one, or the cases below prove nothing", predicted.rebuilt)
        assertEquals("/Page", typeOf(predicted, 3))
        assertTrue(signsOrIsRefused(file, "predictor"))
    }

    @Test
    fun predictorNumbersThatDoNotFitAreNotMultiplied() {
        for (parameters in listOf(
            "/Predictor 12 /Columns 4611686018427387904 /Colors 4",
            "/Predictor 12 /Columns $largest",
            "/Predictor 12 /Columns 7 /Colors $largest /BitsPerComponent $largest",
            "/Predictor 15 /Columns 1000000 /Colors 32 /BitsPerComponent 16",
            // Kotlin only: sizes that would have asked for a row buffer of gigabytes, or a negative one.
            "/Predictor 12 /Columns 2147483647",
            "/Predictor 12 /Columns 268435456 /Colors 32 /BitsPerComponent 16",
            "/Predictor 12 /Columns 7 /Colors 33",
            "/Predictor 12 /Columns 7 /BitsPerComponent 17",
            "/Predictor 12 /Columns 7 /Colors 0",
            "/Predictor 12 /Columns 0",
            "/Predictor 9 /Columns 7",
        )) {
            // The table is unusable; the objects are still found by reading the file.
            val file = withCrossReferenceStream("/DecodeParms << $parameters >>", rows = true)
            val document = PdfStructure(file)
            assertTrue(parameters, document.rebuilt)
            assertEquals(parameters, "/Page", typeOf(document, 3))
            assertTrue(parameters, signsOrIsRefused(file, parameters))
        }
    }

    @Test
    fun aStreamLengthThatDoesNotFitIsNotAddedToAnOffset() {
        // In the cross-reference stream itself: the data then ends at "endstream".
        val inTable = withCrossReferenceStream("", rows = false, length = largest)
        assertEquals("/Page", typeOf(PdfStructure(inTable), 3))
        assertTrue(signsOrIsRefused(inTable, "length in the table"))

        // In any stream of a file whose table is gone, where every object header is looked at.
        val pdf = withoutTable(TestPdf.build(listOf(1 to catalog, 2 to pages, 3 to page, 4 to "<< /Length $largest >>\nstream\nabc\nendstream"), root = 1), "7\n%%EOF\n")
        val scanned = PdfStructure(pdf)
        assertTrue(scanned.rebuilt)
        assertEquals("/Page", typeOf(scanned, 3))
        assertTrue(signsOrIsRefused(pdf, "length in a scanned file"))
    }

    @Test
    fun objectNumbersThatDoNotFitAreNotBelieved() {
        val good = TestPdf.build(listOf(1 to catalog, 2 to pages, 3 to page), root = 1)
        val text = String(good, ISO_8859_1)
        fun changed(from: String, to: String): ByteArray = bytes(text.replace(from, to)).also { assertFalse(it.contentEquals(good)) }

        // A table that starts at the largest number: the next entry's number would not fit.
        for (start in listOf(largest, "9223372036854775806", "2147483648")) {
            val table = changed("xref\n0 4\n", "xref\n$start 4\n")
            val rebuilt = PdfStructure(table)
            assertTrue(start, rebuilt.rebuilt)
            assertEquals(start, 4L, rebuilt.nextObjectNumber)
            assertTrue(start, signsOrIsRefused(table, "a table from $start"))
        }
        // The largest start that is believed: the numbers after it still fit. The file's own objects are not listed, so it is scanned.
        val atLimit = changed("xref\n0 4\n", "xref\n2147483647 4\n")
        assertTrue(PdfStructure(atLimit).rebuilt)
        assertTrue(signsOrIsRefused(atLimit, "a table from the limit"))

        // A size that leaves no number for the signature's objects.
        val size = changed("/Size 4 ", "/Size $largest ")
        assertEquals(4L, PdfStructure(size).nextObjectNumber)
        assertTrue(signsOrIsRefused(size, "the largest size"))
        // A size inside the limit is believed, as before.
        val roomy = changed("/Size 4 ", "/Size 2147483000 ")
        assertEquals(2147483000L, PdfStructure(roomy).nextObjectNumber)
        assertTrue(signsOrIsRefused(roomy, "a size below the limit"))
        // Kotlin only: a believed size that leaves no number below the limit. The objects of the signature would get
        // numbers the reader does not believe (the Swift core writes them, and then has to scan its own result).
        for (tight in listOf("2147483647", "2147483646")) {
            val full = changed("/Size 4 ", "/Size $tight ")
            assertEquals(tight.toLong(), PdfStructure(full).nextObjectNumber)
            assertFalse(tight, signsOrIsRefused(full, "size $tight"))
        }

        // An object header with such a number in a file that has to be scanned.
        for (number in listOf(largest, "2147483648", "99999999999999999999999999")) {
            val scanned = withoutTable(good, "7\n%%EOF\n$number 0 obj\n<< >>\nendobj\n")
            assertEquals(number, 4L, PdfStructure(scanned).nextObjectNumber)
            assertTrue(number, signsOrIsRefused(scanned, "an object numbered $number"))
        }
    }

    /**
     * The catalog lives in object stream 5, and so does object 6, which the stream names as its own /Filter: to
     * read the stream the reader needs object 6, and to read object 6 it needs the stream.
     */
    @Test
    fun aFilterKeptInsideItsOwnObjectStreamEnds() {
        for (entry in listOf("/Filter 6 0 R", "/DecodeParms 6 0 R /Filter /FlateDecode", "/Filter /FlateDecode /DecodeParms [6 0 R]", "/Filter [6 0 R]")) {
            val members = listOf(1 to catalog, 2 to pages, 3 to page, 6 to "/FlateDecode")
            var header = ""
            var body = ""
            for ((number, text) in members) {
                header += "$number ${body.length} "
                body += "$text "
            }
            val out = java.io.ByteArrayOutputStream()
            out.write(bytes("%PDF-1.7\n"))
            val streamAt = out.size()
            out.write(bytes("5 0 obj\n<< /Type /ObjStm /N ${members.size} /First ${header.length} " +
                "/Length ${header.length + body.length} $entry >>\nstream\n$header$body\nendstream\nendobj\n"))
            val tableAt = out.size()
            val table = java.io.ByteArrayOutputStream()
            fun entry(kind: Int, second: Int, third: Int) {
                table.write(kind)
                for (shift in intArrayOf(24, 16, 8, 0)) table.write((second shr shift) and 0xFF)
                table.write((third shr 8) and 0xFF)
                table.write(third and 0xFF)
            }
            entry(0, 0, 65535); entry(2, 5, 0); entry(2, 5, 1); entry(2, 5, 2); entry(0, 0, 0)
            entry(1, streamAt, 0); entry(2, 5, 3); entry(1, tableAt, 0)
            out.write(bytes("7 0 obj\n<< /Type /XRef /Size 8 /W [1 4 2] /Root 1 0 R /Length ${table.size()} >>\nstream\n"))
            out.write(table.toByteArray())
            out.write(bytes("\nendstream\nendobj\nstartxref\n$tableAt\n%%EOF\n"))
            val file = out.toByteArray()

            // Returning is the test: the reader refused the file or read it another way.
            val document = try {
                PdfStructure(file)
            } catch (error: CardError.Format) {
                assertEquals(entry, PdfSigningFailure.DAMAGED, error.message)
                null
            }
            if (document != null) {
                val type = try {
                    typeOf(document, 1)
                } catch (error: CardError.Format) {
                    assertEquals(entry, PdfSigningFailure.DAMAGED, error.message)
                    "/Catalog"
                }
                assertEquals(entry, "/Catalog", type)
            }
            signsOrIsRefused(file, entry)
        }
    }

    /** Kotlin only: a field whose name holds the largest number leaves no next name. The Swift core adds 1 to it. */
    @Test
    fun aFieldNameWithTheLargestNumberIsRefused() {
        fun signedOnce(index: String) = TestPdf.build(listOf(
            1 to "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /SigFlags 3 >> >>", 2 to pages, 3 to page,
            4 to "<< /FT /Sig /T (Signature$index) /Type /Annot /Subtype /Widget /Rect [0 0 0 0] /F 0 /P 3 0 R >>"), root = 1)
        val error = assertThrows(CardError.Format::class.java) {
            signer.sign(signedOnce(largest), identity.certificate, ChainCerts.chain, RawSigner { throw AssertionError("nothing may be signed") })
        }
        assertEquals(PdfSigningFailure.DAMAGED, error.message)
        // One less still has a next name, and a number no integer holds is not a number of ours.
        for ((index, next) in listOf("9223372036854775806" to "Signature$largest", "99999999999999999999" to "Signature1", "7" to "Signature8")) {
            val pdf = signedOnce(index)
            val signed = signer.sign(pdf, identity.certificate, ChainCerts.chain, RawSigner(identity::sign))
            assertTrue(index, TestPdf.update(signed, pdf).contains("/T ($next)") || TestPdf.update(signed, pdf).contains("/T($next)"))
        }
    }
}
