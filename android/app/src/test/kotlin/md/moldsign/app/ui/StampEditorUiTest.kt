package md.moldsign.app.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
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
import md.moldsign.core.PdfStampRect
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

    /** Where the stamp is drawn on the page on screen, or null when that page shows none. */
    private fun stampBounds(): Rect? {
        compose.waitForIdle()
        return compose.onAllNodes(androidx.compose.ui.test.hasTestTag("stamp.preview")).fetchSemanticsNodes().firstOrNull()?.boundsInRoot
    }

    /** Drags the stamp of the page on screen with a finger. A drag past the page's edge leaves it at the edge. */
    private fun dragStamp(x: Float, y: Float) {
        tag("stamp.preview").performTouchInput {
            down(center)
            moveBy(Offset(x, y))
            up()
        }
        compose.waitForIdle()
    }

    private fun turnPage(next: Boolean, to: Int) {
        clickDescription(string(if (next) R.string.stamp_next_page else R.string.stamp_previous_page))
        until("page $to") { shows("$to / 9") }
    }

    // The stamp as a new one starts, and where a drag far past the top left or the bottom right corner leaves it.
    private val startPlace = PdfStampRect(0.06, 0.72, 0.40, 0.113)
    private val topLeft = PdfStampRect(0.0, 0.0, 0.40, 0.113)
    private val bottomRight = PdfStampRect(1 - 0.40, 1 - 0.113, 0.40, 0.113)

    /**
     * Pages 1 and 3 chosen, "Same place on every page" turned off, the stamp dragged to the top left on page 1 and
     * to the bottom right on page 3. Returns where the two stamps are drawn; page 1 is on screen at the end.
     */
    private fun placeOnPagesOneAndThree(): Pair<Rect, Rect> {
        until("the stamp on the first page") { showsTag("stamp.preview") }
        assertFalse("a stamp on one page has one place: nothing to switch", showsTag("stamp.samePlace"))
        clickTag("stamp.mode.ChosenPages")
        awaitTag("stamp.pages")
        tag("stamp.pages").performTextReplacement("1, 3")
        awaitTag("stamp.samePlace")
        tag("stamp.samePlace").assertIsOn()
        assertFalse(showsTag("stamp.ownPlace"))
        clickTag("stamp.samePlace")
        tag("stamp.samePlace").assertIsOff()
        awaitTag("stamp.ownPlace")
        assertTrue(shows(string(R.string.stamp_own_place_hint)))
        drawAll()

        val start = stampBounds()!!
        dragStamp(-5000f, -5000f)
        val first = stampBounds()!!
        assertTrue("page 1: $start to $first", first.left < start.left && first.top < start.top)
        turnPage(next = true, to = 2)
        until("page 2 without a stamp") { stampBounds() == null }
        turnPage(next = true, to = 3)
        // Page 3 did not follow page 1: it shows the stamp where it stood.
        until("the stamp on page 3 where it was") { stampBounds() == start }
        dragStamp(5000f, 5000f)
        val third = stampBounds()!!
        assertTrue("page 3: $start to $third", third.left > start.left && third.top > start.top)
        drawAll()
        // Back over page 2 to page 1: its stamp is where it was put, and page 3's when the page comes back.
        turnPage(next = false, to = 2)
        turnPage(next = false, to = 1)
        until("the stamp of page 1 where it was put") { stampBounds() == first }
        turnPage(next = true, to = 2)
        turnPage(next = true, to = 3)
        until("the stamp of page 3 where it was put") { stampBounds() == third }
        turnPage(next = false, to = 2)
        turnPage(next = false, to = 1)
        until("page 1 again") { stampBounds() == first }
        return first to third
    }

    @Test fun eachPageKeepsItsOwnPlaceFromTheEditorToTheSigner() {
        launch(capture = false).use { scenario ->
            openEditor(scenario)
            val (first, third) = placeOnPagesOneAndThree()

            clickTag("stamp.apply")
            awaitText(string(R.string.file_stamp_pages, "1, 3"))
            val stamp = stampOf(scenario)!!
            assertEquals("the field is on the page that was on screen", 0, stamp.page)
            assertEquals(listOf(2), stamp.otherPages)
            assertEquals(mapOf(0 to topLeft, 2 to bottomRight), stamp.pagePlaces)
            assertEquals("a page that is not moved keeps the shared place", startPlace, stamp.place)
            assertEquals(listOf(0, 2), stamp.stampedPages(9))

            // Editing it again: the switch is off and each page shows its own place.
            openEditor(scenario, R.string.stamp_edit)
            awaitTag("stamp.samePlace")
            tag("stamp.samePlace").assertIsOff()
            assertTrue(showsTag("stamp.ownPlace"))
            until("the stamp of page 1 where it was put") { stampBounds() == first }
            turnPage(next = true, to = 2)
            turnPage(next = true, to = 3)
            until("the stamp of page 3 where it was put") { stampBounds() == third }
            clickText(string(R.string.action_cancel))
            assertEquals(stamp, stampOf(scenario))

            clickTag("sign.submit")
            until("the signature") { signing.signed.size == 1 }
            assertEquals(listOf<md.moldsign.core.PdfStampPlacement?>(stamp), signing.stamps)
        }
    }

    @Test fun theSamePlaceAgainTakesThePlaceOfThePageOnScreen() {
        launch(capture = false).use { scenario ->
            openEditor(scenario)
            placeOnPagesOneAndThree()
            // Page 1 is on screen: page 3 comes to the top left too.
            clickTag("stamp.samePlace")
            tag("stamp.samePlace").assertIsOn()
            compose.waitUntil(30_000) { !showsTag("stamp.ownPlace") }
            val together = stampBounds()!!
            turnPage(next = true, to = 2)
            turnPage(next = true, to = 3)
            until("page 3 at the place of page 1") { stampBounds() == together }
            drawAll()

            clickTag("stamp.apply")
            awaitText(string(R.string.file_stamp_pages, "1, 3"))
            val stamp = stampOf(scenario)!!
            assertEquals(emptyMap<Int, PdfStampRect>(), stamp.pagePlaces)
            assertEquals(topLeft, stamp.place)
            assertEquals(listOf(2, 0), stamp.stampedPages(9))

            // One place again: the editor opens with the switch on.
            openEditor(scenario, R.string.stamp_edit, page = 3)
            awaitTag("stamp.samePlace")
            tag("stamp.samePlace").assertIsOn()
            assertFalse(showsTag("stamp.ownPlace"))
            clickText(string(R.string.action_cancel))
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

            // Nothing was chosen before: the system's file picker accepts all three supported image formats.
            clickTag("stamp.picture")
            clickMenuItem(string(R.string.stamp_picture_choose))
            var request: Intent? = null
            until("the file picker") {
                scenario.onActivity { request = shadowOf(it).peekNextStartedActivityForResult()?.intent }
                request != null
            }
            assertEquals(Intent.ACTION_OPEN_DOCUMENT, request!!.action)
            assertArrayEquals(arrayOf("image/svg+xml", "image/png", "image/jpeg"), request!!.getStringArrayExtra(Intent.EXTRA_MIME_TYPES))
            answerPicker(scenario, file("text.svg", "<svg><text>x</text></svg>".toByteArray()))
            until("the refusal") { showsTag("stamp.picture.refused") }
            assertTrue(shows(string(R.string.stamp_picture_invalid)))
            assertFalse("the picture stays what it was", shows(string(R.string.stamp_picture_file)))
            drawAll()

            clickTag("stamp.picture")
            clickMenuItem(string(R.string.stamp_picture_choose))
            until("the file picker again") {
                var open = false
                scenario.onActivity { open = shadowOf(it).peekNextStartedActivityForResult() != null }
                open
            }
            answerPicker(scenario, file("logo.svg", svg))
            until("the chosen file") { shows(string(R.string.stamp_picture_file)) }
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
