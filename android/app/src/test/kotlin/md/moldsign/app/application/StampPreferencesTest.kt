package md.moldsign.app.application

import android.app.Application
import android.content.Context
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem
import md.moldsign.core.PdfStampPlacement
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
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
        assertArrayEquals(svg, StampPicture.read(resolver, file("arms.svg", svg)))
        assertNull("text is not drawn", StampPicture.read(resolver, file("text.svg", "<svg><text>x</text></svg>".toByteArray())))
        assertNull("not an SVG file", StampPicture.read(resolver, file("photo.svg", byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47))))
        assertNull("no file", StampPicture.read(resolver, Uri.fromFile(File(app.cacheDir, "missing.svg"))))

        // One byte over the limit: refused by its size, although the picture itself could be drawn.
        val padding = ByteArray(StampPicture.MAXIMUM_SIZE + 1 - svg.size) { ' '.code.toByte() }
        val large = svg.copyOfRange(0, svg.size - 6) + padding + "</svg>".toByteArray()
        assertEquals(StampPicture.MAXIMUM_SIZE + 1, large.size)
        assertNull(StampPicture.read(resolver, file("large.svg", large)))
        val atLimit = svg.copyOfRange(0, svg.size - 6) + padding.copyOf(padding.size - 1) + "</svg>".toByteArray()
        assertEquals(StampPicture.MAXIMUM_SIZE, StampPicture.read(resolver, file("limit.svg", atLimit))?.size)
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
