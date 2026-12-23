package md.moldsign.core

import java.io.File
import java.nio.charset.StandardCharsets.ISO_8859_1
import java.util.Base64
import java.util.zip.Deflater
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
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

/**
 * Signs the PDFs embedded in spec/pdf/corpus/manifest.json and checks the expected results.
 * The Swift and C# cores run the same corpus written by scripts/pdf-corpus.py.
 *
 * `MSIGN_PDF_CORPUS_OUT=<folder>` keeps the signed files for scripts/pdf-corpus-verify.py, which reads them with
 * independent PDF libraries. `MSIGN_PDF_EXTRA=<folder>` signs further local PDFs into that folder too.
 */
class PdfCorpusTest {
    private class Expectation(entry: Map<*, *>) {
        val result = entry.str("result")
        val pages = (entry["pages"] as Long).toInt()
        val field = entry.str("field")
        val xref = entry.str("xref")
        val stamp = entry["stamp"] as Boolean
    }

    /** A real key, so the files also verify outside this module. The holder of the Swift suite's test identity: the stamps of both cores then differ only in the date. */
    private val identity = TestEidCard("TEST SEMNATAR")
    private val signer = PadesCmsSigner(object : TrustServices {
        // Any token exercises the encoding; the one of the Swift suite keeps the files alike.
        private val token = File(SpecFiles.repoRoot, "swift/MoldSignKit/Tests/MoldSignKitTests/Fixtures/tstoken.der").takeIf { it.isFile }?.readBytes()
            ?: Der.seq(Der.oid("2A864886F70D010702".decodeHex()), Der.tlv(0xA0, Der.seq(Der.integer(3))))

        override fun timestamp(messageImprint: ByteArray): ByteArray = token
        override fun fetchCrl(url: String): ByteArray = throw UnsupportedOperationException()
        override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = throw UnsupportedOperationException()
    })

    private fun keep(data: ByteArray, name: String) {
        val output = System.getenv("MSIGN_PDF_CORPUS_OUT") ?: return
        File(output).mkdirs()
        File(output, name).writeBytes(data)
    }

    private fun sign(pdf: ByteArray, placement: PdfStampPlacement? = null, reason: PdfSignatureReason = PdfSignatureReason.Standard): ByteArray =
        signer.sign(pdf, identity.certificate, ChainCerts.chain, RawSigner(identity::sign), reason, placement)

    /** Field names of the document's form, read the way a viewer would: through the cross-reference data. */
    private fun fieldNames(document: PdfStructure): List<String> {
        val form = document.resolve(document.catalog()["/AcroForm"])?.dictValue
        val names = ArrayList<String>()
        val pending = ArrayList(document.resolve(form?.get("/Fields"))?.arrayValue ?: emptyList())
        var steps = 0
        while (pending.isNotEmpty() && steps < 1000) {
            val item = pending.removeAt(pending.size - 1)
            steps++
            val field = document.resolve(item)?.dictValue ?: continue
            document.resolve(field["/T"])?.textValue?.let { names += it }
            pending += document.resolve(field["/Kids"])?.arrayValue ?: emptyList()
        }
        return names
    }

    private fun check(signed: ByteArray, original: ByteArray, name: String, expectation: Expectation, field: String, signatures: Int) {
        assertArrayEquals("$name: the original bytes must stay", original, signed.copyOf(original.size))
        val document = PdfStructure(signed)
        assertFalse("$name: the signed file must have sound cross-references", document.rebuilt)
        assertFalse(name, document.isEncrypted)
        val names = fieldNames(document)
        assertTrue("$name: field $field in $names", field in names)
        if (expectation.stamp) assertEquals("$name: pages", expectation.pages, StampPdf.pageCount(signed))
        val reports = OfflineValidator().verifyPdf(signed)
        assertEquals("$name: signatures found", signatures, reports.size)
        assertTrue("$name: ${reports.map { it.details }}", reports.all { it.integrityOk })
        assertTrue("$name: ${reports.map { it.details }}", reports.all { it.signatureOk })
        // Every object the update wrote is where its cross-reference entry says.
        var written = 0
        for ((number, location) in document.locations) {
            if (location !is PdfStructure.Location.Offset || location.offset + document.origin < original.size) continue
            assertEquals("$name: object $number", number, PdfParser(document.bytes, location.offset.toInt()).indirectObject().number)
            written++
        }
        assertTrue("$name: the update lists its objects", written >= 3)
    }

