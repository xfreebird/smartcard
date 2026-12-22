package md.moldsign.core

import java.io.File
import java.nio.charset.StandardCharsets.ISO_8859_1
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/**
 * Signs every file of spec/pdf/corpus (written by scripts/pdf-corpus.py) and compares with its manifest. The Swift
 * and C# cores run the same corpus.
 *
 * `MSIGN_PDF_CORPUS_OUT=<folder>` keeps the signed files for scripts/pdf-corpus-verify.py, which reads them with
 * independent PDF libraries. `MSIGN_PDF_EXTRA=<folder>` signs further local PDFs into that folder too.
 */
class PdfCorpusTest {
    private class Expectation(val result: String, val pages: Int, val field: String, val xref: String, val stamp: Boolean)

    private val folder = File(SpecFiles.repoRoot, "spec/pdf/corpus")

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

    private fun manifest(): List<Pair<String, Expectation>> {
        val files = MiniJson.parse(SpecFiles.read("spec/pdf/corpus/manifest.json")).obj("files")
        return files.keys.sorted().map { name ->
            val entry = files[name] as Map<*, *>
            name to Expectation(entry["result"] as? String ?: "", (entry["pages"] as? Long ?: 0).toInt(), entry["field"] as? String ?: "",
                entry["xref"] as? String ?: "", entry["stamp"] as? Boolean ?: false)
        }
    }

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
        val files = manifest()
        assertTrue(files.size >= 40)
        val failures = ArrayList<String>()
        for ((name, expectation) in files) {
            val original = File(folder, "$name.pdf").readBytes()
            try {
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
