package md.moldsign.app.ui

import android.content.Context
import android.content.Intent
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTextReplacement
import md.moldsign.core.DiagnosticLog
import md.moldsign.core.PdfSignatureReason
import org.robolectric.Shadows.shadowOf
import md.moldsign.app.R
import md.moldsign.app.presentation.MainViewModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Settings pages, the signing-method choices and the card sheets, driven like a user would. */
class SettingsAndSigningUiTest : AppUiTest() {
    @Test fun changeCardPinLivesInTheSelectedReaderCardsOptions() {
        launch("cards", "sign").use { scenario ->
            scenario.onActivity { vm(it).selectSigningMethod(MainViewModel.SigningMethod.NFC) }
            compose.waitForIdle()
            assertFalse(showsTag("sign.changePin"))
            clickTag("sign.method")
            clickTag("sign.reader")
            assertFalse(showsTag("sign.changePin"))
            clickTag("sign.cardOptions")
            clickTag("sign.changePin")
            awaitTag("pinChange.current")
            assertTrue(shows(string(R.string.pin_change_intro)))
            clickTag("settings.close")
            compose.waitUntil(30_000) { !showsTag("pinChange.sheet") }
        }
    }
    @Test fun settingsPagesOpenAndClose() {
        launch("cards", "settings").use {
            clickTag("settings.signingMethod")
            clickTag("settings.method.reader")
            it.onActivity { activity -> assertEquals(MainViewModel.SigningMethod.Reader, vm(activity).signingMethod.value) }
            clickTag("card.savedPins")
            awaitTag("saved_cards")
            clickTag("saved_cards_back")
            awaitTag("settings.screen")
            for ((tag, title) in listOf(
                "settings.help" to R.string.nfc_how_it_works, "settings.about" to R.string.about_title)) {
                clickTag(tag)
                awaitTag("settings.task")
                assertTrue(shows(string(title)))
                drawAll()
                clickTag("settings.close")
                compose.waitUntil(30_000) { !showsTag("settings.task") }
            }
        }
    }

    @Test fun changePinSheetChecksTheFieldsRunsTheStepsAndSaysHowItEnded() {
        launch("cards", "settings").use {
            clickTag("settings.signingMethod")
            clickTag("settings.method.reader")
            clickTag("settings.help")
            awaitTag("card.pin.change")
            clickTag("card.pin.change")
            awaitTag("pinChange.sheet")
            tag("pinChange.submit").assertIsNotEnabled()
            // Fictional cards: the steps are shown and nothing is sent anywhere.
            tag("pinChange.current").performTextReplacement("12345678")
            tag("pinChange.new").performTextReplacement("87651234")
            tag("pinChange.repeat").performTextReplacement("87651235")
            awaitText(string(R.string.pin_change_mismatch))
            tag("pinChange.submit").assertIsNotEnabled()
            tag("pinChange.repeat").performTextReplacement("87651234")
            drawAll()
            clickTag("pinChange.submit")
            awaitText(string(R.string.pin_change_done))
            assertTrue(shows(string(R.string.pin_change_attempts, 10, 10)))
            assertFalse("The fields go away with the PINs", showsTag("pinChange.current"))
            drawAll()
            clickTag("pinChange.close")
            compose.waitUntil(30_000) { !showsTag("pinChange.sheet") }
        }
    }

    @Test fun changePinSheetCannotFollowTheSelectionToNfc() {
        launch("cards", "settings").use { scenario ->
            clickTag("settings.signingMethod")
            clickTag("settings.method.reader")
            clickTag("settings.help")
            clickTag("card.pin.change")
            awaitTag("pinChange.current")
            scenario.onActivity { activity -> vm(activity).selectSigningMethod(MainViewModel.SigningMethod.NFC) }
            awaitText(string(R.string.pin_change_reader_only))
            assertFalse(showsTag("pinChange.current"))
            assertFalse(showsTag("pinChange.submit"))
            clickTag("pinChange.close")
            compose.waitUntil(30_000) { !showsTag("pinChange.sheet") }
            assertFalse(showsTag("card.pin.change"))
        }
    }

