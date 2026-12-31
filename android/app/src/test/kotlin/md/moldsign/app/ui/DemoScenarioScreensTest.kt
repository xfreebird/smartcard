package md.moldsign.app.ui

import md.moldsign.app.R
import md.moldsign.core.ReaderSlot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlinx.coroutines.flow.first
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick

/** Every destination in each fictional wallet/document state, as the screenshot fixtures show them. */
class DemoScenarioScreensTest : AppUiTest() {
    private val destinations = listOf("verify", "activity", "browser", "settings", "sign")

    private fun visitAll() {
        drawAll()
        destinations.forEach { navigate(it); drawAll() }
    }

    @Test fun twoReadyCardsOnEveryDestination() {
        launch("cards", "sign")
        assertEquals(2, app.container.wallet.value.readyCards.size)
        assertTrue(shows(string(R.string.app_name)))
        visitAll()
        navigate("browser")
        assertTrue(showsTag("navigation.title"))
    }

    @Test fun disconnectedCardHasNoReadyActionAndNeverStartsAScan() {
        launch("saved-cards", "sign").use {
            clickTag("sign.method")
            clickTag("sign.reader")
            awaitTag("sign.identity")
            clickTag("sign.card.1")
            awaitText(string(R.string.home_card_insert))
            awaitTag("sign.savedFace")
            drawAll()
            clickTag("nfc.help.open")
            awaitTag("help.cardDetails")
            assertFalse(showsTag("card.pin.change"))
            clickTag("nfc.help.close")
            clickTag("sign.card.0")
            awaitTag("sign.identity")
            assertFalse(showsTag("sign.insertCard"))
            assertNull(app.container.consentBroker.pending.value)
            assertNull(app.container.nfc.detailPhase.value)
        }
    }

    @Test fun reviewCardsShowBothPortraitsWithoutAnyVaultOrReaderActions() {
        launch("cards", "sign").use {
            val profiles = app.container.wallet.value.readyCards.map { card -> requireNotNull(card.certificate) }
            assertEquals(2, profiles.size)
            awaitTag("sign.identity")
            clickTag("sign.identity")
            awaitTag("demo.identity")
            awaitText("EA000001")
            assertTrue(showsDescription(string(R.string.eidui_photo_filename)))
            assertFalse(shows(string(R.string.demo_card_source)))
            assertFalse(shows(string(R.string.eidui_export)))
            assertFalse(showsTag("identity.save"))
            assertFalse(showsTag("saved_card_remove"))
            drawAll()
            clickTag("demo.identity.close")

            clickTag("sign.method")
            clickTag("sign.reader")
            awaitTag("reader.cards")
            clickTag("sign.identity")
            awaitText("EA000001")
            clickTag("demo.identity.close")

            navigate("settings")
            assertFalse(shows(string(R.string.demo_mode_description)))
            clickTag("card.savedPins")
            profiles.forEachIndexed { index, card ->
                val tag = "saved_card_${card.sha1Hex}"
                awaitTag(tag)
                clickTag(tag)
                awaitText("EA00000${index + 1}")
                awaitText("15 09 1990")
                awaitText("13 05 2035")
                awaitText("TEST-0${index + 1}")
                assertTrue(showsDescription(string(R.string.eidui_photo_filename)))
                assertFalse(shows(string(R.string.eidui_pin_set)))
                assertFalse(shows(string(R.string.eidui_export)))
                drawAll()
                clickTag("demo.identity.close")
            }
            assertNull(app.container.consentBroker.pending.value)
            assertNull(app.container.nfc.detailPhase.value)
        }
    }

    @Test fun demoNfcReadWithoutAReaderShowsOnlyFictionalData() {
        launch("noreader", "sign").use {
            clickTag("sign.method")
            clickTag("sign.nfc")
            awaitTag("sign.readCard")
            clickTag("sign.readCard")
            awaitText("EA000001")
            assertFalse(showsTag("identity.save"))
            assertFalse(shows(string(R.string.eidui_export)))
            assertNull(app.container.nfc.detailPhase.value)
            clickTag("demo.identity.close")
        }
    }

    @Test fun readerStatesAreExplainedOnSign() {
        for ((scenario, expected) in listOf(
            "noreader" to string(R.string.wallet_connect_title),
            "empty" to string(R.string.wallet_insert_title),
            "permission" to string(R.string.usb_permission_title),
        )) {
            launch(scenario, "sign").use {
                drawAll()
                clickText(string(R.string.guided_method_caption))
                clickText(string(R.string.guided_reader))
                drawAll()
                awaitText(expected)
                assertFalse(showsTag("sign.identity"))
                assertNull(app.container.consentBroker.pending.value)
            }
        }
    }

    @Test fun readingAndErrorCards() {
        launch("reading", "sign").use {
            val card = app.container.status.value.wallet.cards.single()
            assertTrue(card.isReading)
            visitAll()
        }
        launch("error", "sign").use {
            assertTrue(app.container.wallet.value.cards.any { it.problem != null })
            visitAll()
        }
        launch("one", "sign").use {
            assertEquals(1, app.container.wallet.value.readers.count { it.state == ReaderSlot.State.Card })
            visitAll()
        }
    }

