package md.moldsign.app.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.runBlocking
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.application.PinRequest
import md.moldsign.core.ConsentResult
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.pinStore
import md.moldsign.app.pin.SavedTokenIdentities
import md.moldsign.app.testing.FakeMediaStore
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

/** Sanitized Compose fixtures, with optional PNG/semantics output. No hardware, entered PIN or biometric operation. */
@Config(qualifiers = "en-rUS-w411dp-h891dp-xhdpi")
class TokenPinDesignUiTest : AppUiTest() {
    private val before = System.getenv("MSIGN_UI_AUDIT_PHASE") == "before"
    private val signer = FakeSigningService.withSigningCertificate().apply { askConsent = true }

    @Before fun prepare() {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        FakeMediaStore.install()
        runBlocking { app.pinStore.edit { it.clear() } }
        app.getSharedPreferences("saved_card_identities", 0).edit().clear().commit()
        app.getSharedPreferences("saved_token_identities", 0).edit().clear().commit()
        val biometrics = org.robolectric.shadow.api.Shadow.extract<org.robolectric.shadows.ShadowBiometricManager>(
            app.getSystemService(android.hardware.biometrics.BiometricManager::class.java)!!)
        biometrics.setCanAuthenticate(true)
        signer.certificate = signer.certificate.copy(isIDPrime = true, usesSignaturePin = true)
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway() }))
        app.container.nativeTokensEnabled = true
        awaitMain { app.container.wallet.value.selectedCard?.certificate?.isIDPrime == true }
    }

    @Test fun nativeSupportHasOneLabelledToggle() {
        launch(capture = false).use {
            navigate("settings")
            if (!before) clickTag("settings.usbTokens")
            awaitTag("settings.nativeTokens")
            tag("settings.nativeTokens").performScrollTo()
            drawAll()
            capture("native-support", tag("settings.nativeTokens").fetchSemanticsNode())
            if (!before) {
                val node = tag("settings.nativeTokens")
                assertTrue(node.fetchSemanticsNode().config.getOrNull(SemanticsProperties.Text).orEmpty()
                    .any { it.text == string(R.string.token_native_title) })
                node.assertIsOn()
                assertSingleToggle("settings.nativeTokens")
                clickTag("settings.nativeTokens")
                node.assertIsOff()
                assertFalse(app.container.nativeTokensEnabled)
                clickTag("settings.nativeTokens")
                assertTrue(app.container.nativeTokensEnabled)
            }
        }
    }

    @Test fun rememberPinHasOneLabelledToggle() = pinSheet(saved = false)

    @Test fun savedTokenReuseIsExplicitAndRemainsProtected() = pinSheet(saved = true)

    @Test fun browserPromptOffersRememberWithoutSavingACancelledRequest() {
        val request = PinRequest("https://msign.gov.md", listOf("fixture.pdf"), "PAdES-T", signer.certificate)
        val operation = app.container.consentBroker.beginPinSaving(request)
        val executor = Executors.newSingleThreadExecutor()
        try {
            launch(capture = false).use {
                val result = executor.submit<ConsentResult> {
                    app.container.consentBroker.withPinSaving(operation) { app.container.consentBroker.obtainPin(request) }
                }
                awaitTag("pin.field")
                assertTrue(showsTag("pin.remember"))
                assertTrue(shows("msign.gov.md"))
                assertTrue(shows("fixture.pdf"))
                assertSingleToggle("pin.remember")
                clickTag("pin.cancel")
                assertSame(ConsentResult.Cancelled, result.get(2, TimeUnit.SECONDS))
                assertNull(operation.afterSuccess(signer.certificate))
                assertNull(app.container.pendingPinSave.value)
            }
        } finally { operation.close(); app.container.consentBroker.cancelPending(); executor.shutdownNow() }
    }

    /** A PIN remembered at one MPass login is offered at the next, only for the same token role and only after a prompt. */
    @Test fun mpassLoginOffersThePinSavedForTheSafeNetUserRole() {
        val user = signer.certificate.copy(usesSignaturePin = false)
        val request = PinRequest("https://mpass.gov.md", listOf("document.xml"), "XAdES-T", user)
        val executor = Executors.newSingleThreadExecutor()
        try {
            launch(capture = false).use {
                for (saved in listOf(false, true)) {
                    if (saved) runBlocking { app.pinStore.edit {
                        it[stringPreferencesKey("pin_v2_${user.pinAccountId}")] = "opaque fixture ciphertext"
                    } }
                    val result = executor.submit<ConsentResult> { app.container.consentBroker.obtainPin(request) }
                    awaitTag("pin.field")
                    assertTrue(shows("mpass.gov.md"))
                    until("saved PIN offered: $saved") { showsTag("pin.useSaved") == saved }
                    assertFalse("Nothing is answered without the holder", result.isDone)
                    clickTag("pin.cancel")
                    assertSame(ConsentResult.Cancelled, result.get(2, TimeUnit.SECONDS))
                    until("the prompt closing") { !showsTag("pin.field") }
                }
            }
        } finally { app.container.consentBroker.cancelPending(); executor.shutdownNow() }
    }

    @Test @Config(qualifiers = "ru-rRU-w320dp-h720dp-xhdpi")
    fun signatureRoleLabelFitsANarrowRussianPhone() = pinSheet(saved = false, artifactSuffix = "-ru-320")

    @Test @Config(qualifiers = "ru-rRU-w320dp-h720dp-xhdpi")
    fun userRoleLabelFitsANarrowRussianPhone() {
        signer.certificate = signer.certificate.copy(usesSignaturePin = false)
        app.container.rereadCards()
        awaitMain { app.container.wallet.value.selectedCard?.certificate?.usesSignaturePin == false }
        pinSheet(saved = false, artifactSuffix = "-ru-320-user")
    }

    @Test @Config(qualifiers = "ru-rRU-w320dp-h720dp-xhdpi")
    fun epassLabelFitsANarrowRussianPhone() {
        signer.certificate = signer.certificate.copy(isIDPrime = false, isEPass2003 = true, usesSignaturePin = false)
        app.container.rereadCards()
        awaitMain { app.container.wallet.value.selectedCard?.certificate?.isEPass2003 == true }
        pinSheet(saved = false, artifactSuffix = "-ru-320-epass")
    }

    private fun pinSheet(saved: Boolean, artifactSuffix: String = "") {
        if (saved) runBlocking { app.pinStore.edit {
            it[stringPreferencesKey("pin_v2_${signer.certificate.pinAccountId}")] = "opaque fixture ciphertext"
        } }
        launch(capture = false).use { scenario ->
            clickTag("sign.pickFiles")
            answerPicker(scenario, Uri.fromFile(File(app.filesDir, "fixture.pdf").apply { writeText("%PDF-1.7\n%%EOF\n") }))
            awaitTag("sign.submit")
            compose.mainClock.autoAdvance = false
            clickTag("sign.submit")
            until("the fictional token PIN dialog") { app.container.consentBroker.pending.value != null && showsTag("pin.field") }
            settle(500) // Let the field's requested focus and Material label animation finish.
            drawAll()
            assertTrue(shows(string(R.string.token_pin_title)))
            val labelId = when {
                signer.certificate.isEPass2003 -> R.string.token_epass_pin_label
                signer.certificate.usesSignaturePin -> R.string.token_safenet_signature_pin_label
                else -> R.string.token_safenet_pin_label
            }
            val helpId = when {
                signer.certificate.isEPass2003 -> R.string.token_epass_pin_description
                signer.certificate.usesSignaturePin -> R.string.token_safenet_signature_pin_description
                else -> R.string.token_safenet_pin_description
            }
            assertTrue(shows(string(helpId)))
            assertEquals(saved, showsTag("pin.useSaved"))
            capture((if (saved) "token-pin-reuse" else "token-pin-remember") + artifactSuffix, tag("pin.dialog").fetchSemanticsNode())
            if (!before) {
                val field = tag("pin.field").fetchSemanticsNode().boundsInRoot
                val label = compose.onNodeWithText(string(labelId), useUnmergedTree = true)
                val bounds = label.fetchSemanticsNode().boundsInRoot
                assertTrue("The full role label stays inside the field", bounds.left >= field.left && bounds.right <= field.right)
                val layout = mutableListOf<TextLayoutResult>()
                label.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layout) }
                assertTrue(layout.isNotEmpty())
                // The floating label keeps a wider allocated paragraph than its wrap-content box.
                // Check actual line extents, including ellipsis/height, instead of that container width.
                val measurements = labelMeasurements(bounds.width, layout)
                System.getenv("MSIGN_UI_AUDIT_DIR")?.let { directory ->
                    File(directory, "token-pin${artifactSuffix.ifEmpty { if (saved) "-reuse" else "-remember" }}.label-layout.json")
                        .writeText(measurements.toString(2))
                }
                assertTrue("The persistent role label must fit: $measurements", layout.all { result ->
                    !result.didOverflowHeight && (0 until result.lineCount).all { line ->
                        !result.isLineEllipsized(line) && result.getLineRight(line) - result.getLineLeft(line) <= bounds.width + 1f
                    }
                })
                val remember = tag("pin.remember")
                assertTrue(remember.fetchSemanticsNode().config.getOrNull(SemanticsProperties.Text).orEmpty()
                    .any { it.text == string(R.string.pin_remember) })
                remember.assertIsOff()
                assertSingleToggle("pin.remember")
                clickTag("pin.remember")
                remember.assertIsOn()
                capture((if (saved) "token-pin-reuse-enabled" else "token-pin-remember-enabled") + artifactSuffix, tag("pin.dialog").fetchSemanticsNode())
            }
            clickTag("pin.cancel")
            compose.mainClock.autoAdvance = true
            until("the prompt is cancelled without a PIN") { app.container.consentBroker.pending.value == null && !app.container.busy.value }
            assertTrue(signer.signed.isEmpty())
        }
        runBlocking { app.pinStore.edit { it.clear() } }
    }

    private fun assertSingleToggle(tag: String) {
        val root = compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().single()
        fun clickTargets(node: SemanticsNode): Int = (if (SemanticsActions.OnClick in node.config) 1 else 0) + node.children.sumOf(::clickTargets)
        assertEquals("The label and switch must form one toggle target", 1, clickTargets(root))
    }

    private fun labelMeasurements(width: Float, layouts: List<TextLayoutResult>): JSONObject = JSONObject()
        .put("fixture", "Robolectric Compose; empty PIN; settled focused label; no native keyboard")
        .put("labelSemanticWidth", width).put("glyphWidthRoundingTolerancePhysicalPixels", 1)
        .put("measurements", JSONArray(layouts.map { result ->
            JSONObject().put("layoutWidth", result.size.width).put("allocatedParagraphWidth", result.multiParagraph.width)
                .put("verticalOverflow", result.didOverflowHeight).put("lines", JSONArray((0 until result.lineCount).map { line ->
                    val lineWidth = result.getLineRight(line) - result.getLineLeft(line)
                    JSONObject().put("left", result.getLineLeft(line)).put("right", result.getLineRight(line))
                        .put("glyphWidth", lineWidth).put("excessPhysicalPixels", (lineWidth - width).coerceAtLeast(0f))
                        .put("ellipsized", result.isLineEllipsized(line))
                }))
        }))

    @Test fun manualEidSaveExplainsThatTheCardChecksItWhenSigning() {
        signer.certificate = signer.certificate.copy(isIDPrime = false, usesSignaturePin = false)
        app.container.rereadCards()
        app.container.savedCardIdentities.save(signer.certificate)
        awaitMain { app.container.wallet.value.selectedCard?.certificate?.isUsbToken == false }
        launch(capture = false).use {
            navigate("settings")
            clickTag("card.savedPins")
            clickTag("saved_card_${signer.certificate.sha1Hex}")
            clickText(string(R.string.eidui_pin_set))
            awaitText(string(R.string.eidui_pin_hint))
            drawAll()
            capture("manual-eid-save", compose.onNodeWithText(string(R.string.eidui_pin_hint), useUnmergedTree = true).fetchSemanticsNode())
            assertTrue(shows(string(R.string.eidui_pin_hint)))
            assertTrue(signer.pinChanges.isEmpty())
            clickText(string(R.string.action_cancel))
        }
    }

    @Test fun tokenManagementSeparatesSupportAndDisconnectedPinRoles() {
        if (before) return // The dedicated page has no prior UI; the old support control is captured separately.
        val signature = signer.certificate
        val user = signature.copy(usesSignaturePin = false)
        val tokens = listOf(user, signature)
        tokens.forEach { SavedTokenIdentities(app).save(it) }
        runBlocking { app.pinStore.edit { records ->
            tokens.forEach { records[stringPreferencesKey("pin_v2_${it.pinAccountId}")] = "opaque fixture ciphertext" }
        } }
        installContainer(AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway() }))
        launch(capture = false).use {
            navigate("settings")
            clickTag("settings.usbTokens")
            awaitTag("saved_token_${signature.pinAccountId}")
            tag("saved_token_${signature.pinAccountId}").performScrollTo()
            drawAll()
            capture("token-management", tag("usb_tokens").fetchSemanticsNode())
            clickTag("saved_token_remove_${signature.pinAccountId}")
            awaitTag("saved_card_confirm_remove")
            drawAll()
            capture("token-remove-confirmation", tag("saved_card_confirm_remove").fetchSemanticsNode())
            clickText(string(R.string.action_cancel))
            assertTrue(signer.signed.isEmpty())
        }
    }

    private fun capture(name: String, target: SemanticsNode) {
        val path = System.getenv("MSIGN_UI_AUDIT_DIR") ?: return
        val directory = File(path).apply { mkdirs() }
        val root = compose.onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes().first { it.root === target.root }
        fun nodes(rootNode: SemanticsNode): JSONArray {
            val rows = JSONArray()
            fun visit(node: SemanticsNode) {
                val bounds = node.boundsInRoot
                val config = node.config
                rows.put(JSONObject().put("id", node.id)
                    .put("tag", config.getOrNull(SemanticsProperties.TestTag))
                    .put("text", JSONArray(config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }))
                    .put("description", JSONArray(config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()))
                    .put("role", config.getOrNull(SemanticsProperties.Role)?.toString())
                    .put("toggle", config.getOrNull(SemanticsProperties.ToggleableState)?.toString())
                    .put("click", SemanticsActions.OnClick in config)
                    .put("bounds", JSONArray(listOf(bounds.left, bounds.top, bounds.right, bounds.bottom))))
                node.children.forEach(::visit)
            }
            visit(rootNode)
            return rows
        }
        val mergedRoot = compose.onAllNodes(isRoot()).fetchSemanticsNodes().first { it.root === target.root }
        val metadata = JSONObject().put("scenario", name).put("phase", if (before) "before" else "after")
            .put("fixture", "Robolectric native graphics; fictional certificate; empty PIN; synthetic biometric availability")
            .put("limitations", "No physical token, native keyboard, TalkBack announcement or Android Keystore/biometric prompt was exercised.")
            .put("nodes", nodes(root))
            .put("mergedNodes", nodes(mergedRoot))
        File(directory, "$name.json").writeText(metadata.toString(2))
        compose.runOnIdle {
            val view = (target.root as ViewRootForTest).view.rootView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }
}