    @Test fun appearanceAndDocumentPreferences() {
        launchRecreatable("cards", "settings").let { scenario ->
            assertFalse(showsTag("settings.experimentalTokens"))
            assertFalse(showsTag("settings.nativeTokens"))
            clickTag("settings.usbTokens")
            awaitTag("usb_tokens")
            assertTrue(showsTag("settings.nativeTokens"))
            scenario.onActivity {
                val model = vm(it)
                model.nativeTokensEnabled = false
                assertFalse(app.container.nativeTokensEnabled)
                model.nativeTokensEnabled = true
            }
            clickTag("usb_tokens_back")
            clickTag("settings.recents")
            assertTrue(md.moldsign.app.widget.DocumentsWidget.showsRecents(app))
            clickTag("settings.browserStamps")
            assertTrue(app.container.stampBroker.enabled)
            // Last: a new language recreates the activity in that language.
            clickText(string(R.string.settings_language))
            drawAll()
            clickText("Русский")
            compose.waitForIdle()
            assertEquals("ru", app.getSharedPreferences("settings", Context.MODE_PRIVATE).getString("widget_language", null))
            scenario.onActivity {
                it.changeAppLanguage("invalid")
                it.changeAppTheme("invalid")
                it.changeAppTheme("dark")
                assertEquals("dark", it.themePreference)
            }
        }
    }

    @Test fun signatureReasonIsChosenInSettings() {
        launch("cards", "settings").use {
            val preferences = app.container.stampPreferences
            assertTrue(shows(string(R.string.stamp_title)))
            assertTrue(shows(string(R.string.stamp_reason)))
            assertTrue(shows(string(R.string.reason_standard)))
            clickTag("reason.kind")
            clickMenuItem(string(R.string.reason_approved))
            assertEquals(PdfSignatureReason.Approved, preferences.reason)
            assertFalse("only the person's own words need a field", showsTag("reason.text"))
            clickTag("reason.kind")
            clickMenuItem(string(R.string.reason_custom))
            awaitTag("reason.text")
            tag("reason.text").performTextReplacement("Verificat de contabilitate")
            compose.waitForIdle()
            assertEquals(PdfSignatureReason.Custom("Verificat de contabilitate"), preferences.reason)
            tag("reason.text").performTextReplacement("x".repeat(120))
            compose.waitForIdle()
            assertEquals("eighty characters at most", PdfSignatureReason.Custom("x".repeat(80)), preferences.reason)
            drawAll()
            clickTag("reason.kind")
            clickMenuItem(string(R.string.reason_endorsed))
            assertEquals(PdfSignatureReason.Endorsed, preferences.reason)
            // The same choice is what the view model hands to the signer.
            it.onActivity { activity -> assertEquals(PdfSignatureReason.Endorsed, vm(activity).signatureReason) }
        }
    }

