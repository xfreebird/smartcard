package md.moldsign.app.ui

import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import org.robolectric.RuntimeEnvironment
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTextReplacement
import android.Manifest
import kotlinx.coroutines.flow.MutableStateFlow
import md.moldsign.app.R
import md.moldsign.app.bridge.BridgeService
import org.robolectric.Shadows.shadowOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.annotation.Config

/** The embedded browser chrome (bookmarks, data reset), browser authentication choices and the tablet layout. */
class BrowserAndLayoutUiTest : AppUiTest() {
    @Test fun inAppBrowserBookmarksAndDataReset() {
        launch("one", "browser") { putExtra("capture_dialog", "browser-window") }.use {
            awaitText(string(R.string.browser_bookmarks))
            drawAll()
            clickDescription(string(R.string.browser_bookmarks))
            drawAll()
            clickText(string(R.string.browser_bookmark_manage))
            awaitText(string(R.string.browser_bookmark_manage))
            drawAll()
            clickText(string(R.string.browser_close))
            clickDescription(string(R.string.browser_bookmarks))
            clickText(string(R.string.browser_clear_data))
            awaitText(string(R.string.browser_clear_selected))
            drawAll()
            clickText(string(R.string.action_cancel))
            clickDescription(string(R.string.browser_reload))
            clickText(string(R.string.browser_home))
            awaitTag("browser.address")
        }
    }

    @Test fun savingAndEditingTheCurrentPageReturnsToTheWebView() {
        app.getSharedPreferences("browser-bookmarks", 0).edit().putString("items", "[]").commit()
        launch("one", "browser") { putExtra("capture_dialog", "browser-window") }.use {
            compose.mainClock.autoAdvance = false
            clickTag("browser.bookmarks")
            clickText(string(R.string.browser_save_page))
            tag("browser.bookmark.url").assertTextContains("https://msign.gov.md/#/")
            tag("browser.bookmark.title").performTextReplacement("My signing site")
            settle()
            clickText(string(R.string.browser_bookmark_save))
            awaitText(string(R.string.browser_home))
            clickTag("browser.bookmarks")
            awaitText("My signing site")
            clickText(string(R.string.browser_edit_current))
            tag("browser.bookmark.title").assertTextContains("My signing site")
            tag("browser.bookmark.title").performTextReplacement("Signing")
            settle()
            clickText(string(R.string.browser_bookmark_save))
            awaitText(string(R.string.browser_home))
            clickTag("browser.bookmarks")
            awaitText("Signing")
            assertTrue(!shows("My signing site"))
        }
    }

    @Test fun browserAuthenticationChoicesAndBridgeSwitch() {
        launch("one", "browser").use {
            awaitTag("browser.authentication")
            drawAll()
            assertTrue(shows(string(R.string.browser_service)))
            clickTag("browser.authentication")
            awaitTag("browser.method.reader")
            drawAll()
            clickTag("browser.method.reader")
            clickTag("browser.method.nfc")
            drawAll()
            clickText(string(R.string.action_close))
            clickText(string(R.string.government_sources_action))
            awaitText(string(R.string.government_independence_title))
            drawAll()
            clickText(string(R.string.government_notice_continue))
        }
    }

    // Reported on a phone: "External browser" wrapped and its half stood taller than "In app".
    @Test @Config(qualifiers = "w360dp-h780dp")
    fun theDestinationSwitchKeepsBothHalvesAlikeOnANarrowPhoneWithLargeText() {
        RuntimeEnvironment.setFontScale(1.3f)
        launch("one", "browser").use {
            awaitTag("browser.external")
            val inApp = bounds("browser.embedded")
            val external = bounds("browser.external")
            val address = bounds("browser.address")
            assertEquals(inApp.height, external.height, 0.5f)
            assertEquals(inApp.width, external.width, 1f)
            assertEquals("the switch spans the address field", address.width, external.right - inApp.left, 1f)
        }
    }

    @Test @Config(qualifiers = "w360dp-h780dp")
    fun theDestinationSwitchLabelsStayOnOneLineAtTheDefaultTextSize() {
        launch("one", "browser").use {
            awaitTag("browser.external")
            assertEquals(bounds("browser.embedded").height, bounds("browser.external").height, 0.5f)
            val external = compose.onNodeWithText(string(R.string.browser_external), useUnmergedTree = true)
                .fetchSemanticsNode().config[SemanticsProperties.Text]
            assertEquals(listOf(string(R.string.browser_external)), external.map { it.text })
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText(string(R.string.browser_external), useUnmergedTree = true)
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals(1, layouts.single().lineCount)
        }
    }

