package md.moldsign.app.ui

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.pin.SavedTokenIdentities
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.pinStore
import md.moldsign.app.presentation.groupedFingerprint
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.core.CertificateSummary
import md.moldsign.core.TestEidCard
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNfcAdapter
import java.io.File

/** "Change saved PIN" with made-up PINs. No device is connected unless a test says so, and none is ever asked. */
@Config(qualifiers = "ro-rRO-w411dp-h891dp-xhdpi")
class ReplaceSavedPinUiTest : AppUiTest() {
    private val token = CertificateSummary.parse(TestEidCard("MUNTEAN ION").certificate).copy(isIDPrime = true)
    private val card = CertificateSummary.parse(TestEidCard("RUSU ANA").certificate)
    private val account = requireNotNull(token.pinAccountId)
    private val signer = FakeSigningService(token)

    @Before fun prepare() {
        clear()
        ShadowNfcAdapter.setNfcHardwareExists(false)
        org.robolectric.shadow.api.Shadow.extract<org.robolectric.shadows.ShadowBiometricManager>(
            app.getSystemService(android.hardware.biometrics.BiometricManager::class.java)!!).setCanAuthenticate(true)
        SavedTokenIdentities(app).save(token)
        runBlocking { app.pinStore.edit { records ->
            for (id in listOf(account, card.pinAccountId)) records[stringPreferencesKey("pin_v2_$id")] = OLD
        } }
    }

    @After fun clear() {
        listOf("saved_card_identities", "saved_token_identities").forEach { app.getSharedPreferences(it, Context.MODE_PRIVATE).edit().clear().commit() }
        runBlocking { app.pinStore.edit { it.clear() } }
        app.getSharedPreferences("settings", 0).edit().remove("app_theme").commit()
    }

    private fun open(connected: Boolean = false, page: String = "settings.usbTokens", check: () -> Unit) {
        installContainer(AppContainer(app, signingFactory = { signer },
            readerFactory = { _, _ -> if (connected) FakeReaderGateway() else FakeReaderGateway(emptyList()) }))
        app.container.nativeTokensEnabled = true
        assertTrue(app.container.savedCardIdentities.save(card))
        if (connected) awaitMain { app.container.wallet.value.selectedCard?.certificate != null }
        launch(capture = false).use {
            navigate("settings")
            clickTag(page)
            try { check() } finally { compose.mainClock.autoAdvance = true }
            assertTrue("The device was never asked", signer.signed.isEmpty() && signer.tokenPinChanges.isEmpty() && signer.pinChanges.isEmpty())
        }
    }

    private fun stored(id: String?) = runBlocking { app.pinStore.data.first()[stringPreferencesKey("pin_v2_$id")] }

    /** The write waits on another thread and the form closes by itself, so frames are produced by hand. */
    private fun openForm(menu: Boolean = false) {
        compose.mainClock.autoAdvance = false
        clickTag(if (menu) "token.replacePin" else "saved_token_replace_$account")
        until("the form") { showsTag("token.savePin.repeat") }
        settle()
    }

    private fun type(pin: String, repeated: String) {
        tag("token.savePin.field").performTextReplacement(pin)
        tag("token.savePin.repeat").performTextReplacement(repeated)
        settle()
    }

    @Test fun disconnectedTokenTakesTheNewPinTwiceAndNeverClaimsAFailedWrite() = open {
        awaitTag("saved_token_$account")
        drawAll(); shot("tokens-list")
        openForm()
        assertTrue(shows(string(R.string.saved_pin_change_title)))
        assertTrue(shows(string(R.string.saved_pin_change_detail)))
        assertTrue(shows(string(R.string.token_save_pin_hint)))
        assertFalse("The old value is never shown", shows(OLD))
        tag("token.savePin.confirm").assertIsNotEnabled()
        type("87654321", "87654322")
        assertTrue(shows(string(R.string.pin_change_mismatch)))
        tag("token.savePin.confirm").assertIsNotEnabled()
        shot("replace-token-mismatch")
        type("87654321", "87654321")
        tag("token.savePin.confirm").assertIsEnabled()
        // There is no Android Keystore here, so the write itself fails.
        clickTag("token.savePin.confirm")
        until("the failure") { shows(string(R.string.token_save_pin_failed)) }
        settle()
        assertTrue("The form stays open", showsTag("token.savePin.repeat"))
        assertEquals(OLD, stored(account))
        shot("replace-token-failed")
    }

    @Test fun deletingTheSavedPinWithdrawsTheOpenForm() = open {
        openForm()
        type("87654321", "87654321")
        runBlocking { app.container.pinVault.delete(account) }
        until("the form is withdrawn") { !showsTag("token.savePin.repeat") }
        assertNull(stored(account))
    }