    @Test fun diagnosticLogIsSwitchedSharedAndDeleted() {
        launch("cards", "settings").use {
            val diagnostics = app.container.diagnostics
            assertFalse(diagnostics.isEnabled)
            assertFalse("nothing to share yet", showsTag("settings.diagnosticLog.share"))
            assertFalse("fictional cards have no device to report on", showsTag("settings.deviceReport"))
            assertTrue(shows(string(R.string.diag_log_detail)))
            clickTag("settings.diagnosticLog")
            assertTrue(diagnostics.isEnabled)
            assertTrue(DiagnosticLog.shared.isEnabled)
            assertEquals(diagnostics.file, DiagnosticLog.shared.file)
            awaitTag("settings.diagnosticLog.share")
            drawAll()
            while (shadowOf(app).nextStartedActivity != null) { /* drain the fixture launch */ }
            clickTag("settings.diagnosticLog.share")
            val chooser = shadowOf(app).nextStartedActivity
            assertEquals(Intent.ACTION_CHOOSER, chooser.action)
            @Suppress("DEPRECATION") val send = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals("text/plain", send.type)
            assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
            @Suppress("DEPRECATION") val stream = send.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM)!!
            assertEquals("${app.packageName}.protected-files", stream.authority)
            assertEquals("esemnbun-diagnostics.jsonl", stream.lastPathSegment)

            // Deleting a log that is on starts a new file.
            DiagnosticLog.shared.record("card.connect")
            assertEquals(2, diagnostics.file.readLines().size)
            clickTag("settings.diagnosticLog.delete")
            assertEquals(1, diagnostics.file.readLines().size)
            assertTrue(showsTag("settings.diagnosticLog.share"))

            clickTag("settings.diagnosticLog")
            assertFalse(diagnostics.isEnabled)
            assertFalse(DiagnosticLog.shared.isEnabled)
            assertTrue("the file stays until it is deleted", showsTag("settings.diagnosticLog.delete"))
            clickTag("settings.diagnosticLog.delete")
            compose.waitUntil(30_000) { !showsTag("settings.diagnosticLog.share") }
            assertFalse(diagnostics.file.exists())
        }
    }

    /** A log that cannot be created: the switch goes back to off and says why. */
    @Test fun aDiagnosticLogThatCannotBeCreatedLeavesTheSwitchOff() {
        val blocker = java.io.File(app.filesDir, "diagnostics")
        blocker.deleteRecursively()
        blocker.writeText("kept")
        try {
            launch("cards", "settings").use {
                val diagnostics = app.container.diagnostics
                assertFalse(showsTag("settings.diagnosticLog.failed"))
                clickTag("settings.diagnosticLog")
                awaitTag("settings.diagnosticLog.failed")
                assertTrue(shows(string(R.string.diag_log_failed)))
                assertFalse(diagnostics.isEnabled)
                assertFalse(DiagnosticLog.shared.isEnabled)
                compose.onNodeWithTag("settings.diagnosticLog").assertIsOff()
                assertFalse("nothing to share", showsTag("settings.diagnosticLog.share"))
                assertEquals("kept", blocker.readText())
            }
        } finally {
            blocker.delete()
        }
    }

    @Test fun darkThemeOnEveryDestination() {
        app.getSharedPreferences("settings", Context.MODE_PRIVATE).edit().putString("app_theme", "dark").commit()
        launch("cards", "sign").use {
            for (destination in listOf("sign", "verify", "activity", "browser", "settings")) { navigate(destination); drawAll() }
        }
    }

    @Test fun signingMethodMenuAndHelp() {
        launch("cards", "sign").use { scenario ->
            clickTag("sign.method")
            clickTag("sign.reader")
            scenario.onActivity { assertEquals(MainViewModel.SigningMethod.Reader, vm(it).signingMethod.value) }
            drawAll()
            clickTag("nfc.help.open")
            drawAll()
            clickText(string(R.string.action_close))
            clickTag("sign.method")
            clickTag("sign.nfc")
            scenario.onActivity { assertEquals(MainViewModel.SigningMethod.NFC, vm(it).signingMethod.value) }
            clickTag("nfc.help.open")
            awaitTag("nfc.help")
            drawAll()
            assertTrue(showsTag("signing.help.cardProblems"))
            assertFalse(showsTag("card.pin.change"))
            clickTag("nfc.help.close")
            assertFalse(showsTag("sign.cardDetails"))
        }
    }

    @Test fun readerCardsSheetAndCardDetails() {
        launch("cards", "sign").use { scenario ->
            clickTag("sign.method")
            clickTag("sign.reader")
            drawAll()
            awaitTag("reader.cards")
            scenario.onActivity { vm(it).selectCard("demo-2") }
            compose.waitForIdle()
            assertEquals("demo-2", app.container.wallet.value.selectedCard?.readerId)
            drawAll()
            clickTag("nfc.help.open")
            awaitTag("help.cardDetails")
            clickTag("help.cardDetails")
            awaitText(string(R.string.card_fingerprint))
            drawAll()
        }
        launch("documents", "sign").use { scenario ->
            scenario.onActivity { vm(it).selectSigningMethod(MainViewModel.SigningMethod.Reader) }
            compose.waitForIdle()
            drawAll()
            if (showsTag("signing.reader.cards")) {
                clickTag("signing.reader.cards")
                drawAll()
                clickText(string(R.string.action_close))
            }
            clickTag("nfc.help.open")
            clickTag("help.cardDetails")
            drawAll()
            assertTrue(compose.onAllNodesWithText(app.container.wallet.value.selectedCard!!.certificate!!.commonName, substring = true).fetchSemanticsNodes().isNotEmpty())
        }
    }

    private fun vm(activity: md.moldsign.app.MainActivity) =
        androidx.lifecycle.ViewModelProvider(activity)[MainViewModel::class.java]
}
