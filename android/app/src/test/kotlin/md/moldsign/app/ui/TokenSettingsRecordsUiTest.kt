package md.moldsign.app.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.flow.first
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.pin.SavedTokenIdentities
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.pinStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNfcAdapter
import java.io.File

/** Fictional public records and opaque storage fixtures. No PIN verification, USB or protected lookup. */
@Config(qualifiers = "en-rUS-w411dp-h891dp-xhdpi")
class TokenSettingsRecordsUiTest : AppUiTest() {
    private val signer = FakeSigningService.withSigningCertificate()

    @Before fun prepare() {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        runBlocking { app.pinStore.edit { it.clear() } }
        app.getSharedPreferences("saved_token_identities", 0).edit().clear().commit()
        signer.certificate = signer.certificate.copy(isIDPrime = true, usesSignaturePin = true)
        val user = signer.certificate.copy(usesSignaturePin = false)
        val epass = user.copy(isIDPrime = false, isEPass2003 = true)
        val tokens = listOf(user, signer.certificate, epass)
        tokens.forEach { SavedTokenIdentities(app).save(it) }
        runBlocking { app.pinStore.edit { records ->
            tokens.forEach { records[stringPreferencesKey("pin_v2_${it.pinAccountId}")] = "opaque fixture ciphertext" }
        } }
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway() }))
        awaitMain { app.container.wallet.value.selectedCard?.certificate?.isIDPrime == true }
    }

    @Test fun lightRecordsKeepIdentityArtworkAndRemovalSeparate() = records(false)

    @Test @Config(qualifiers = "ru-rRU-w320dp-h760dp-xhdpi")
    fun darkNarrowRecordsKeepRolesFingerprintAndRemovalReadable() = records(true)

    private fun records(dark: Boolean) {
        val name = if (dark) "dark-ru-320" else "light-en-phone"
        app.getSharedPreferences("settings", 0).edit().putString("app_theme", if (dark) "dark" else "light").commit()
        val account = requireNotNull(signer.certificate.pinAccountId)
        try { launch(capture = false).use {
            navigate("settings")
            tag("settings.usbTokens").performScrollTo()
            capture("entry-$name", "settings.usbTokens")
            clickTag("settings.usbTokens")
            awaitTag("saved_token_$account")
            tag("saved_token_$account").performScrollTo()
            capture("connected-$name", "usb_tokens")
            tag("saved_token_$account").performScrollTo()
            drawAll()
            capture("saved-$name", "usb_tokens")
            val card = tag("saved_token_$account").fetchSemanticsNode()
            val delete = tag("saved_token_remove_$account").fetchSemanticsNode()
            assertFalse("Record itself never deletes or loads a credential", SemanticsActions.OnClick in card.config)
            assertTrue(delete.boundsInRoot.left >= card.boundsInRoot.left && delete.boundsInRoot.right <= card.boundsInRoot.right)
            assertTrue(delete.boundsInRoot.top >= card.boundsInRoot.top && delete.boundsInRoot.bottom <= card.boundsInRoot.bottom)
            assertTrue("Delete target is 48dp", delete.boundsInRoot.width >= 48 * app.resources.displayMetrics.density - 1)
            compose.onAllNodesWithTag("token.record.artwork", useUnmergedTree = true).assertCountEquals(3)
            assertTrue(shows(string(R.string.token_saved_signature_pin)))
            assertTrue(shows(string(R.string.token_connected)))
            assertTrue(shows(string(R.string.token_change_connect)))
            assertFalse(shows(account.takeLast(8).uppercase()))
            tag("token_more_$account").performScrollTo()
            clickTag("token_more_$account")
            assertTrue(shows(account.takeLast(64).uppercase().chunked(8).joinToString(" ")))
            tag("saved_token_remove_$account").performScrollTo()
            clickTag("saved_token_remove_$account")
            awaitTag("saved_card_confirm_remove")
            assertTrue(shows(string(R.string.token_saved_signature_pin)))
            clickText(string(R.string.action_cancel))
            assertTrue(runBlocking { app.container.pinVault.accounts.first().contains(account) })
            assertTrue(signer.signed.isEmpty())
            assertTrue(signer.pinChanges.isEmpty())
        } } finally { app.getSharedPreferences("settings", 0).edit().remove("app_theme").commit() }
    }

    private fun capture(name: String, targetTag: String) {
        val path = System.getenv("MSIGN_UI_AUDIT_DIR") ?: return
        drawAll()
        val target = tag(targetTag).fetchSemanticsNode()
        val directory = File(path).apply { mkdirs() }
        File(directory, "$name.json").writeText(JSONObject()
            .put("fixture", "Robolectric fictional public token records and opaque saved entries; no hardware or PIN lookup")
            .put("bounds", target.boundsInRoot.toString()).toString(2))
        compose.runOnIdle {
            val view = (target.root as ViewRootForTest).view.rootView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }
}
