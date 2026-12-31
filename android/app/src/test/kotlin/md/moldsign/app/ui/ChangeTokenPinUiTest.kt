package md.moldsign.app.ui

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.pinStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.core.TokenPinChangeResult
import md.moldsign.core.TokenPinChangeResultKind
import md.moldsign.core.TokenPinCounterMeaning
import md.moldsign.core.TokenPinRetries
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNfcAdapter

/** The change sheet from the token's own menu, with a fake token and made-up PINs. */
@Config(qualifiers = "en-rUS-w411dp-h891dp-xhdpi")
class ChangeTokenPinUiTest : AppUiTest() {
    private val signer = FakeSigningService.withSigningCertificate()

    @Before fun prepare() {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        runBlocking { app.pinStore.edit { it.clear() } }
        signer.certificate = signer.certificate.copy(isIDPrime = true)
        signer.tokenRetries = TokenPinRetries(TokenPinCounterMeaning.REMAINING, 5, 5)
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway() }))
        app.container.nativeTokensEnabled = true
        awaitMain { app.container.wallet.value.selectedCard?.certificate?.isIDPrime == true }
    }

    private fun open() {
        clickTag("sign.cardOptions")
        clickTag("token.changePin")
        awaitTag("pinChange.current")
    }

    private fun type(current: String, new: String, repeated: String = new) {
        for ((field, value) in listOf("current" to current, "new" to new, "repeat" to repeated)) {
            tag("pinChange.$field").performScrollTo()
            tag("pinChange.$field").performTextReplacement(value)
        }
    }

    @Test fun wrongPinIsTypedAgainAndAConfirmedChangeOffersSavingSeparately() {
        val account = requireNotNull(signer.certificate.pinAccountId)
        runBlocking { app.pinStore.edit { it[stringPreferencesKey("pin_v2_$account")] = "opaque fixture ciphertext" } }
        launch(capture = false).use {
            open()
            awaitText(string(R.string.token_attempts_left, 5))
            tag("pinChange.submit").assertIsNotEnabled()
            type("12345678", "8765")
            tag("pinChange.submit").assertIsNotEnabled()
            type("12345678", "87654321")
            // Shown PINs never reach accessibility services.
            clickTag("pinChange.show")
            assertFalse(dump().contains("87654321"))
            assertEquals("•".repeat(8), tag("pinChange.new").fetchSemanticsNode().config.getOrNull(SemanticsProperties.EditableText)?.text)
            signer.tokenPinAnswer = { TokenPinChangeResult(TokenPinChangeResultKind.WRONG_CURRENT, 4) }
            tag("pinChange.submit").assertIsEnabled()
            clickTag("pinChange.submit")
            awaitText(string(R.string.token_change_wrong))
            assertTrue(shows(string(R.string.token_attempts_left, 4)))
            assertTrue("Hidden again", shows(string(R.string.pin_show)))
            tag("pinChange.submit").assertIsNotEnabled()
            assertEquals(1, signer.tokenPinChanges.size)
            assertFalse(account in runBlocking { app.container.pinVault.accounts.first() })
            assertFalse(showsTag("pinChange.saveNew"))

            signer.tokenPinAnswer = { TokenPinChangeResult(TokenPinChangeResultKind.CHANGED) }
            type("12345679", "87654321")
            clickTag("pinChange.submit")
            awaitTag("pinChange.done")
            assertFalse(showsTag("pinChange.current"))
            assertEquals(2, signer.tokenPinChanges.size)
            assertTrue("Never saved by itself", runBlocking { app.container.pinVault.accounts.first() }.isEmpty())
            clickTag("pinChange.close")
            assertFalse(showsTag("pinChange.sheet"))
        }
    }

    @Test fun tooFewAttemptsAndAnUnknownOutcomeEndTheChange() {
        signer.tokenRetries = TokenPinRetries(TokenPinCounterMeaning.REMAINING, 1, 5)
        launch(capture = false).use {
            open()
            awaitTag("pinChange.warning")
            type("12345678", "87654321")
            tag("pinChange.submit").assertIsNotEnabled()
            clickTag("pinChange.cancel")
            until("closed") { !showsTag("pinChange.sheet") }
            assertTrue(signer.tokenPinChanges.isEmpty())

            // A status that cannot be read shows nothing and does not block.
            signer.tokenRetries = null
            signer.tokenPinAnswer = { TokenPinChangeResult(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN) }
            open()
            assertFalse(showsTag("pinChange.status"))
            type("12345678", "87654321")
            clickTag("pinChange.submit")
            awaitText(string(R.string.token_change_unknown))
            assertFalse(showsTag("pinChange.submit"))
            assertFalse(showsTag("pinChange.saveNew"))
            assertEquals(1, signer.tokenPinChanges.size)
        }
    }
}
