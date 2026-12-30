package md.moldsign.app.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.flow.first
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.pin.SavedTokenIdentities
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.pinStore
import md.moldsign.app.presentation.groupedFingerprint
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNfcAdapter
import java.io.File

/** Fictional public identities only; help never enters a PIN, invokes a manager, or mutates saved records. */
@Config(qualifiers = "en-rUS-w411dp-h891dp-xhdpi")
class TokenPinChangeHelpUiTest : AppUiTest() {
    private val signer = FakeSigningService.withSigningCertificate()

    @Before fun prepare() {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        runBlocking { app.pinStore.edit { it.clear() } }
        app.getSharedPreferences("saved_token_identities", 0).edit().clear().commit()
    }

    private fun present(safeNet: Boolean, signature: Boolean = false) {
        signer.certificate = signer.certificate.copy(isIDPrime = safeNet, isEPass2003 = !safeNet, usesSignaturePin = signature)
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway() }))
        awaitMain { app.container.wallet.value.selectedCard?.certificate?.pinAccountId == signer.certificate.pinAccountId }
    }

    private fun openSelectedHelp() {
        val face = tag("signing.token.face").fetchSemanticsNode().boundsInRoot
        val menu = tag("sign.cardOptions").fetchSemanticsNode().boundsInRoot
        assertTrue("Token options stay on the face", menu.left >= face.left && menu.right <= face.right &&
            menu.top >= face.top && menu.bottom <= face.bottom)
        assertTrue("Token options retain a 48dp touch target", menu.width >= 48 * app.resources.displayMetrics.density - 1)
        capture("token-face-${if (signer.certificate.isEPass2003) "epass2003" else "safenet"}", "signing.token.face")
        clickTag("sign.cardOptions")
        assertMenu()
        assertTrue(signer.pinChanges.isEmpty())
        capture("token-menu-${if (signer.certificate.isEPass2003) "epass2003" else "safenet"}", "token.changePin")
        clickTag("sign.tokenPinChangeHelp")
        awaitTag("token.pinChangeHelp")
        assertTrue(shows(string(R.string.token_pin_change_help_title)))
        assertTrue(shows(signer.certificate.signingHolder))
        assertTrue(shows(groupedFingerprint(requireNotNull(signer.certificate.pinAccountId).takeLast(64))))
        assertTrue(shows(string(R.string.cert_label_sha_256_fingerprint)))
        assertFalse(showsTag("pin.field"))
        assertTrue(showsTag("settings.close"))
        assertTrue(showsTag("token.pinChangeHelp.manage"))
    }

    /** The same items in the same order for both families: change, PUK (not possible yet), save or delete, help. */
    private fun assertMenu() {
        val certificate = signer.certificate
        val saved = requireNotNull(certificate.pinAccountId) in savedAccounts()
        val order = listOf("token.changePin", "pin.puk.notImplemented") +
            (if (saved) listOf("token.replacePin", "token.deletePin") else listOf("token.savePin")) + "sign.tokenPinChangeHelp"
        val tops = order.map { tag(it).fetchSemanticsNode().boundsInRoot.top }
        assertEquals("Menu order", tops.sorted(), tops)
        assertFalse(showsTag(if (saved) "token.savePin" else "token.deletePin"))
        assertTrue(shows(string(R.string.token_change_pin)))
        assertTrue(shows(string(R.string.pin_puk_not_implemented)))
        tag("pin.puk.notImplemented").assertIsNotEnabled()
        if (certificate.usesSignaturePin) {
            tag("token.changePin").assertIsNotEnabled()
            assertTrue(shows(string(R.string.token_change_signature_reason)))
        } else tag("token.changePin").assertIsEnabled()
    }

    private fun savedAccounts() = runBlocking { app.container.pinVault.accounts.first() }

    @Test fun selectedSignatureHelpNavigatesToCanonicalManagementWithoutDeleting() {
        present(safeNet = true, signature = true)
        val account = requireNotNull(signer.certificate.pinAccountId)
        SavedTokenIdentities(app).save(signer.certificate)
        runBlocking { app.pinStore.edit { it[stringPreferencesKey("pin_v2_$account")] = "opaque fixture ciphertext" } }
        launch(capture = false).use {
            openSelectedHelp()
            assertTrue(shows(string(R.string.token_saved_signature_pin)))
            assertTrue(shows(string(R.string.token_pin_change_help_safenet_signature)))
            assertFalse(shows(string(R.string.token_pin_change_help_safenet_user)))
            assertTrue(shows(string(R.string.token_pin_change_help_linked)))
            capture("safenet-signature-help")
            clickTag("token.pinChangeHelp.manage")
            awaitTag("usb_tokens")
            awaitTag("saved_token_$account")
            assertFalse(showsTag("token.pinChangeHelp"))
            assertTrue(account in savedAccounts())
            tag("saved_token_remove_$account").performScrollTo()
            clickTag("saved_token_remove_$account")
            awaitTag("saved_card_confirm_remove")
            assertTrue(account in savedAccounts())
            clickText(string(R.string.action_cancel))
            assertTrue(account in savedAccounts())
            assertTrue(signer.signed.isEmpty())
            assertTrue(signer.pinChanges.isEmpty())
        }
    }

    @Test fun selectedUserHelpUsesOnlyTheSelectedSafeNetRole() {
        present(safeNet = true)
        launch(capture = false).use {
            openSelectedHelp()
            assertTrue(shows(string(R.string.token_saved_user_pin)))
            assertTrue(shows(string(R.string.token_pin_change_help_safenet_user)))
            assertFalse(shows(string(R.string.token_pin_change_help_safenet_signature)))
            clickTag("settings.close")
            assertFalse(showsTag("token.pinChangeHelp"))
        }
    }

    @Test @Config(qualifiers = "ru-rRU-w320dp-h720dp-xhdpi")
    fun epassHelpKeepsCloseAndManagementReachableOnANarrowPhone() {
        present(safeNet = false)
        org.robolectric.RuntimeEnvironment.setFontScale(1.5f)
        try { launch(capture = false).use {
            openSelectedHelp()
            assertTrue(shows(string(R.string.token_saved_user_pin)))
            assertTrue(shows(string(R.string.token_pin_change_help_epass)))
            assertFalse(shows(string(R.string.token_pin_change_help_linked)))
            drawAll()
            val body = tag("token.pinChangeHelp").fetchSemanticsNode().boundsInRoot
            val action = tag("token.pinChangeHelp.manage").fetchSemanticsNode().boundsInRoot
            val close = tag("settings.close").fetchSemanticsNode().boundsInRoot
            assertTrue(action.top >= body.top && action.bottom <= body.bottom)
            assertTrue(close.bottom <= body.top)
            capture("epass-user-help-ru-320")
            clickTag("settings.close")
            assertFalse(showsTag("token.pinChangeHelp"))
        } } finally { org.robolectric.RuntimeEnvironment.setFontScale(1f) }
    }

    @Test fun genericSettingsHelpWorksWithSupportOffAndNoConnectedToken() {
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway(emptyList()) }))
        app.container.nativeTokensEnabled = false
        launch(capture = false).use {
            navigate("settings")
            clickTag("settings.usbTokens")
            clickTag("usb_tokens.pinChangeHelp")
            awaitTag("token.pinChangeHelp")
            assertFalse(showsTag("token.pinChangeHelp.identity"))
            assertFalse(showsTag("token.pinChangeHelp.manage"))
            assertTrue(shows(string(R.string.token_pin_change_help_epass)))
            assertTrue(shows(string(R.string.token_pin_change_help_safenet)))
            assertTrue(shows(string(R.string.token_pin_change_help_linked)))
            assertTrue(shows(string(R.string.token_pin_change_help_saved)))
            assertFalse(showsTag("pin.field"))
            capture("generic-usb-help")
            clickTag("settings.close")
            assertTrue(showsTag("usb_tokens"))
            assertFalse(app.container.nativeTokensEnabled)
            assertTrue(savedAccounts().isEmpty())
            assertTrue(signer.pinChanges.isEmpty())
        }
    }

    @Test fun eidOptionsRetainTheirOwnChangeActionWithoutTokenHelp() {
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway() }))
        awaitMain { app.container.wallet.value.selectedCard?.certificate != null }
        launch(capture = false).use {
            clickTag("sign.cardOptions")
            assertFalse(showsTag("sign.tokenPinChangeHelp"))
            tag("sign.changePin").assertIsEnabled()
            assertFalse(showsTag("token.changePin"))
            tag("pin.puk.notImplemented").assertIsNotEnabled()
            assertTrue(shows(string(R.string.pin_puk_not_implemented)))
        }
    }

    private fun capture(name: String, targetTag: String = "token.pinChangeHelp") {
        val path = System.getenv("MSIGN_UI_AUDIT_DIR") ?: return
        drawAll()
        val target = tag(targetTag).fetchSemanticsNode()
        val root = compose.onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes().first { it.root === target.root }
        val nodes = JSONArray()
        fun visit(node: SemanticsNode) {
            val c = node.config
            val b = node.boundsInRoot
            nodes.put(JSONObject().put("tag", c.getOrNull(SemanticsProperties.TestTag))
                .put("text", JSONArray(c.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }))
                .put("click", SemanticsActions.OnClick in c)
                .put("bounds", JSONArray(listOf(b.left, b.top, b.right, b.bottom))))
            node.children.forEach(::visit)
        }
        visit(root)
        val directory = File(path).apply { mkdirs() }
        File(directory, "$name.json").writeText(JSONObject().put("fixture", "Robolectric native graphics; fictional public certificate; no PIN, provider or hardware operation")
            .put("nodes", nodes).toString(2))
        compose.runOnIdle {
            val view = (target.root as ViewRootForTest).view.rootView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }
}
