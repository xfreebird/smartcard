package md.moldsign.app.ui

import android.net.Uri
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.text.TextLayoutResult
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.runBlocking
import md.moldsign.app.pin.pinStore
import md.moldsign.app.pin.pinAccountId
import androidx.lifecycle.ViewModelProvider
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.core.CertificateSummary
import md.moldsign.core.Sha
import md.moldsign.core.SigningService
import md.moldsign.core.TestEidCard
import md.moldsign.core.toHex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNfcAdapter
import java.io.File
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Locale

/** Fictional USB presentations in Robolectric. Both renewals belong to the same holder. */
@Config(qualifiers = "ro-rRO-w411dp-h891dp-xhdpi")
class TokenWalletUiTest : AppUiTest() {
    private fun token(year: Int, safeNet: Boolean = false, signaturePin: Boolean = false): CertificateSummary {
        val date = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT)
        return CertificateSummary.parse(TestEidCard("POPESCU ION").certificate).copy(
            isEPass2003 = !safeNet, isIDPrime = safeNet, usesSignaturePin = signaturePin,
            issuerCommonName = "MDQSign CA",
            notBefore = date.parse("${year - 4}-06-12")!!, notAfter = date.parse("$year-06-12")!!,
        )
    }

    private fun present(cards: List<CertificateSummary>, askPin: Boolean = false) {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        val signer = FakeSigningService(cards.first()).apply { askConsent = askPin }
        val service = object : SigningService by signer {
            override fun certificates(reader: String?) = cards
            override fun certificate(reader: String?) = cards.single()
        }
        installContainer(AppContainer(app, readerFactory = { _, _ -> FakeReaderGateway() }, signingFactory = { service }))
        awaitMain { app.container.wallet.value.selectedCard?.certificates?.size == cards.size }
    }

    private fun assertTokenFace(safeNet: Boolean = false) {
        assertTrue(showsTag("signing.token.face"))
        assertTrue(shows(if (safeNet) "THALES" else "FEITIAN"))
        assertTrue(shows(if (safeNet) "SafeNet eToken" else "ePass2003"))
        assertFalse(showsTag("sign.identity"))
    }

    private fun assertReady(certificate: CertificateSummary) {
        assertTokenFace(certificate.isIDPrime)
        assertTrue(shows(certificate.commonName))
        val issuer = requireNotNull(certificate.issuerCommonName)
        val expiry = SimpleDateFormat("dd MM yyyy", Locale.ROOT).format(certificate.notAfter)
        assertTrue(shows(issuer))
        assertTrue(shows(expiry))
        assertTrue(shows(string(R.string.card_ready_to_sign)))
        assertTrue(showsDescription(issuer))
        assertTrue(showsDescription(expiry))
    }

    private fun fingerprint(certificate: CertificateSummary) =
        "SHA-256 " + Sha.sha256(requireNotNull(certificate.der)).toHex().uppercase().chunked(8).also { assertEquals(8, it.size) }.joinToString(" ")

    private fun optionDetails(certificate: CertificateSummary): String {
        val date = DateFormat.getDateInstance(DateFormat.MEDIUM)
        return "${date.format(certificate.notBefore)} – ${date.format(certificate.notAfter)}\n${fingerprint(certificate)}"
    }

    @Config(qualifiers = "en-rUS-w800dp-h1120dp-night-mdpi")
    @Test fun selectOnDarkTablet() = chooseAndSwitch()

    @Config(qualifiers = "ru-rRU-w320dp-h640dp-night-xhdpi")
    @Test fun fitFingerprintOnNarrowPhone() = chooseAndSwitch()

    @Test fun chooseARenewalByFingerprintAndSwitchWithoutChangingReaders() = chooseAndSwitch()

    @Config(qualifiers = "ru-rRU-w320dp-h640dp-night-xhdpi")
    @Test fun safeNetFitsTheNarrowPhoneAndKeepsTheChosenCertificate() = chooseAndSwitch(safeNet = true)

    private fun chooseAndSwitch(safeNet: Boolean = false) {
        val credentials = listOf(token(2029, safeNet), token(2030, safeNet, signaturePin = safeNet))
        present(credentials)
        launch(capture = false).use { scenario ->
            lateinit var vm: MainViewModel
            scenario.onActivity { vm = ViewModelProvider(it)[MainViewModel::class.java] }
            awaitTag("token.certificate.choose")
            drawAll()
            assertTokenFace(safeNet)
            assertTrue(shows(string(R.string.token_certificate_summary, 2)))
            assertFalse(shows(string(R.string.card_ready_to_sign)))
            assertNull(app.container.wallet.value.selectedCard?.certificate)
            assertTrue(showsDescription(string(R.string.token_options)))
            var selected: Int? = null
            for (index in listOf(1, 0)) {
                clickTag("token.certificate.choose")
                awaitTag("token.certificate.$index")
                drawAll()
                for ((option, certificate) in credentials.withIndex()) {
                    val row = tag("token.certificate.$option")
                    row.assertTextEquals(certificate.commonName, optionDetails(certificate))
                    if (selected == option) row.assertIsSelected() else row.assertIsNotSelected()
                }
                val chosen = credentials[index]
                selectCertificate(vm, index, chosen)
                val prefix = fingerprint(chosen)
                drawAll()
                selected = index
                tag("token.certificate.choose").assertTextEquals(prefix)
                assertFalse(shows(optionDetails(chosen)))
                assertReady(chosen)
                val layouts = mutableListOf<TextLayoutResult>()
                compose.onNodeWithText(prefix, useUnmergedTree = true)
                    .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                assertTrue(layouts.single().lineCount in 1..3)
                assertFalse((0 until layouts.single().lineCount).any(layouts.single()::isLineEllipsized))
                assertFalse(layouts.single().hasVisualOverflow)
            }
            clickTag("sign.cardOptions")
            assertTrue(shows(string(R.string.token_details)))
            assertTrue(shows(string(R.string.token_reread)))
            assertFalse(shows(string(R.string.card_details_title)))
            clickTag("sign.cardDetails")
            assertTrue(shows(string(R.string.token_details)))
            clickTag("settings.close")
        }
    }

    private fun selectCertificate(vm: MainViewModel, index: Int, chosen: CertificateSummary) {
        // Wallet state arrives from a worker. Drive the sheet's dismissal frames on the test's main thread.
        compose.mainClock.autoAdvance = false
        try {
            clickTag("token.certificate.$index")
            until("selected certificate") {
                !showsTag("token.certificate.$index") && shows(fingerprint(chosen)) &&
                    vm.signCards.value.selected.certificate?.der.contentEquals(chosen.der)
            }
            assertEquals(chosen.usesSignaturePin, vm.signCards.value.selected.certificate?.usesSignaturePin)
            assertNull(app.container.wallet.value.selectedCard?.certificate)
        } finally { compose.mainClock.autoAdvance = true }
    }

    @Test fun documentReviewRequiresAnExplicitChoiceAndKeepsTheTokenVisible() {
        val credentials = listOf(token(2029), token(2030))
        present(credentials)
        launch(capture = false).use { scenario ->
            clickTag("sign.pickFiles")
            answerPicker(scenario, Uri.fromFile(File(app.filesDir, "example.txt").apply { writeText("Example") }))
            awaitTag("sign.submit")
            tag("sign.submit").assertIsNotEnabled()
            assertTokenFace()
            clickTag("token.certificate.choose")
            lateinit var vm: MainViewModel
            scenario.onActivity { vm = ViewModelProvider(it)[MainViewModel::class.java] }
            selectCertificate(vm, 1, credentials[1])
            drawAll()
            assertReady(credentials[1])
            tag("token.certificate.choose").assertTextEquals(fingerprint(credentials[1]))
            tag("sign.submit").assertIsEnabled()
        }
    }

    @Test fun oneTokenCertificateHasNoChooserOrIdentityDetails() {
        val selected = token(2029)
        present(listOf(selected))
        launch(capture = false).use {
            awaitTag("reader.cards")
            drawAll()
            assertReady(selected)
            assertFalse(showsTag("token.certificate.choose"))
            assertEquals(selected.sha1Hex, app.container.wallet.value.selectedCard?.certificate?.sha1Hex)
            app.container.beginBusy()
            try {
                awaitText(string(R.string.step_signing))
                assertFalse(shows(string(R.string.card_ready_to_sign)))
            } finally { app.container.endBusy() }
        }
    }

    @Test fun safeNetSignaturePinIsExplicitAndCanBeSavedWithoutSilentlyEditingInput() {
        val selected = token(2029, safeNet = true, signaturePin = true)
        present(listOf(selected), askPin = true)
        val biometrics = org.robolectric.shadow.api.Shadow.extract<org.robolectric.shadows.ShadowBiometricManager>(
            app.getSystemService(android.hardware.biometrics.BiometricManager::class.java)!!)
        biometrics.setCanAuthenticate(true)
        val userAccount = requireNotNull(selected.copy(usesSignaturePin = false).pinAccountId)
        val signatureAccount = requireNotNull(selected.pinAccountId)
        runBlocking { app.pinStore.edit { it[stringPreferencesKey("pin_v2_$userAccount")] = "opaque" } }
        launch(capture = false).use { scenario ->
            awaitTag("reader.cards")
            drawAll()
            assertReady(selected)
            clickTag("sign.pickFiles")
            answerPicker(scenario, Uri.fromFile(File(app.filesDir, "example.pdf").apply { writeText("%PDF-1.7\n%%EOF\n") }))
            awaitTag("sign.submit")
            compose.mainClock.autoAdvance = false
            clickTag("sign.submit")
            until("the PIN sheet") { app.container.consentBroker.pending.value != null && showsTag("pin.field") }
            drawAll()
            assertTrue(showsDescription(string(R.string.token_safenet_signature_pin_hint)))
            assertTrue(shows(string(R.string.token_safenet_signature_pin_description)))
            assertTrue(shows(string(R.string.token_pin_title)))
            assertTrue(shows(string(R.string.pin_remember)))
            assertFalse("A saved user PIN cannot be offered for the signature PIN", showsTag("pin.useSaved"))
            runBlocking { app.pinStore.edit { it[stringPreferencesKey("pin_v2_$signatureAccount")] = "opaque" } }
            until("the matching signature PIN is available through biometrics") { showsTag("pin.useSaved") }
            tag("pin.field").performTextReplacement("1".repeat(16))
            settle()
            tag("pin.confirm").assertIsEnabled()
            tag("pin.field").performTextReplacement("1".repeat(17))
            settle()
            tag("pin.confirm").assertIsNotEnabled()
            clickTag("pin.cancel")
            compose.mainClock.autoAdvance = true
            until("cancelled signing") { app.container.consentBroker.pending.value == null && !app.container.busy.value }
        }
        runBlocking { app.pinStore.edit { it.clear() } }
    }

    @Test fun safeNetReviewPagerSurvivesASwipeToASavedCardAndBack() = mixedTokenPager("token-saved-documents")

    @Config(qualifiers = "en-rUS-w800dp-h1120dp-night-mdpi")
    @Test fun epassReviewPagerSurvivesASwipeOnATablet() = mixedTokenPager("epass-saved-documents")

    private fun mixedTokenPager(fixture: String) {
        launch(fixture, "sign") { putExtra("capture_method", "reader") }.use { scenario ->
            lateinit var vm: MainViewModel
            scenario.onActivity { vm = ViewModelProvider(it)[MainViewModel::class.java] }
            awaitTag("sign.cardPager")
            awaitTag("sign.submit")
            assertTrue(vm.signCards.value.selected.certificate?.isUsbToken == true)
            tag("sign.submit").assertIsEnabled()
            assertFalse(showsTag("sign.changePin"))
            tag("sign.cardPager").performTouchInput { swipeLeft() }
            until("saved eID selected without unmounting the review pager") {
                vm.signCards.value.waitingForCard && showsTag("sign.savedFace") && showsTag("sign.cardPager")
            }
            assertTrue(showsTag("sign.insertCard"))
            tag("sign.submit").assertIsNotEnabled()
            assertNull(app.container.consentBroker.pending.value)
            tag("sign.cardPager").performTouchInput { swipeRight() }
            until("USB token selected again") {
                vm.signCards.value.selected.certificate?.isUsbToken == true && showsTag("signing.token.face")
            }
            tag("sign.submit").assertIsEnabled()
            clickTag("sign.cardOptions")
            assertTrue(showsTag("sign.cardDetails"))
            assertTrue(shows(string(R.string.token_details)))
            assertTrue(shows(string(R.string.token_reread)))
            assertFalse(showsTag("sign.changePin"))
            assertTrue(vm.signItems.value.isNotEmpty())
            assertNull(app.container.consentBroker.pending.value)
        }
    }

    @Test fun ordinaryEidKeepsItsIdentityCard() {
        present(listOf(token(2029).copy(isEPass2003 = false)))
        launch(capture = false).use {
            awaitTag("reader.cards")
            drawAll()
            assertFalse(showsTag("signing.token.face"))
            assertFalse(showsTag("token.certificate.choose"))
            assertTrue(showsTag("sign.identity"))
            assertTrue(showsDescription(string(R.string.card_options)))
            clickTag("sign.cardOptions")
            assertTrue(shows(string(R.string.card_details_title)))
            assertTrue(shows(string(R.string.action_reread)))
            assertFalse(shows(string(R.string.token_details)))
            assertFalse(shows(string(R.string.token_reread)))
        }
    }
}
