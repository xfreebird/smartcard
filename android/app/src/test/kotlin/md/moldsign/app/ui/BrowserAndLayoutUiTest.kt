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
import md.moldsign.app.ui.screens.embeddedBrowser
import org.robolectric.Shadows.shadowOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.robolectric.annotation.Config

/**
 * The embedded browser chrome (bookmarks, data reset), browser authentication choices and the tablet layout.
 * The AppGallery edition (-PappGallery=true) has no in-app browser: there the tests of that browser are skipped
 * and the ones of the edition itself run.
 */
class BrowserAndLayoutUiTest : AppUiTest() {
    private fun assumeInAppBrowser() = assumeTrue("this edition has no in-app browser", embeddedBrowser != null)

    @Test fun inAppBrowserBookmarksAndDataReset() {
        assumeInAppBrowser()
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
        assumeInAppBrowser()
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
        assumeInAppBrowser()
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
        assumeInAppBrowser()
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

    /** D-21: only the edition without an in-app browser removes what an earlier build's browser stored. */
    @Test fun theStartRemovesAnEarlierBrowsersDataOnlyWithoutAnInAppBrowser() {
        val cookies = java.io.File(app.dataDir, "app_webview/Default/Cookies").apply {
            parentFile!!.mkdirs()
            writeText("cookies")
        }
        val removal = app.removeLeftoverBrowserData()
        removal?.join()
        assertEquals(embeddedBrowser == null, removal != null)
        assertEquals(embeddedBrowser != null, cookies.exists())
    }

    private fun bounds(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot

    // Asked to show a page in the app, the AppGallery edition still shows the launcher, with no choice of destination.
    @Test @Config(qualifiers = "w360dp-h780dp")
    fun withoutAnInAppBrowserTheLauncherOffersNoDestinationAndTheAddressTakesTheWidth() {
        assumeTrue("this edition has an in-app browser", embeddedBrowser == null)
        app.getSharedPreferences("browser-launcher", 0).edit().putBoolean("external", false).commit()
        launch("one", "browser") { putExtra("capture_dialog", "browser-window") }.use {
            awaitTag("browser.address")
            assertFalse(showsTag("browser.embedded"))
            assertFalse(showsTag("browser.external"))
            assertFalse(shows(string(R.string.browser_home)))
            assertEquals(bounds("browser.service").width, bounds("browser.address").width, 1f)
            drawAll()
        }
        assertFalse("an earlier choice of the in-app browser is kept for an edition that has one",
            app.getSharedPreferences("browser-launcher", 0).getBoolean("external", true))
    }

    @Test fun theExternalDestinationTellsWhenTheRouterHidesTheBridgeFromBrowsers() {
        // A router with DNS Rebind Protection: other names resolve, the bridge's does not.
        md.moldsign.app.application.BridgeNameProbe.resolver = md.moldsign.core.BridgeNameCheck.Resolver { name ->
            if (name == md.moldsign.core.BridgeNameCheck.CONTROL_HOST) listOf(java.net.InetAddress.getByAddress(byteArrayOf(10, 0, 0, 1))) else null
        }
        launch("one", "browser", capture = false).use {
            if (embeddedBrowser != null) {
                assertFalse("the in-app browser does not depend on the router", showsTag("browser.bridgeName"))
                clickTag("browser.external")
            }
            awaitTag("browser.bridgeName")
            assertTrue(shows(string(R.string.bridge_name_blocked)))
            assertTrue(shows(string(R.string.bridge_name_fix_router)))
            assertTrue(shows(string(R.string.bridge_name_fix_private_dns)))
            assertEquals("only an edition with an in-app browser offers it", embeddedBrowser != null, shows(string(R.string.bridge_name_fix_browser)))
            // The router was changed: "Check again" takes the notice away.
            md.moldsign.app.application.BridgeNameProbe.resolver =
                md.moldsign.core.BridgeNameCheck.Resolver { listOf(java.net.InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))) }
            clickTag("browser.bridgeName.check")
            compose.waitUntil(5_000) { !showsTag("browser.bridgeName") }
        }
    }

    @Test fun capturesShowTheBridgeNameNoticeOnlyWhenAsked() {
        launch("one", "browser").use {
            if (embeddedBrowser != null) clickTag("browser.external")
            compose.waitForIdle()
            assertFalse(showsTag("browser.bridgeName"))
        }
        launch("one", "browser", extras = { putExtra("capture_bridge_name", "blocked") }).use {
            if (embeddedBrowser != null) clickTag("browser.external")
            awaitTag("browser.bridgeName")
        }
    }

    @Test fun tilesAndTypedAddressesGateBothDestinationsOnTheService() {
        launch("one", "browser").use {
            clickTag("browser.tile.builtin:https://mpass.gov.md/")
            awaitTag("browser.startAndOpen")
            assertTrue(shows("mpass.gov.md"))
            clickText(string(R.string.action_cancel))
            if (embeddedBrowser != null) clickTag("browser.external")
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
            // The stored choice says "in app": an edition without that browser opens the phone's browser all the same.
            app.getSharedPreferences("browser-launcher", 0).edit().putBoolean("external", false).commit()
            launch("one", "browser").use {
                if (embeddedBrowser != null) clickTag("browser.external")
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
