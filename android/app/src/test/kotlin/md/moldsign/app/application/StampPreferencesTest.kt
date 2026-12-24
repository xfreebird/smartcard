package md.moldsign.app.application

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem
import md.moldsign.core.PdfStampPlacement
import md.moldsign.core.decodeHex
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.ByteArrayOutputStream
import java.io.File

/** The remembered reason and look of a stamp, and the check of a picture file before it is kept. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class StampPreferencesTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val svg = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10" fill="#003399"/></svg>""".toByteArray()

    private fun file(name: String, bytes: ByteArray) = Uri.fromFile(File(app.cacheDir, name).apply { writeBytes(bytes) })

    @Test fun defaults() {
        val preferences = StampPreferences(app)
        assertEquals(PdfSignatureReason.Standard, preferences.reason)
        assertEquals(PdfStampEmblem.CoatOfArms, preferences.emblem)
        assertTrue(preferences.showsAppName)
        assertNull(preferences.pictureFile)
        assertEquals(PdfStampPlacement(reason = PdfSignatureReason.Standard), preferences.apply(PdfStampPlacement()))
    }

    /**
     * The regression: a website's request opened the editor with an empty stamp, and Apply then saved the coat of
     * arms and the app's line over what the person had chosen.
     */
    @Test fun aWebsiteRequestStartsWithTheLastLookAndLeavesItAsItWas() {
        val preferences = StampPreferences(app)
        preferences.remember(PdfStampPlacement(reason = PdfSignatureReason.Custom("Verificat juridic"), emblem = PdfStampEmblem.None, showsAppName = false))

        val request = StampPreferences(app).requestStamp()
        assertEquals(PdfStampEmblem.None, request.emblem)
        assertFalse(request.showsAppName)
        assertNull("the app's own reason is not the request's", request.reason)
        assertEquals(PdfStampPlacement(emblem = PdfStampEmblem.None, showsAppName = false), request)

        // Apply without touching anything.
        preferences.remember(request)
        assertEquals(PdfStampEmblem.None, StampPreferences(app).emblem)
        assertFalse(StampPreferences(app).showsAppName)
        assertEquals("kept for the app's own documents", PdfSignatureReason.Custom("Verificat juridic"), StampPreferences(app).reason)

        // The SVG file chosen last comes with it.
        preferences.emblem = PdfStampEmblem.Svg(svg)
        assertEquals(PdfStampEmblem.Svg(svg), StampPreferences(app).requestStamp().emblem)

        // What the person changes in the editor of a request is a choice like any other.
        preferences.remember(StampPreferences(app).requestStamp().copy(reason = PdfSignatureReason.Approved, emblem = PdfStampEmblem.CoatOfArms, showsAppName = true))
        assertEquals(PdfSignatureReason.Approved, StampPreferences(app).reason)
        assertEquals(PdfStampEmblem.CoatOfArms, StampPreferences(app).emblem)
        assertTrue(StampPreferences(app).showsAppName)
    }

    /** What the editor is given for a website's document: the broker's pending item. */
    @Test fun theBrowserStampEditorOpensWithTheLastLookAndNoReason() {
        StampPreferences(app).remember(PdfStampPlacement(reason = PdfSignatureReason.Custom("Verificat juridic"), emblem = PdfStampEmblem.None, showsAppName = false))
        val broker = StampBroker(app)
        broker.enabled = true
        val identity = md.moldsign.core.CertificateSummary.parse(md.moldsign.core.ChainCerts.chain.first())
        var offered: PdfStampPlacement? = null
        val answer = Thread {
            val end = System.currentTimeMillis() + 30_000
            while (broker.pending.value == null && System.currentTimeMillis() < end) Thread.sleep(5)
            val pending = broker.pending.value ?: return@Thread
            offered = pending.item.stamp
            pending.answer(md.moldsign.core.PdfStampDecision.Cancel)
        }.apply { start() }
        assertEquals(md.moldsign.core.PdfStampDecision.Cancel,
            broker.obtain(md.moldsign.core.Document("cerere.pdf", "%PDF-1.7\n".toByteArray()), identity, "https://msign.gov.md"))
        answer.join(30_000)
        assertEquals(PdfStampPlacement(emblem = PdfStampEmblem.None, showsAppName = false), offered)
        assertNull(offered?.reason)
    }

    /** [count] pages of 600 × 800 points (objects 10, 11, …); [mark] tells two files of one length apart. */
    private fun pagesPdf(count: Int, mark: String): ByteArray {
        val objects = listOf(1 to "<< /Type /Pages /Kids [${(0 until count).joinToString(" ") { "${10 + it} 0 R" }}] /Count $count /MediaBox [0 0 600 800] >>") +
            (0 until count).map { 10 + it to "<< /Type /Page /Parent 1 0 R >>" } + (20 to "<< /Type /Catalog /Pages 1 0 R /Mark ($mark) >>")
        val out = StringBuilder("%PDF-1.7\n")
        val offsets = HashMap<Int, Int>()
        for ((number, body) in objects) {
            offsets[number] = out.length
            out.append("$number 0 obj\n$body\nendobj\n")
        }
        val table = out.length
        out.append("xref\n0 21\n0000000000 65535 f \n")
        for (number in 1..20) out.append(offsets[number]?.let { String.format(java.util.Locale.ROOT, "%010d 00000 n \n", it) } ?: "0000000000 65535 f \n")
        out.append("trailer\n<< /Size 21 /Root 20 0 R >>\nstartxref\n$table\n%%EOF\n")
        return out.toString().toByteArray(Charsets.ISO_8859_1)
    }

    /**
     * A website's batch through the app's own pieces and the simulated card: the bridge asks the broker, the
     * editor's answer puts the stamp top left on page 1 and bottom right on page 3, the next document that has the
     * pages is signed with the same places without the editor, and a shorter one opens the editor again. One
     * consent and PIN entry cover the batch; cancelling the editor cancels the request.
     */
    @Test fun aWebsiteBatchSignsEachPageAtItsOwnPlaceAndAsksAgainForAShorterDocument() {
        val topLeft = md.moldsign.core.PdfStampRect(0.05, 0.05, 0.3, 0.1)
        val bottomRight = md.moldsign.core.PdfStampRect(0.65, 0.85, 0.3, 0.1)
        // On a 600 × 800 page the editor preserves the 240:96 artwork ratio, so each stamp is 180 × 72.
        val topLeftRect = "30.00000 688.00000 210.00000 760.00000"
        val bottomRightRect = "390.00000 48.00000 570.00000 120.00000"
        val portal = "https://msign.gov.md"
        val eid = md.moldsign.core.TestEidCard("TEST SEMNATAR")
        val identity = md.moldsign.core.CertificateSummary.parse(eid.certificate)
        val service = md.moldsign.core.CardSigningService(
            md.moldsign.core.TransportProvider { eid.transport() },
            kotlinx.coroutines.flow.MutableStateFlow(md.moldsign.core.ReaderState.NoReader),
            // No timestamp server is asked: a token of the right shape is enough for the file.
            pades = md.moldsign.core.PadesCmsSigner(object : md.moldsign.core.TrustServices {
                override fun timestamp(messageImprint: ByteArray): ByteArray = "301206092A864886F70D010702A0053003020103".decodeHex()
                override fun fetchCrl(url: String): ByteArray = throw UnsupportedOperationException()
                override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = throw UnsupportedOperationException()
            }),
            chainDer = md.moldsign.core.ChainCerts.chain,
        )
        val broker = StampBroker(app)
        broker.enabled = true
        var consents = 0
        val routes = md.moldsign.core.SigningBridgeRoutes(service, { listOf(md.moldsign.core.BridgeCard("reader-1", identity)) },
            md.moldsign.core.Consent { consents++; md.moldsign.core.ConsentResult.Pin(eid.pin.toCharArray()) }, pollTimeoutMs = 60_000,
            previewPdfEnabled = { broker.enabled },
            previewPdf = { document, certificate, origin -> broker.obtain(document, certificate, origin) })

        // The person at the editor, as the screen drives its state: chosen pages, places of their own, Apply.
        val shown = java.util.concurrent.CopyOnWriteArrayList<Int>()
        val cancels = java.util.concurrent.atomic.AtomicBoolean(false)
        val failure = java.util.concurrent.atomic.AtomicReference<Throwable?>(null)
        fun apply(pending: StampBroker.Pending): md.moldsign.core.PdfStampDecision {
            val bytes = File(requireNotNull(pending.item.doc.uri.path)).readBytes()
            val pages = requireNotNull(md.moldsign.core.PdfStampDocument.pageSizes(bytes)).size
            shown += pages
            if (cancels.get()) return md.moldsign.core.PdfStampDecision.Cancel
            val digest = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
            var state = md.moldsign.app.presentation.StampEditorState.start(pending.item.stamp, md.moldsign.core.PdfStampLanguage.RO) { error("a request brings its stamp") }
                .loaded(pages, digest).select(md.moldsign.app.presentation.StampEditorState.Mode.ChosenPages)
            // Pages 1 and 3 where there are three; on a shorter document pages 1 and 2.
            val other = if (pages >= 3) 2 else 1
            state = state.copy(pagesText = "1, ${other + 1}").withSamePlace(false)
            state = state.viewing(other).editPlace(other) { bottomRight }.viewing(0).editPlace(0) { topLeft }
            return md.moldsign.core.PdfStampDecision.Proceed(state.result())
        }
        val finished = java.util.concurrent.atomic.AtomicBoolean(false)
        val person = Thread {
            while (!finished.get()) {
                val pending = broker.pending.value
                if (pending == null) { Thread.sleep(2); continue }
                pending.answer(try { apply(pending) } catch (error: Throwable) { failure.set(error); md.moldsign.core.PdfStampDecision.Cancel })
                while (!finished.get() && broker.pending.value === pending) Thread.sleep(2)
            }
        }.apply { isDaemon = true; start() }

        fun request(method: String, path: String, query: String?, body: String = "") =
            md.moldsign.core.BridgeRequest(method, path, query, mapOf("host" to "localhost.cts.md:18443", "origin" to portal), body.toByteArray())
        var session: String? = null
        fun post(pdf: ByteArray): String {
            val encoder = java.util.Base64.getEncoder()
            val body = """{"data":"${encoder.encodeToString(pdf)}","contentType":"Pdf","certificate":{"certificateBase64":"${encoder.encodeToString(eid.certificate)}"}}"""
            val created = routes.handle(request("POST", "/sign/data", session?.let { "use_pin_session=$it" }, body))
            assertEquals(201, created.status)
            return created.headers.first { it.first == "sessionId" }.second.also { if (session == null) session = it }
        }
        /** The stamps of the signed file: kind, page and rectangle of each annotation the signature added. */
        fun sign(pdf: ByteArray): List<String> {
            val result = routes.handle(request("GET", "/sign/data/PKCS11/${post(pdf)}/Any", "keep_pin_session=1"))
            val text = String(result.body, Charsets.UTF_8)
            assertEquals(text.take(300), 200, result.status)
            val signed = java.util.Base64.getDecoder().decode(text.substringAfter("\"base64File\":\"").substringBefore('"'))
            assertArrayEquals("the document itself is untouched", pdf, signed.copyOf(pdf.size))
            val reports = md.moldsign.core.OfflineValidator().verifyPdf(signed)
            assertEquals("one signature", 1, reports.size)
            assertTrue(reports.single().integrityOk && reports.single().signatureOk)
            val update = String(signed, pdf.size, signed.size - pdf.size, Charsets.ISO_8859_1)
            assertEquals("one signature", 1, update.split("/ByteRange").size - 1)
            return Regex("""/Subtype /(Widget|Stamp|Link) (?:/Parent \d+ 0 R )?/P (\d+) 0 R /Rect \[([^\]]*)]""").findAll(update)
                .map { "${it.groupValues[1]} on page ${it.groupValues[2].toInt() - 9}: ${it.groupValues[3]}" }.toList()
        }
        try {
            val pagesOneAndThree = listOf("Widget on page 1: $topLeftRect", "Stamp on page 3: $bottomRightRect", "Link on page 3: $bottomRightRect")
            assertEquals(pagesOneAndThree, sign(pagesPdf(3, "first")))
            assertEquals(listOf(3), shown.toList())
            // Another document with the pages: the same places, no editor. Pages 2 and 4 show nothing.
            assertEquals(pagesOneAndThree, sign(pagesPdf(4, "second")))
            assertEquals(listOf(3), shown.toList())
            // A document without page 3: the editor opens again, and its answer is what this document gets.
            val pagesOneAndTwo = listOf("Widget on page 1: $topLeftRect", "Stamp on page 2: $bottomRightRect", "Link on page 2: $bottomRightRect")
            assertEquals(pagesOneAndTwo, sign(pagesPdf(2, "third")))
            assertEquals(listOf(3, 2), shown.toList())
            // That answer is the batch's now, and fits the next document.
            assertEquals(pagesOneAndTwo, sign(pagesPdf(3, "fourth")))
            assertEquals(listOf(3, 2), shown.toList())
            assertEquals("one consent and one PIN entry for the batch", 1, consents)
            assertEquals("one signature for each document", 4, eid.signatures)

            // Cancelling the editor cancels the request: nothing is signed without the stamp instead.
            cancels.set(true)
            val refused = routes.handle(request("GET", "/sign/data/PKCS11/${post(pagesPdf(1, "fifth"))}/Any", "keep_pin_session=1"))
            assertEquals(400, refused.status)
            assertEquals(listOf(3, 2, 1), shown.toList())
            assertEquals(4, eid.signatures)
            assertEquals(1, consents)
            assertNull(failure.get())
            assertNull("no request is left open", broker.pending.value)
        } finally {
            finished.set(true)
            routes.close()
            person.join(30_000)
        }
    }

    @Test fun choicesSurviveANewStart() {
        assertTrue("the sample is a picture the stamp can show", PdfStampEmblem.canUse(svg))
        for (reason in listOf(PdfSignatureReason.Approved, PdfSignatureReason.Endorsed, PdfSignatureReason.Custom("Verificat de contabilitate"), PdfSignatureReason.Standard)) {
            StampPreferences(app).reason = reason
            assertEquals(reason, StampPreferences(app).reason)
        }
        StampPreferences(app).emblem = PdfStampEmblem.None
        assertEquals(PdfStampEmblem.None, StampPreferences(app).emblem)
        StampPreferences(app).showsAppName = false
        assertFalse(StampPreferences(app).showsAppName)

        StampPreferences(app).emblem = PdfStampEmblem.Svg(svg)
        assertEquals(PdfStampEmblem.Svg(svg), StampPreferences(app).emblem)
        assertArrayEquals(svg, File(app.filesDir, "stamp/picture.svg").readBytes())
        val stored = app.getSharedPreferences("pdf-stamps", Context.MODE_PRIVATE).all
        assertEquals("the file's bytes are not a preference", "svg", stored["stampEmblem"])
        assertFalse(stored.values.any { it.toString().contains("<svg") })

        // Another choice keeps the file for the next time "SVG file" is picked.
        StampPreferences(app).emblem = PdfStampEmblem.CoatOfArms
        assertEquals(PdfStampEmblem.CoatOfArms, StampPreferences(app).emblem)
        assertArrayEquals(svg, StampPreferences(app).pictureFile)
    }

    @Test fun aLostPictureFileFallsBackToTheCoatOfArms() {
        StampPreferences(app).emblem = PdfStampEmblem.Svg(svg)
        assertTrue(File(app.filesDir, "stamp/picture.svg").delete())
        assertEquals(PdfStampEmblem.CoatOfArms, StampPreferences(app).emblem)
    }

    @Test fun applyRemembersTheLookAndAReasonThatWasChosen() {
        val preferences = StampPreferences(app)
        preferences.remember(PdfStampPlacement(reason = PdfSignatureReason.Approved, emblem = PdfStampEmblem.None, showsAppName = false))
        val fresh = StampPreferences(app).apply(PdfStampPlacement(page = 3, allPages = true))
        assertEquals(PdfSignatureReason.Approved, fresh.reason)
        assertEquals(PdfStampEmblem.None, fresh.emblem)
        assertFalse(fresh.showsAppName)
        assertEquals("only the look is remembered", 3, fresh.page)
        assertTrue(fresh.allPages)

        // A website's stamp has no reason of its own: the remembered one stays.
        preferences.remember(PdfStampPlacement(reason = null, emblem = PdfStampEmblem.CoatOfArms, showsAppName = true))
        assertEquals(PdfSignatureReason.Approved, preferences.reason)
        assertEquals(PdfStampEmblem.CoatOfArms, preferences.emblem)
        assertTrue(preferences.showsAppName)
    }

    @Test fun aPictureFileIsCheckedBeforeItIsUsed() {
        val resolver = app.contentResolver
        assertEquals(PdfStampEmblem.Svg(svg), StampPicture.read(resolver, file("arms.svg", svg)))
        assertNull("text is not drawn", StampPicture.read(resolver, file("text.svg", "<svg><text>x</text></svg>".toByteArray())))
        assertNull("not an SVG file", StampPicture.read(resolver, file("photo.svg", byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47))))
        assertNull("no file", StampPicture.read(resolver, Uri.fromFile(File(app.cacheDir, "missing.svg"))))

        // One byte over the limit: refused by its size, although the picture itself could be drawn.
        val padding = ByteArray(StampPicture.MAXIMUM_SIZE + 1 - svg.size) { ' '.code.toByte() }
        val large = svg.copyOfRange(0, svg.size - 6) + padding + "</svg>".toByteArray()
        assertEquals(StampPicture.MAXIMUM_SIZE + 1, large.size)
        assertNull(StampPicture.read(resolver, file("large.svg", large)))
        val atLimit = svg.copyOfRange(0, svg.size - 6) + padding.copyOf(padding.size - 1) + "</svg>".toByteArray()
        assertEquals(PdfStampEmblem.Svg(atLimit), StampPicture.read(resolver, file("limit.svg", atLimit)))
    }

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun pngAndJpegBecomeBoundedCustomImagesAndCanBeRemoved() {
        val preferences = StampPreferences(app)
        preferences.emblem = PdfStampEmblem.Svg(svg)
        val bitmap = Bitmap.createBitmap(1200, 600, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(0x80FF0000.toInt())
        for (format in listOf(Bitmap.CompressFormat.PNG, Bitmap.CompressFormat.JPEG)) {
            val encoded = ByteArrayOutputStream()
            assertTrue(bitmap.compress(format, 90, encoded))
            val original = encoded.toByteArray()
            val image = StampPicture.read(app.contentResolver, file("image", original)) as PdfStampEmblem.Raster
            assertEquals(300, image.width)
            assertEquals(150, image.height)
            if (format == Bitmap.CompressFormat.PNG) assertEquals(0x80FF0000.toInt(), image.pixels.first())
            preferences.emblem = image
            assertNull(preferences.pictureFile)
            assertEquals(image, StampPreferences(app).requestStamp().emblem)
            val stored = File(app.filesDir, "stamp/picture.png").readBytes()
            assertArrayEquals("89504E470D0A1A0A".decodeHex(), stored.copyOf(8))
            assertTrue(stored.size <= StampPicture.MAXIMUM_SIZE)
            assertNull(StampRaster.decode(original.copyOf(original.size - 1)))
            assertNull(StampRaster.decode(stored.also { it[17] = (it[17].toInt() xor 1).toByte() }))
            preferences.emblem = PdfStampEmblem.None
            assertEquals(image, StampPreferences(app).customPicture)
        }
        preferences.emblem = requireNotNull(preferences.customPicture)
        assertTrue(preferences.removeCustomPicture())
        assertNull(StampPreferences(app).customPicture)
        assertEquals(PdfStampEmblem.CoatOfArms, StampPreferences(app).emblem)
    }

    @Test fun aProviderThatHidesTheSizeIsReadOnlyUpToTheLimit() {
        val uri = Uri.parse("content://test.documents/large.svg")
        var read = 0L
        val endless = object : java.io.InputStream() {
            override fun read(): Int { read++; return ' '.code }
        }
        org.robolectric.Shadows.shadowOf(app.contentResolver).registerInputStream(uri, endless)
        assertNull(StampPicture.read(app.contentResolver, uri))
        assertTrue("stopped after the limit ($read bytes)", read <= StampPicture.MAXIMUM_SIZE + 65536L)
    }
}
