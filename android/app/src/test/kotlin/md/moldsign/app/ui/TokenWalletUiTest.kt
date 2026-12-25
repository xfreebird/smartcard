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
import androidx.compose.ui.text.TextLayoutResult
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
    private fun token(year: Int): CertificateSummary {
        val date = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT)
        return CertificateSummary.parse(TestEidCard("POPESCU ION").certificate).copy(
            isEPass2003 = true, issuerCommonName = "MDQSign CA",
            notBefore = date.parse("${year - 4}-06-12")!!, notAfter = date.parse("$year-06-12")!!,
        )
    }

    private fun present(cards: List<CertificateSummary>) {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        val service = object : SigningService by FakeSigningService(cards.first()) {
            override fun certificates(reader: String?) = cards
            override fun certificate(reader: String?) = cards.single()
        }
        installContainer(AppContainer(app, readerFactory = { _, _ -> FakeReaderGateway() }, signingFactory = { service }))
        awaitMain { app.container.wallet.value.selectedCard?.certificates?.size == cards.size }
    }

    private fun assertTokenFace() {
        assertTrue(showsTag("signing.token.face"))
        assertTrue(shows("FEITIAN"))
        assertTrue(shows("ePass2003"))
        assertFalse(showsTag("sign.identity"))
    }

    private fun assertReady(certificate: CertificateSummary) {
        assertTokenFace()
        assertTrue(shows(certificate.commonName))
        val issuer = requireNotNull(certificate.issuerCommonName)
        val expiry = SimpleDateFormat("dd.MM.yyyy", Locale.ROOT).format(certificate.notAfter)
        assertTrue(shows(issuer))
        assertTrue(shows(expiry))
        assertTrue(shows(string(R.string.card_ready_to_sign)))
        assertTrue(showsDescription(issuer))
        assertTrue(showsDescription(expiry))
    }

    private fun fingerprint(certificate: CertificateSummary) =
        "SHA-256 ${Sha.sha256(requireNotNull(certificate.der)).toHex().take(16)}"

    private fun optionDetails(certificate: CertificateSummary): String {
        val date = DateFormat.getDateInstance(DateFormat.MEDIUM)
        return "${date.format(certificate.notBefore)} – ${date.format(certificate.notAfter)}\n${fingerprint(certificate)}"
    }

    @Config(qualifiers = "en-rUS-w800dp-h1120dp-night-mdpi")
    @Test fun selectOnDarkTablet() = chooseAndSwitch()

    @Config(qualifiers = "ru-rRU-w320dp-h640dp-night-xhdpi")
    @Test fun fitFingerprintOnNarrowPhone() = chooseAndSwitch()

    @Test fun chooseARenewalByFingerprintAndSwitchWithoutChangingReaders() = chooseAndSwitch()

    private fun chooseAndSwitch() {
        val credentials = listOf(token(2029), token(2030))
        present(credentials)
        launch(capture = false).use { scenario ->
            lateinit var vm: MainViewModel
            scenario.onActivity { vm = ViewModelProvider(it)[MainViewModel::class.java] }
            awaitTag("token.certificate.choose")
            drawAll()
            assertTokenFace()
            assertTrue(shows(string(R.string.token_signing_certificates)))
            assertTrue(shows("2", substring = false))
            assertFalse(shows(string(R.string.card_ready_to_sign)))
            assertNull(app.container.wallet.value.selectedCard?.certificate)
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
                clickTag("token.certificate.$index")
                val chosen = credentials[index]
                val prefix = fingerprint(chosen)
                until("selected certificate") {
                    !showsTag("token.certificate.$index") && shows(prefix) &&
                        vm.signCards.value.selected.certificate?.der.contentEquals(chosen.der)
                }
                assertNull(app.container.wallet.value.selectedCard?.certificate)
                drawAll()
                selected = index
                tag("token.certificate.choose").assertTextEquals(prefix)
                assertFalse(shows(optionDetails(chosen)))
                assertReady(chosen)
                val layouts = mutableListOf<TextLayoutResult>()
                compose.onNodeWithText(prefix, useUnmergedTree = true)
                    .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                assertEquals(1, layouts.single().lineCount)
                assertFalse(layouts.single().isLineEllipsized(0))
                assertFalse(layouts.single().hasVisualOverflow)
            }
        }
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
            clickTag("token.certificate.1")
            awaitText(fingerprint(credentials[1]))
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

    @Test fun ordinaryEidKeepsItsIdentityCard() {
        present(listOf(token(2029).copy(isEPass2003 = false)))
        launch(capture = false).use {
            awaitTag("reader.cards")
            drawAll()
            assertFalse(showsTag("signing.token.face"))
            assertFalse(showsTag("token.certificate.choose"))
            assertTrue(showsTag("sign.identity"))
        }
    }
}