    @Test
    fun everyCorpusFileSignsOrFailsAsTheManifestSays() {
        val files = MiniJson.parse(SpecFiles.read("spec/pdf/corpus/manifest.json")).obj("files")
        assertEquals(44, files.size)
        val failures = ArrayList<String>()
        for ((name, entry) in files.toSortedMap()) {
            try {
                // A damaged fixture must still contain the exact bytes the generator wrote.
                val encoded = entry.str("pdfBase64")
                val original = Base64.getDecoder().decode(encoded)
                assertTrue("Expected canonical Base64", Base64.getEncoder().encodeToString(original) == encoded)
                assertEquals("SHA-256", entry.str("sha256"), Sha.sha256(original).toHex().lowercase())
                val expectation = Expectation(entry as Map<*, *>)
                when (expectation.result) {
                    "signed" -> signed(name, expectation, original)
                    "encrypted", "damaged" -> {
                        val message = if (expectation.result == "encrypted") PdfSigningFailure.ENCRYPTED else PdfSigningFailure.DAMAGED
                        var asked = false
                        val error = assertThrows(name, CardError.Format::class.java) {
                            signer.sign(original, identity.certificate, ChainCerts.chain, RawSigner { asked = true; ByteArray(256) })
                        }
                        assertEquals(name, message, error.message)
                        assertFalse("$name: nothing may be signed", asked)
                        assertFalse(name, StampPdf.canApply(PdfStampPlacement(), original))
                    }
                    else -> throw AssertionError("$name: unknown result ${expectation.result}")
                }
            } catch (error: Throwable) {
                // One file's failure must not hide the others.
                failures += "$name: $error"
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    private fun signed(name: String, expectation: Expectation, original: ByteArray) {
        val signed = sign(original)
        keep(signed, "$name.signed.pdf")
        check(signed, original, name, expectation, expectation.field, 1)
        val appended = String(signed, original.size, signed.size - original.size, ISO_8859_1)
        assertEquals("$name: cross-reference form", expectation.xref, if (appended.contains("/Type/XRef")) "stream" else "table")
        assertTrue(name, appended.endsWith("%%EOF\n"))

        // A second signature keeps the first one valid and takes the next name.
        val next = "Signature${(expectation.field.drop(9).toIntOrNull() ?: 0) + 1}"
        val twice = sign(signed, reason = PdfSignatureReason.Approved)
        keep(twice, "$name.twice.pdf")
        check(twice, signed, "$name twice", expectation, next, 2)

        val placement = PdfStampPlacement(allPages = true, language = PdfStampLanguage.RO)
        assertEquals(name, expectation.stamp, StampPdf.canApply(placement, original))
        if (expectation.stamp) {
            val stamped = sign(original, placement, PdfSignatureReason.Endorsed)
            keep(stamped, "$name.stamped.pdf")
            check(stamped, original, "$name stamped", expectation, expectation.field, 1)
            val document = PdfStructure(stamped)
            for (page in StampPdf.pages(document, document.catalog())) {
                assertFalse("$name: page ${page.number} has the stamp", document.resolve(page.dict["/Annots"])?.arrayValue.isNullOrEmpty())
            }
        } else {
            assertThrows(name, CardError::class.java) { sign(original, placement) }
        }
    }

    /** Local files that cannot be committed (documents of third parties): they must sign and keep their pages. */
    @Test
    fun extraLocalFilesSign() {
        val extra = System.getenv("MSIGN_PDF_EXTRA")
        assumeTrue("no MSIGN_PDF_EXTRA folder", extra != null)
        for (file in File(extra!!).listFiles().orEmpty().filter { it.extension.lowercase() == "pdf" }.sortedBy { it.name }) {
            val original = file.readBytes()
            val name = file.nameWithoutExtension
            val signed = sign(original)
            keep(signed, "extra-$name.signed.pdf")
            assertTrue(name, OfflineValidator().verifyPdf(signed).lastOrNull()?.integrityOk == true)
            assertFalse(name, PdfStructure(signed).rebuilt)
            if (StampPdf.canApply(PdfStampPlacement(), original)) {
                keep(sign(original, PdfStampPlacement(language = PdfStampLanguage.RO), PdfSignatureReason.Approved), "extra-$name.stamped.pdf")
            }
        }
    }
}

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