    private fun bounds(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot

    @Test fun tilesAndTypedAddressesGateBothDestinationsOnTheService() {
        launch("one", "browser").use {
            clickTag("browser.tile.builtin:https://mpass.gov.md/")
            awaitTag("browser.startAndOpen")
            assertTrue(shows("mpass.gov.md"))
            clickText(string(R.string.action_cancel))
            clickTag("browser.external")
            compose.onNodeWithTag("browser.address").performTextReplacement("example.org/path")
            clickDescription(string(R.string.browser_go))
            awaitTag("browser.startAndOpen")
            assertTrue(shows("example.org"))
            clickText(string(R.string.action_cancel))
            assertTrue(shows("example.org/path"))
        }
    }

    @Test fun confirmedExternalNavigationWaitsForHttpsThenOpensTheRequestedUrlOnce() {
        val shadow = shadowOf(app)
        shadow.grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        // The UI fixture never starts a real bridge. Deliver the listener's readiness signal explicitly.
        @Suppress("UNCHECKED_CAST")
        val ready = BridgeService::class.java.getDeclaredField("_running").let {
            it.isAccessible = true
            it.get(null) as MutableStateFlow<Boolean>
        }
        ready.value = false
        try {
            launch("one", "browser").use {
                clickTag("browser.external")
                while (shadow.nextStartedActivity != null) { /* drain the fixture launch */ }
                clickTag("browser.tile.builtin:https://mpass.gov.md/")
                clickTag("browser.startAndOpen")
                org.junit.Assert.assertNull(shadow.nextStartedActivity)
                ready.value = true
                until("the external MPass launch") { shadow.peekNextStartedActivity() != null }
                assertEquals("https://mpass.gov.md/", shadow.nextStartedActivity.dataString)
                settle()
                org.junit.Assert.assertNull(shadow.nextStartedActivity)
            }
        } finally {
            ready.value = false
        }
    }

    @Test fun manageOpensBlankAddAndConfirmsRemovalInASeparateDialog() {
        launch("one", "browser").use {
            compose.mainClock.autoAdvance = false
            clickTag("browser.bookmarks")
            clickText(string(R.string.browser_bookmark_manage))
            clickText(string(R.string.browser_bookmark_add))
            tag("browser.bookmark.title").performTextReplacement("My site")
            tag("browser.bookmark.url").performTextReplacement("https://mpass.gov.md")
            awaitText(string(R.string.browser_bookmark_duplicate))
            tag("browser.bookmark.url").performTextReplacement("https://example.org/path")
            settle()
            clickText(string(R.string.browser_bookmark_save))
            awaitText("My site")
            clickDescription("${string(R.string.action_remove)} My site")
            awaitText(string(R.string.browser_remove_bookmark))
            clickText(string(R.string.action_cancel))
            awaitText("My site")
            clickDescription("${string(R.string.action_remove)} My site")
            clickText(string(R.string.action_remove))
            assertTrue(!shows("My site"))
        }
    }

    @Test @Config(qualifiers = "w1280dp-h800dp")
    fun tabletUsesTheRailAndCentredTasks() {
        launch("cards", "sign").use {
            for (destination in listOf("verify", "activity", "browser", "settings", "sign")) { navigate(destination); drawAll() }
            navigate("settings")
            clickTag("settings.about")
            awaitTag("settings.task")
            drawAll()
            clickTag("settings.close")
        }
        launch("batch", "sign").use { drawAll() }
        launch("verify-valid", "verify").use { drawAll() }
    }

    @Test @Config(qualifiers = "w800dp-h360dp")
    fun shortLandscapePhone() {
        launch("documents", "sign").use {
            for (destination in listOf("verify", "activity", "browser", "settings", "sign")) { navigate(destination); drawAll() }
        }
        launch("pin", "sign").use {
            compose.mainClock.autoAdvance = false
            until("the PIN sheet") { app.container.consentBroker.pending.value != null && showsTag("pin.dialog") }
            drawAll()
            assertEquals(3, app.container.consentBroker.pending.value!!.request.documentNames.size)
        }
    }
}
