package md.moldsign.app.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.assertIsSelected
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
import org.robolectric.Shadows.shadowOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.annotation.Config

/** The same browser and eID controls are required in both the standard and AppGallery builds. */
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
            assertTrue(shows(string(R.string.browser_service_off_title)))
            assertFalse("one control starts it", showsTag("browser.service"))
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

    @Test fun bothEditionsDefaultToTheAppBrowserAndRespectAnExistingExternalPreference() {
        val preferences = app.getSharedPreferences("browser-launcher", 0)
        preferences.edit().remove("external").commit()
        launch("one", "browser").use {
            awaitTag("browser.embedded")
            tag("browser.embedded").assertIsSelected()
            clickTag("browser.external")
            tag("browser.external").assertIsSelected()
        }
        launch("one", "browser").use {
            awaitTag("browser.external")
            tag("browser.external").assertIsSelected()
            clickTag("browser.embedded")
            assertFalse(preferences.getBoolean("external", true))
            assertFalse(showsTag("browser.startAndOpen"))
        }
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

    @Test fun theExternalDestinationTellsWhenTheRouterHidesTheBridgeFromBrowsers() {
        // A router with DNS Rebind Protection: other names resolve, the bridge's does not.
        md.moldsign.app.application.BridgeNameProbe.resolver = md.moldsign.core.BridgeNameCheck.Resolver { name ->
            if (name == md.moldsign.core.BridgeNameCheck.CONTROL_HOST) listOf(java.net.InetAddress.getByAddress(byteArrayOf(10, 0, 0, 1))) else null
        }
        launch("one", "browser", capture = false).use {
            assertFalse("the in-app browser does not depend on the router", showsTag("browser.bridgeName"))
            clickTag("browser.external")
            awaitTag("browser.bridgeName")
            assertTrue(shows(string(R.string.bridge_name_blocked)))
            assertTrue(shows(string(R.string.bridge_name_fix_router)))
            assertTrue(shows(string(R.string.bridge_name_fix_private_dns)))
            assertTrue(shows(string(R.string.bridge_name_fix_browser)))
            // The router was changed: "Check again" takes the notice away.
            md.moldsign.app.application.BridgeNameProbe.resolver =
                md.moldsign.core.BridgeNameCheck.Resolver { listOf(java.net.InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))) }
            clickTag("browser.bridgeName.check")
            compose.waitUntil(5_000) { !showsTag("browser.bridgeName") }
        }
    }

    @Test fun capturesShowTheBridgeNameNoticeOnlyWhenAsked() {
        launch("one", "browser").use {
            clickTag("browser.external")
            compose.waitForIdle()
            assertFalse(showsTag("browser.bridgeName"))
        }
        launch("one", "browser", extras = { putExtra("capture_bridge_name", "blocked") }).use {
            clickTag("browser.external")
            awaitTag("browser.bridgeName")
        }
    }

    @Test fun tilesAndTypedAddressesGateBothDestinationsOnTheService() {
        launch("one", "browser").use {
            clickTag("browser.tile.builtin:https://mpass.gov.md/")
            awaitTag("browser.startAndOpen")
            assertTrue(shows("mpass.gov.md"))
            assertTrue(shows(string(R.string.browser_service_disclosure)))
            clickText(string(R.string.action_cancel))
            clickTag("browser.external")
            compose.onNodeWithTag("browser.address").performTextReplacement("example.org/path")
            clickDescription(string(R.string.browser_go))
            awaitTag("browser.startAndOpen")
            assertTrue(shows("example.org"))
            assertTrue(shows(string(R.string.browser_service_disclosure)))
            clickText(string(R.string.action_cancel))
            assertTrue(shows("example.org/path"))
        }
    }

    @Test @Config(qualifiers = "ro-w360dp-h640dp")
    fun serviceSwitchExplainsCertificateAccessAndCanBeCancelledOnSmallScreens() {
        RuntimeEnvironment.setFontScale(1.3f)
        launch("one", "browser").use {
            assertTrue(shows(string(R.string.browser_service_off_body)))
            clickTag("browser.serviceOff.start")
            awaitText(string(R.string.browser_service_disclosure))
            tag("browser.start").assertIsDisplayed()
            assertFalse(showsTag("browser.startAndOpen"))
            clickText(string(R.string.action_cancel))
            assertFalse(shows(string(R.string.browser_service_disclosure)))
            assertFalse(BridgeService.running.value)
            assertTrue(app.container.consentBroker.pending.value == null)
        }
    }

    @Test fun theInPageSwitchAlsoRequiresConfirmationBeforeStartingTheService() {
        launch("one", "browser") { putExtra("capture_dialog", "browser-window") }.use {
            awaitText(string(R.string.browser_home))
            clickTag("browser.service")
            awaitTag("browser.start")
            assertTrue(shows(string(R.string.browser_service_disclosure)))
            clickText(string(R.string.action_cancel))
            awaitText(string(R.string.browser_home))
            assertFalse(BridgeService.running.value)
        }
    }

    @Test fun confirmedExternalNavigationWaitsForHttpsThenOpensTheRequestedUrlOnce() =
        confirmNavigation(external = true)

    @Test fun confirmedInAppNavigationWaitsForHttpsAndKeepsAuthenticationInsideTheApp() =
        confirmNavigation(external = false)

    private fun confirmNavigation(external: Boolean) {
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
            app.getSharedPreferences("browser-launcher", 0).edit().putBoolean("external", false).commit()
            launch("one", "browser").use {
                if (external) clickTag("browser.external")
                while (shadow.nextStartedActivity != null) { /* drain the fixture launch */ }
                clickTag("browser.tile.builtin:https://mpass.gov.md/")
                clickTag("browser.startAndOpen")
                org.junit.Assert.assertNull(shadow.nextStartedActivity)
                assertFalse(shows(string(R.string.browser_home)))
                ready.value = true
                if (external) {
                    until("the external MPass launch") { shadow.peekNextStartedActivity() != null }
                    assertEquals("https://mpass.gov.md/", shadow.nextStartedActivity.dataString)
                } else {
                    awaitText(string(R.string.browser_home))
                    clickTag("browser.authentication")
                    awaitTag("browser.method.reader")
                    awaitTag("browser.method.nfc")
                    clickText(string(R.string.action_close))
                    assertTrue(app.container.consentBroker.pending.value == null)
                }
                settle()
                org.junit.Assert.assertNull(shadow.nextStartedActivity)
            }
        } finally {
            ready.value = false
        }
    }

    /** The Browser tab as it is while the service runs; the fixture never starts a real one. */
    private fun withServiceOn(external: Boolean = true, test: (androidx.test.core.app.ActivityScenario<md.moldsign.app.MainActivity>) -> Unit) {
        @Suppress("UNCHECKED_CAST")
        val running = BridgeService::class.java.getDeclaredField("_running").let {
            it.isAccessible = true
            it.get(null) as MutableStateFlow<Boolean>
        }
        app.getSharedPreferences("browser-launcher", 0).edit().putBoolean("external", external).commit()
        running.value = true
        try {
            launch("one", "browser").use {
                awaitTag("browser.address")
                while (shadowOf(app).nextStartedActivity != null) { /* drain the fixture launch */ }
                test(it)
            }
        } finally {
            running.value = false
        }
    }

    private val notifications get() = app.getSystemService(android.app.NotificationManager::class.java)
    private fun allowNotifications() = shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun returnToTheApp(scenario: androidx.test.core.app.ActivityScenario<md.moldsign.app.MainActivity>) {
        scenario.moveToState(androidx.lifecycle.Lifecycle.State.STARTED)
        scenario.moveToState(androidx.lifecycle.Lifecycle.State.RESUMED)
        settle()
    }

    @Test fun aDeniedNotificationPermissionIsAskedForAndTheNoticeLeavesOnReturn() {
        shadowOf(app).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        withServiceOn { scenario ->
            awaitTag("browser.notificationsOff")
            assertTrue(shows(string(R.string.browser_notifications_off_body)))
            drawAll()
            clickTag("browser.notificationsOff.turnOn")
            settle()
            scenario.onActivity {
                assertEquals(listOf(Manifest.permission.POST_NOTIFICATIONS),
                    shadowOf(it).lastRequestedPermission?.requestedPermissions?.toList())
            }
            allowNotifications()
            returnToTheApp(scenario)
            assertFalse(showsTag("browser.notificationsOff"))
        }
    }

    @Test fun notificationsOffForTheAppOpenItsSettings() {
        allowNotifications()
        shadowOf(notifications).setNotificationsEnabled(false)
        withServiceOn { scenario ->
            clickTag("browser.notificationsOff.turnOn")
            val opened = shadowOf(app).nextStartedActivity
            assertEquals(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS, opened.action)
            assertEquals(app.packageName, opened.getStringExtra(android.provider.Settings.EXTRA_APP_PACKAGE))
            shadowOf(notifications).setNotificationsEnabled(true)
            returnToTheApp(scenario)
            assertFalse(showsTag("browser.notificationsOff"))
        }
    }

    @Test fun aBlockedRequestChannelOpensThatChannelsSettings() {
        allowNotifications()
        notifications.createNotificationChannel(android.app.NotificationChannel("bridge_consent", "requests",
            android.app.NotificationManager.IMPORTANCE_NONE))
        withServiceOn {
            clickTag("browser.notificationsOff.turnOn")
            val opened = shadowOf(app).nextStartedActivity
            assertEquals(android.provider.Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS, opened.action)
            assertEquals("bridge_consent", opened.getStringExtra(android.provider.Settings.EXTRA_CHANNEL_ID))
        }
    }

    @Test fun theNotificationNoticeStaysAwayWhenNothingWouldBeMissed() {
        allowNotifications()
        withServiceOn { assertFalse("notifications are on", showsTag("browser.notificationsOff")) }
        shadowOf(notifications).setNotificationsEnabled(false)
        withServiceOn(external = false) {
            assertFalse("the in-app browser asks on screen", showsTag("browser.notificationsOff"))
            clickTag("browser.external")
            awaitTag("browser.notificationsOff")
        }
        launch("one", "browser").use {
            awaitTag("browser.serviceOff")
            assertFalse("the service is off", showsTag("browser.notificationsOff"))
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