    @Test fun verificationVerdicts() {
        for ((scenario, verdict) in listOf(
            "verify-valid" to R.string.verdict_valid,
            "verify-invalid" to R.string.verdict_invalid,
            "verify-unconfirmed" to R.string.verdict_unconfirmed,
            "verify-none" to R.string.verdict_none,
            "verify-xml-missing" to R.string.verdict_unconfirmed,
            "verify-xml-complete" to R.string.verdict_valid,
            "verify-review" to R.string.verdict_valid,
        )) {
            launch(scenario, "verify").use {
                awaitText(string(verdict))
                drawAll()
                clickTag("verify.clearResults")
                assertFalse(shows(string(verdict)))
                assertTrue(showsTag("verify.pickFiles"))
            }
        }
    }

    @Test fun documentsBatchAndFailure() {
        for (scenario in listOf("documents", "batch", "sign-failure")) {
            launch(scenario, "sign").use {
                until("the demo card is ready") { app.container.status.value.wallet.readyCards.isNotEmpty() }
                drawAll()
                navigate("activity")
                drawAll()
                navigate("sign")
                drawAll()
            }
        }
    }

    @Test fun aMissingTimestampExplainsSigningWithoutInternet() {
        launch("sign-failure", "sign").use {
            awaitText(string(R.string.timestamp_failed))
            clickTag("sign.offlineHelp")
            awaitText(string(R.string.offline_help_title))
            assertTrue(shows(string(R.string.offline_help_why)))
            assertTrue(shows(string(R.string.offline_help_how)))
            drawAll()
            clickText(string(R.string.action_close))
            assertFalse(shows(string(R.string.offline_help_title)))
        }
    }

    @Test fun completedResultsCanBeHidden() {
        launch("results", "sign").use {
            val clear = string(R.string.results_clear)
            awaitText(clear)
            drawAll()
            compose.onAllNodesWithContentDescription(clear).onFirst().performClick()
            compose.waitForIdle()
            assertFalse(showsDescription(clear))
            assertNull(app.container.consentBroker.pending.value)
        }
    }

    /** The scenes `scripts/docs/capture-android-guide.py` takes pictures of. */
    @Test fun guideScenesShowTheContractAndItsSigners() {
        launch("signers", "sign").use {
            awaitText("contract.pdf")
            awaitText("RUSU ANA")
            awaitText(string(R.string.file_signatures_existing))
        }
        launch("one-document", "sign").use {
            awaitText("contract.pdf")
            assertFalse(shows("RUSU ANA"))
        }
        launch("one-result", "sign").use { awaitText("contract-semnat.pdf") }
        launch("saved-documents", "activity").use {
            awaitText("contract-semnat.pdf")
            awaitText("cerere-semnat.pdf")
        }
    }

    @Test fun guidePinSceneOffersToRememberButNeverSaves() {
        compose.mainClock.autoAdvance = false
        for ((scenario, page) in listOf("pin-one" to "sign", "pin-browser" to "browser")) launch(scenario, page).use {
            until("the PIN sheet") { app.container.consentBroker.pending.value != null && showsTag("pin.remember") }
            app.container.consentBroker.pending.value!!.answer(md.moldsign.core.ConsentResult.Pin("135724".toCharArray()), true)
            until("the answered request") { app.container.consentBroker.pending.value == null }
            assertNull(app.container.pendingPinSave.value)
            assertTrue(kotlinx.coroutines.runBlocking { app.container.pinVault.accounts.first() }.isEmpty())
        }
        md.moldsign.app.bridge.BridgeService.previewRunning(false)
    }

    @Test fun guideBrowserSceneShowsTheServiceWithoutStartingIt() {
        launch("browser-on", "browser").use {
            assertTrue(md.moldsign.app.bridge.BridgeService.running.value)
            assertNull(org.robolectric.Shadows.shadowOf(app).peekNextStartedService())
            drawAll()
        }
        md.moldsign.app.bridge.BridgeService.previewRunning(false)
    }

    @Test fun activityHistoryStates() {
        launch("history-review", "activity").use { drawAll() }
        launch("activity-empty", "activity").use { drawAll() }
    }

    @Test fun fictionalPinRequestShowsTheSheet() {
        // The focused PIN field blinks its cursor forever: drive frames by hand.
        compose.mainClock.autoAdvance = false
        launch("pin", "sign").use {
            until("the fictional PIN sheet") { app.container.consentBroker.pending.value != null && showsTag("pin.dialog") }
            drawAll()
        }
        launch("pin-warning", "sign").use {
            until("the warning PIN sheet") { app.container.consentBroker.pending.value?.request?.attemptsLeft == 2 && showsTag("pin.dialog") }
            drawAll()
            awaitText(string(R.string.pin_attempts, 2))
        }
    }
}
