package md.moldsign.app.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.performTextReplacement
import md.moldsign.app.MainActivity
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.ShadowPdfRenderer
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File

/**
 * The stamp editor in the real (non-demo) app with fake card adapters: the pages a stamp goes on, its reason,
 * its picture and the app's line, from the document row to what the signer receives. Pages come from
 * [ShadowPdfRenderer]: the editor's own logic runs, the drawing of a PDF does not.
 */
@Config(shadows = [ShadowPdfRenderer::class, ShadowPdfRenderer.ShadowPage::class])
class StampEditorUiTest : AppUiTest() {
    private val signing = FakeSigningService()
    private val readers = FakeReaderGateway()
    private val svg = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10" fill="#003399"/></svg>""".toByteArray()

    @Before fun realGraph() {
        FakeMediaStore.install()
        ShadowPdfRenderer.pages = 9
        installContainer(AppContainer(app, signingFactory = { signing }, readerFactory = { _, _ -> readers }))
        md.moldsign.app.testing.awaitReadyCard(app.container)
    }

    private fun file(name: String, body: ByteArray) = Uri.fromFile(File(app.filesDir, name).apply { writeBytes(body) })
    private fun vm(activity: MainActivity) = androidx.lifecycle.ViewModelProvider(activity)[MainViewModel::class.java]

    /** One PDF in the queue and its stamp editor open on [page], the nine pages read. */
    private fun openEditor(scenario: androidx.test.core.app.ActivityScenario<MainActivity>, menuItem: Int = R.string.stamp_add, page: Int = 1) {
        if (!showsTag("sign.submit")) {
            clickTag("sign.method")
            clickTag("sign.reader")
            clickTag("sign.pickFiles")
            answerPicker(scenario, file("contract.pdf", "%PDF-1.7\n%%EOF\n".toByteArray()))
            awaitTag("sign.submit")
        }
        clickDescription(string(R.string.file_options))
        clickMenuItem(string(menuItem))
        awaitText(string(R.string.stamp_title))
        until("page $page of the document") { shows("$page / 9") }
    }

    private fun stampOf(scenario: androidx.test.core.app.ActivityScenario<MainActivity>): md.moldsign.core.PdfStampPlacement? {
        var stamp: md.moldsign.core.PdfStampPlacement? = null
        scenario.onActivity { stamp = vm(it).signItems.value.single().stamp }
        return stamp
    }

    @Test fun chosenPagesReasonPictureAndAppLineReachTheSigner() {
        launch(capture = false).use { scenario ->
            openEditor(scenario)
            // The page is drawn on a worker; the stamp lies on it.
            until("the stamp on the first page") { showsTag("stamp.preview") }
            drawAll()

            // A list of pages: wrong for this document, it says so with the page count and blocks Apply.
            clickTag("stamp.mode.ChosenPages")
            awaitTag("stamp.pages")
            assertTrue(shows(string(R.string.stamp_pages_hint)))
            tag("stamp.apply").assertIsEnabled()
            tag("stamp.pages").performTextReplacement("1, 3, 12")
            awaitTag("stamp.pages.invalid")
            assertTrue(shows(string(R.string.stamp_pages_invalid, 9)))
            tag("stamp.apply").assertIsNotEnabled()
            drawAll()
            tag("stamp.pages").performTextReplacement("1, 3, 5-7")
            compose.waitUntil(30_000) { !showsTag("stamp.pages.invalid") }
            tag("stamp.apply").assertIsEnabled()

            // The look of the stamp.
            clickTag("stamp.look")
            awaitTag("reason.kind")
            clickTag("reason.kind")
            clickMenuItem(string(R.string.reason_approved))
            clickTag("stamp.picture")
            clickMenuItem(string(R.string.stamp_picture_none))
            clickTag("stamp.appLine")
            drawAll()
            clickTag("settings.close")
            compose.waitUntil(30_000) { !showsTag("settings.task") }
            drawAll()

            clickTag("stamp.apply")
            awaitText(string(R.string.file_stamp_pages, "1, 3, 5-7"))
            val stamp = stampOf(scenario)!!
            assertEquals("the field is on the page that was on screen", 0, stamp.page)
            assertEquals(listOf(2, 4, 5, 6), stamp.otherPages)
            assertFalse(stamp.allPages)
            assertEquals(PdfSignatureReason.Approved, stamp.reason)
            assertEquals(PdfStampEmblem.None, stamp.emblem)
            assertFalse(stamp.showsAppName)
            assertTrue("bound to the document it was placed on", stamp.documentSHA256?.length == 64)

            // The next stamp starts from this look.
            val preferences = app.container.stampPreferences
            assertEquals(PdfSignatureReason.Approved, preferences.reason)
            assertEquals(PdfStampEmblem.None, preferences.emblem)
            assertFalse(preferences.showsAppName)

            // Editing it again shows the same list.
            openEditor(scenario, R.string.stamp_edit)
            awaitTag("stamp.pages")
            assertTrue(shows("1, 3, 5-7"))
            clickText(string(R.string.action_cancel))

            clickTag("sign.submit")
            until("the signature") { signing.signed.size == 1 }
            assertEquals(listOf<md.moldsign.core.PdfStampPlacement?>(stamp), signing.stamps)
            assertEquals(listOf<PdfSignatureReason>(PdfSignatureReason.Approved), signing.reasons)
        }
    }