    @Test fun lockingTheDeviceWithdrawsTheOpenForm() = open {
        openForm()
        type("87654321", "87654321")
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_OFF))
        until("the form is withdrawn") { !showsTag("token.savePin.repeat") }
        assertEquals(OLD, stored(account))
    }

    @Test fun nothingIsReplacedWhileTheReaderIsBusy() = open {
        awaitTag("saved_token_$account")
        app.container.beginBusy()
        try {
            until("the row is off") { runCatching { tag("saved_token_replace_$account").assertIsNotEnabled() }.isSuccess }
        } finally { app.container.endBusy() }
    }

    @Test fun theTokenMenuOffersItOnlyWithASavedPin() = open(connected = true) {
        navigate("sign")
        clickTag("sign.cardOptions")
        val order = listOf("token.changePin", "pin.puk.notImplemented", "token.replacePin", "token.deletePin", "sign.tokenPinChangeHelp")
        val tops = order.map { tag(it).fetchSemanticsNode().boundsInRoot.top }
        assertEquals(tops.sorted(), tops)
        shot("token-menu")
        openForm(menu = true)
        clickText(string(R.string.action_cancel))
        until("the form is closed") { !showsTag("token.savePin.repeat") }
        compose.mainClock.autoAdvance = true
        runBlocking { app.container.pinVault.delete(account) }
        settle()
        clickTag("sign.cardOptions")
        until("the menu without a saved PIN") { showsTag("token.savePin") }
        assertFalse(showsTag("token.replacePin"))
    }

    @Test fun anIdCardOffersItBesideItsOtherSavedPinAction() = open(page = "card.savedPins") {
        clickTag("saved_card_${card.sha1Hex}")
        awaitTag("saved_card_replace_pin")
        assertTrue(shows(string(R.string.eidui_pin_remove)))
        tag("saved_card_replace_pin").performScrollTo()
        shot("id-card-manage")
        clickTag("saved_card_replace_pin")
        awaitTag("saved_card_pin_repeat")
        assertTrue(shows(string(R.string.saved_pin_change_detail)))
        tag("saved_card_pin").performTextReplacement("4321")
        tag("saved_card_pin_repeat").performTextReplacement("4322")
        settle()
        assertTrue(shows(string(R.string.pin_change_mismatch)))
        tag("saved_card_pin_save").assertIsNotEnabled()
        shot("replace-id-card-mismatch")
        tag("saved_card_pin_repeat").performTextReplacement("4321")
        settle()
        clickTag("saved_card_pin_save")
        awaitText(string(R.string.eidui_failed_save))
        assertEquals(OLD, stored(card.pinAccountId))
        // Deleted while the form is open.
        clickTag("saved_card_replace_pin")
        awaitTag("saved_card_pin_repeat")
        runBlocking { app.container.pinVault.delete(requireNotNull(card.pinAccountId)) }
        until("the form is withdrawn") { !showsTag("saved_card_pin_repeat") && !showsTag("saved_card_replace_pin") }
        assertNull(stored(card.pinAccountId))
    }

    @Test fun savedCardsListsIdCardsOnlyAndEveryTokenPinStaysOnItsOwnPage() = open(page = "card.savedPins") {
        awaitTag("saved_card_${card.sha1Hex}")
        assertFalse(showsTag("saved_token_$account"))
        assertFalse(shows("SafeNet"))
        shot("saved-cards")
        clickTag("saved_cards_back")
        clickTag("settings.usbTokens")
        awaitTag("saved_token_$account")
        assertFalse(showsTag("saved_card_${card.sha1Hex}"))
        clickTag("token_more_$account")
        assertTrue(shows(groupedFingerprint(account.takeLast(64))))
        shot("tokens-details")
    }

    @Test fun savedCardsIsEmptyWithOnlyATokenPin() {
        runBlocking { app.pinStore.edit { it.remove(stringPreferencesKey("pin_v2_${card.pinAccountId}")) } }
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway(emptyList()) }))
        app.container.nativeTokensEnabled = false
        launch(capture = false).use {
            navigate("settings")
            clickTag("card.savedPins")
            awaitText(string(R.string.eidui_card_saved_empty))
            assertFalse(showsTag("saved_token_$account"))
            clickTag("saved_cards_back")
            clickTag("settings.usbTokens")
            awaitTag("saved_token_remove_$account")
        }
    }

    @Test @Config(qualifiers = "ro-rRO-w411dp-h891dp-night-xhdpi")
    fun darkPictures() = open {
        awaitTag("saved_token_$account")
        shot("tokens-list")
        openForm()
        shot("replace-token")
    }

    private fun shot(name: String) {
        val path = System.getenv("MSIGN_UI_AUDIT_DIR") ?: return
        drawAll()
        val night = app.resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK == android.content.res.Configuration.UI_MODE_NIGHT_YES
        compose.runOnIdle {
            val view = (compose.onAllNodes(isRoot()).fetchSemanticsNodes().last().root as ViewRootForTest).view.rootView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            File(File(path).apply { mkdirs() }, "$name-${if (night) "dark" else "light"}.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }

    private companion object { const val OLD = "opaque fixture ciphertext" }
}
