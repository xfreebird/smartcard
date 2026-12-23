package md.moldsign.app.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.click
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.toSize
import org.robolectric.RuntimeEnvironment
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTextReplacement
import android.Manifest
import android.view.inputmethod.InputMethodManager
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

    /** Where a node is laid out, also where the page's scrolling hides a part of it. */
    private fun frame(node: SemanticsNodeInteraction) = node.fetchSemanticsNode().let { Rect(it.positionInRoot, it.size.toSize()) }
    private fun frame(tag: String) = frame(compose.onNodeWithTag(tag, useUnmergedTree = true))

    /** Whether the keyboard is up, as the app last told the input method service. */
    private fun keyboardShown() = shadowOf(app.getSystemService(InputMethodManager::class.java)).isSoftInputVisible

    // Reported on the phones: "Go" with nothing typed showed the invalid-address message and the keyboard stayed.
    @Test fun goWithNothingTypedOnlyPutsTheKeyboardAway() {
        launch("one", "browser").use {
            awaitTag("browser.address")
            val address = compose.onNodeWithTag("browser.address")
            for (nothing in listOf("", "   ")) {
                address.performTouchInput { click() }
                address.performTextReplacement(nothing)
                address.assertIsFocused()
                assertTrue(keyboardShown())
                address.performImeAction()
                compose.waitForIdle()
                assertFalse("no message for '$nothing'", shows(string(R.string.browser_invalid_address)))
                address.assertIsNotFocused()
                assertFalse(keyboardShown())
                assertEquals("spaces are not kept", "", address.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
                assertFalse("no site was asked for", showsTag("browser.startAndOpen"))
            }
            // An address that cannot be opened still says so, and stays in the field to be corrected.
            address.performTouchInput { click() }
            address.performTextReplacement("not an address")
            address.performImeAction()
            compose.waitForIdle()
            assertTrue(shows(string(R.string.browser_invalid_address)))
            address.assertIsFocused()
            assertTrue(keyboardShown())
            // A usable one is asked for, and the keyboard is not left over the question.
            address.performTextReplacement("example.org")
            assertFalse("typing takes the message away", shows(string(R.string.browser_invalid_address)))
            address.performImeAction()
            awaitTag("browser.startAndOpen")
            address.assertIsNotFocused()
            assertFalse(keyboardShown())
        }
    }

    private fun assertATapBesideTheControlsAndADragOfThePagePutTheKeyboardAway() {
        launch("one", "browser").use {
            awaitTag("browser.address")
            val address = compose.onNodeWithTag("browser.address")
            val beside = compose.onNodeWithText(string(R.string.browser_bookmarks))
            fun tapTheField() {
                address.performScrollTo()
                address.performTouchInput { click() }
                address.assertIsFocused()
                assertTrue("a tap in the field is the field's own: the keyboard comes", keyboardShown())
            }
            fun assertTheKeyboardIsAway() {
                address.assertIsNotFocused()
                assertFalse(keyboardShown())
            }
            tapTheField()
            beside.performTouchInput { click() }
            assertTheKeyboardIsAway()
            // A tile still opens its site with the keyboard up, and the keyboard is not left over the question.
            tapTheField()
            clickTag("browser.tile.builtin:https://mpass.gov.md/")
            awaitTag("browser.startAndOpen")
            assertTheKeyboardIsAway()
            clickText(string(R.string.action_cancel))
            tapTheField()
            beside.performTouchInput { swipe(center, center - Offset(0f, 120f)) }
            assertTheKeyboardIsAway()
        }
    }

    @Test fun aTapBesideTheControlsOrADragOfThePagePutsTheKeyboardAway() =
        assertATapBesideTheControlsAndADragOfThePagePutTheKeyboardAway()

    // The page is taller than the window here, so the drag also scrolls it.
    @Test @Config(qualifiers = "w800dp-h360dp")
    fun aTapBesideTheControlsOrADragOfThePagePutsTheKeyboardAwayOnAShortLandscapePhone() =
        assertATapBesideTheControlsAndADragOfThePagePutTheKeyboardAway()

    // Reported on the phones: a bookmark whose name takes two lines stood taller than its neighbour, its icon lower.
    private fun assertALongNameKeepsItsRowAligned() {
        val long = "Endava Sign for the whole company, its partners, its suppliers and every subsidiary in the country and abroad"
        app.getSharedPreferences("browser-bookmarks", 0).edit().putBoolean("hasMPassCatalog", true).putString("items",
            listOf("short" to "MPass", "long" to long, "long2" to "$long too", "short2" to "EVO", "alone" to "Endava Sign")
                .joinToString(",", "[", "]") { (id, title) ->
                    """{"id":"custom:$id","title":"$title","url":"https://$id.example.org/","icon":"building"}"""
                }).commit()
        launch("one", "browser").use {
            awaitTag("browser.tile.custom:long")
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText(long, useUnmergedTree = true)
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals("the name takes two lines", 2, layouts.single().lineCount)
            assertTrue("and ends in an ellipsis", layouts.single().isLineEllipsized(1))
            for ((left, right) in listOf("short" to "long", "long2" to "short2")) {
                val first = frame("browser.tile.custom:$left")
                val second = frame("browser.tile.custom:$right")
                assertEquals("the row's tiles start level", first.top, second.top, 0.5f)
                assertEquals("and share one height", first.height, second.height, 0.5f)
                assertEquals("and one width", first.width, second.width, 1f)
                val firstIcon = frame("browser.tile.icon.custom:$left")
                val secondIcon = frame("browser.tile.icon.custom:$right")
                assertEquals("the icons share their top edge", firstIcon.top, secondIcon.top, 0.5f)
                assertEquals("at one distance from the tile's edge", firstIcon.left - first.left, secondIcon.left - second.left, 0.5f)
            }
            val shortName = frame(compose.onNodeWithText("MPass", useUnmergedTree = true))
            assertEquals("the names start level", shortName.top, frame(compose.onNodeWithText(long, useUnmergedTree = true)).top, 0.5f)
            assertEquals("and each icon stands in its name's first line", shortName.top + layouts.single().getLineBottom(0) / 2,
                frame("browser.tile.icon.custom:short").center.y, 1f)
            assertEquals("a tile alone in its row keeps the width", frame("browser.tile.custom:short").width, frame("browser.tile.custom:alone").width, 1f)
            drawAll()
        }
    }

    @Test @Config(qualifiers = "w360dp-h780dp")
    fun aBookmarkWithALongNameKeepsItsRowAlignedOnANarrowPhone() = assertALongNameKeepsItsRowAligned()

    @Test @Config(qualifiers = "w360dp-h780dp")
    fun aBookmarkWithALongNameKeepsItsRowAlignedWithLargeText() {
        RuntimeEnvironment.setFontScale(1.3f)
        assertALongNameKeepsItsRowAligned()
    }

    @Test @Config(qualifiers = "w1280dp-h800dp")
    fun aBookmarkWithALongNameKeepsItsRowAlignedOnATablet() = assertALongNameKeepsItsRowAligned()

    // Asked for on the phones: the Verify screen's icon stands in the middle, whatever the window.
    private fun assertTheVerifyIconIsCentred() {
        launch("one", "verify").use {
            awaitTag("verify.dropZone")
            val zone = frame("verify.dropZone")
            assertEquals("the icon is in the middle of its zone", zone.center.x, frame("pickZone.icon").center.x, 0.5f)
            assertEquals("over its title", zone.center.x,
                frame(compose.onNodeWithText(string(R.string.action_choose_document), useUnmergedTree = true)).center.x, 0.5f)
            assertEquals("and the zone in the middle of the screen's column", frame("verify.pickFiles").center.x, zone.center.x, 0.5f)
            drawAll()
        }
    }

    @Test fun theVerifyIconIsCentredOnAPhone() = assertTheVerifyIconIsCentred()

    @Test @Config(qualifiers = "w800dp-h360dp")
    fun theVerifyIconIsCentredOnAShortLandscapePhone() = assertTheVerifyIconIsCentred()

    @Test @Config(qualifiers = "w800dp-h1280dp")
    fun theVerifyIconIsCentredOnATabletInPortrait() = assertTheVerifyIconIsCentred()

    @Test @Config(qualifiers = "w1280dp-h800dp")
    fun theVerifyIconIsCentredOnATabletInLandscape() = assertTheVerifyIconIsCentred()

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
        launch("cards", "sign").use {
            awaitTag("sign.identity")
            listOf("sign.identity", "sign.method", "sign.pickFiles", "nav.settings").forEach {
                compose.onNodeWithTag(it, useUnmergedTree = true).assertIsDisplayed()
            }
        }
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