    @Test fun onePageAllPagesAndNoStamp() {
        launch(capture = false).use { scenario ->
            openEditor(scenario)
            clickDescription(string(R.string.stamp_next_page))
            until("the second page") { shows("2 / 9") }
            clickTag("stamp.apply")
            awaitText("${string(R.string.file_stamp_page)} 2")
            assertEquals(1, stampOf(scenario)!!.page)
            assertEquals("the standard reason is the remembered one at first", PdfSignatureReason.Standard, stampOf(scenario)!!.reason)

            // A stamp that is edited opens on its own page.
            openEditor(scenario, R.string.stamp_edit, page = 2)
            clickTag("stamp.mode.AllPages")
            assertFalse(showsTag("stamp.pages"))
            clickTag("stamp.apply")
            awaitText(string(R.string.file_stamp_all))
            assertTrue(stampOf(scenario)!!.allPages)

            openEditor(scenario, R.string.stamp_edit, page = 2)
            clickTag("stamp.mode.Off")
            assertFalse("no stamp has no look to choose", showsTag("stamp.look"))
            clickTag("stamp.apply")
            awaitText(string(R.string.file_stamp_off))
            assertEquals(null, stampOf(scenario))
        }
    }

    @Test fun anSvgFileIsCheckedWhenItIsChosen() {
        launch(capture = false).use { scenario ->
            openEditor(scenario)
            clickTag("stamp.look")
            awaitTag("stamp.picture")

            // Nothing was chosen before: the system's file picker opens, asking for SVG files.
            clickTag("stamp.picture")
            clickMenuItem(string(R.string.stamp_picture_file))
            var request: Intent? = null
            until("the file picker") {
                scenario.onActivity { request = shadowOf(it).peekNextStartedActivityForResult()?.intent }
                request != null
            }
            assertEquals(Intent.ACTION_OPEN_DOCUMENT, request!!.action)
            assertArrayEquals(arrayOf("image/svg+xml"), request!!.getStringArrayExtra(Intent.EXTRA_MIME_TYPES))
            answerPicker(scenario, file("text.svg", "<svg><text>x</text></svg>".toByteArray()))
            until("the refusal") { showsTag("stamp.picture.refused") }
            assertTrue(shows(string(R.string.stamp_picture_invalid)))
            assertFalse("the picture stays what it was", showsTag("stamp.picture.choose"))
            drawAll()

            clickTag("stamp.picture")
            clickMenuItem(string(R.string.stamp_picture_file))
            until("the file picker again") {
                var open = false
                scenario.onActivity { open = shadowOf(it).peekNextStartedActivityForResult() != null }
                open
            }
            answerPicker(scenario, file("logo.svg", svg))
            until("the chosen file") { showsTag("stamp.picture.choose") }
            assertFalse(showsTag("stamp.picture.refused"))
            drawAll()
            clickTag("settings.close")
            compose.waitUntil(30_000) { !showsTag("settings.task") }

            clickTag("stamp.apply")
            awaitText("${string(R.string.file_stamp_page)} 1")
            assertEquals(PdfStampEmblem.Svg(svg), stampOf(scenario)!!.emblem)
            assertArrayEquals("kept for the next stamp, in the app's own files", svg, app.container.stampPreferences.pictureFile)
            assertEquals(PdfStampEmblem.Svg(svg), app.container.stampPreferences.emblem)
        }
    }

    @Test fun aProtectedPdfSaysSoInsteadOfAPreview() {
        ShadowPdfRenderer.pages = -1
        launch(capture = false).use { scenario ->
            clickTag("sign.method")
            clickTag("sign.reader")
            clickTag("sign.pickFiles")
            answerPicker(scenario, file("locked.pdf", "%PDF-1.7\n%%EOF\n".toByteArray()))
            awaitTag("sign.submit")
            clickDescription(string(R.string.file_options))
            clickMenuItem(string(R.string.stamp_add))
            until("the reason") { showsTag("stamp.error") }
            assertTrue(shows(string(R.string.error_pdf_encrypted)))
            tag("stamp.apply").assertIsNotEnabled()
            clickText(string(R.string.action_cancel))
        }
    }
}
