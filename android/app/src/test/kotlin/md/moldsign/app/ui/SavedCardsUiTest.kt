package md.moldsign.app.ui

import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.performTextReplacement
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import kotlinx.coroutines.runBlocking
import md.moldsign.app.MainActivity
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.nfc.FakeNfcRadio
import md.moldsign.app.nfc.NfcSigningController
import md.moldsign.app.pin.identityStore
import md.moldsign.app.pin.pinStore
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.SavedTokenIdentities
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ChainCerts
import md.moldsign.core.ReaderSlot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.robolectric.annotation.Config

/** Real settings and card dialogs backed by isolated preferences, simulated readers and a fake radio. */
class SavedCardsUiTest : AppUiTest() {
    private val first = CertificateSummary.parse(ChainCerts.chain.first())
    private val second = CertificateSummary.parse(ChainCerts.chain.last())
    private val readers = FakeReaderGateway(emptyList())
    private val radio = FakeNfcRadio()
    private val signing = FakeSigningService(first)

    @Before fun prepare() {
        app.getSharedPreferences("saved_card_identities", Context.MODE_PRIVATE).edit().clear().apply()
        runBlocking {
            app.identityStore.edit { it.clear() }
            app.pinStore.edit { it.clear() }
        }
        FakeMediaStore.install()
        installContainer(AppContainer(app, signingFactory = { signing }, readerFactory = { _, _ -> readers },
            nfcFactory = { NfcSigningController(radio, it) }))
    }

    private fun cards(vararg profiles: CertificateSummary): ActivityScenario<MainActivity> {
        profiles.forEach { assertTrue(app.container.savedCardIdentities.save(it)) }
        return launch(capture = false).also {
            navigate("settings")
            clickTag("card.savedPins")
            awaitTag("saved_cards")
        }
    }

    private fun model(scenario: ActivityScenario<MainActivity>): MainViewModel {
        lateinit var model: MainViewModel
        scenario.onActivity { model = ViewModelProvider(it)[MainViewModel::class.java] }
        return model
    }

    // A similarly named choice may also be present on the page underneath the sheet.
    private fun dialogAction(id: Int) {
        click(compose.onNode(hasText(string(id)) and hasClickAction() and hasAnyAncestor(isDialog())))
    }

    private fun enterFields(birth: String = "01031999") {
        clickTag("identity.manual")
        awaitTag("identity.input.1")
        tag("identity.input.1").performTextReplacement("aa-1111111")
        tag("identity.input.2").performTextReplacement(birth)
        tag("identity.input.3").performTextReplacement("01092033")
        settle()
    }

    @Test @Config(qualifiers = "ro-rRO-w411dp-h891dp")
    fun manualEntryValidatesBeforeReadingAndChangingTransportKeepsDraftAndSigningPreference() {
        cards().use { scenario ->
            val vm = model(scenario)
            awaitText(string(R.string.eidui_card_saved_empty))
            clickText(string(R.string.eidui_add))
            awaitTag("identity.manual")
            awaitText(string(R.string.eidui_read_hint))
            enterFields(birth = "31021999")
            tag("identity.input.1").assertTextContains("AA1111111")
            tag("identity.input.3").assertTextContains("01 09 2033")
            clickTag("identity.read")
            awaitText(string(R.string.eidui_invalid))
            assertNull(app.container.nfc.detailPhase.value)
            tag("identity.input.2").performTextReplacement("01031999")
            settle()
            assertFalse(shows(string(R.string.eidui_invalid)))
            dialogAction(R.string.eidui_reader)
            awaitText(string(R.string.eidui_no_reader))
            tag("identity.read").assertIsNotEnabled()
            tag("identity.input.2").assertTextContains("01 03 1999")
            readers.readers.value = listOf(ReaderSlot("reader", "USB", ReaderSlot.State.PermissionRequired, 1))
            awaitText(string(R.string.usb_permission_title))
            dialogAction(R.string.usb_permission_title)
            assertEquals(listOf("reader"), readers.permissionRequests)
            dialogAction(R.string.eidui_entry_change)
            awaitText(string(R.string.eidui_usb_hint))
            clickTag("identity.manual")
            tag("identity.input.1").assertTextContains("AA1111111")
            dialogAction(R.string.sign_nfc)
            tag("identity.read").assertIsEnabled()
            assertEquals(MainViewModel.SigningMethod.NFC, vm.signingMethod.value)
            assertTrue(vm.browserNfc.enabled.value)
            assertFalse("enable" in radio.calls)
            assertTrue(vm.knownCards.value.isEmpty())
            assertNull(app.container.consentBroker.pending.value)
        }
    }

    @Test fun cancellingContactlessReadDismissesItsSingleSpinnerWithoutStartingSigningOrSaving() {
        cards().use { scenario ->
            val vm = model(scenario)
            clickText(string(R.string.eidui_add))
            enterFields()
            compose.mainClock.autoAdvance = false
            clickTag("identity.read")
            until("the PIN-free NFC prompt") {
                radio.onTag != null && shows(string(R.string.eidui_hold))
            }
            val spinner = SemanticsMatcher.expectValue(
                SemanticsProperties.ProgressBarRangeInfo, ProgressBarRangeInfo.Indeterminate)
            compose.onAllNodes(spinner and hasAnyAncestor(isDialog())).assertCountEquals(1)
            assertNull(vm.nfcPhase.value)
            assertNull(app.container.consentBroker.pending.value)
            dialogAction(R.string.action_cancel)
            until("NFC cancelled") { vm.detailNfcPhase.value == null && !showsTag("identity.read") }
            assertEquals(1, radio.calls.count { it == "enable" })
            assertTrue(vm.knownCards.value.isEmpty())
            assertTrue(vm.savedDetailIds.value.isEmpty())
            assertTrue(signing.signed.isEmpty())
        }
    }

    @Test fun leavingForPhotoPickerPreservesDraftButScreenLockDismissesAndDiscardsIt() {
        cards().use { scenario ->
            clickText(string(R.string.eidui_add))
            enterFields()
            scenario.moveToState(Lifecycle.State.STARTED)
            scenario.moveToState(Lifecycle.State.RESUMED)
            awaitTag("identity.input.1")
            tag("identity.input.1").assertTextContains("AA1111111")
            app.sendBroadcast(Intent(Intent.ACTION_SCREEN_OFF))
            until("card draft dismissed on lock") { !showsTag("identity.input.1") }
            clickText(string(R.string.eidui_add))
            clickTag("identity.manual")
            tag("identity.input.1").assertTextContains("")
            tag("identity.input.2").assertTextContains("")
            tag("identity.input.3").assertTextContains("")
            assertNull(app.container.nfc.detailPhase.value)
        }
    }

    @Test @Config(qualifiers = "ro-rRO-w360dp-h720dp")
    fun removeCardStaysInPlaceWhenCertificateExpandsAndStillAsksForConfirmation() {
        cards(first).use { scenario ->
            clickTag("saved_card_${first.sha1Hex}")
            awaitTag("saved_card_remove")
            fun footer() = tag("saved_card_remove").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            val initial = footer()
            dialogAction(R.string.eidui_certificate_heading)
            awaitText(first.sha1Hex)
            assertEquals(initial, footer())
            clickTag("saved_card_remove")
            awaitTag("saved_card_confirm_remove")
            clickText(string(R.string.action_cancel))
            assertEquals(listOf(first.sha1Hex), model(scenario).knownCards.value.map { it.sha1Hex })
        }
    }

    @Test fun changingDefaultUpdatesBrowserAndAddingDetailsRejectsAnotherCardInTheReader() {
        readers.readers.value = listOf(ReaderSlot("usb", "USB", ReaderSlot.State.Card, 1))
        cards(first, second).use { scenario ->
            val vm = model(scenario)
            until("the first reader card") { vm.status.value.wallet.selectedCard?.certificate?.sha1Hex == first.sha1Hex }
            clickTag("saved_card_${second.sha1Hex}")
            dialogAction(R.string.eidui_make_default)
            awaitText(string(R.string.eidui_default_card))
            assertEquals(second.sha1Hex, vm.defaultCardId.value)
            assertEquals(second.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
            dialogAction(R.string.eidui_certificate_heading)
            awaitText(second.sha1Hex)
            clickDescription(string(R.string.eidui_copy_value, string(R.string.card_fingerprint)))
            assertEquals(second.sha1Hex, requireNotNull(app.getSystemService(ClipboardManager::class.java)).primaryClip?.getItemAt(0)?.text)
            dialogAction(R.string.eidui_signed_card_add)
            dialogAction(R.string.eidui_reader)
            enterFields()
            tag("identity.read").assertIsEnabled()
            clickTag("identity.read")
            awaitText(string(R.string.eidui_mismatch))
            assertFalse(showsTag("identity.save"))
            assertTrue(vm.savedDetailIds.value.isEmpty())
            assertEquals(second.sha1Hex, vm.defaultCardId.value)
            assertNull(app.container.consentBroker.pending.value)
        }
    }

    @Test fun inaccessibleCopyCanBeRemovedWithoutRemovingPinOrCertificate() {
        val id = first.sha1Hex
        runBlocking {
            app.pinStore.edit { it[stringPreferencesKey("pin_v2_$id")] = "opaque" }
            // Incomplete data must fail before prompting for a key.
            app.identityStore.edit { it[stringPreferencesKey(id)] = "AA==" }
        }
        cards(first).use { scenario ->
            val vm = model(scenario)
            until("the stored account indicators") { id in vm.savedPinIds.value && id in vm.savedDetailIds.value }
            settle()
            clickTag("saved_card_$id")
            awaitText(string(R.string.eidui_preview_failed))
            assertFalse(shows(string(R.string.eidui_export)))
            dialogAction(R.string.eidui_preview_delete)
            awaitTag("saved_card_confirm_remove")
            clickText(string(R.string.action_cancel))
            assertTrue(id in vm.savedDetailIds.value)
            dialogAction(R.string.eidui_preview_delete)
            clickTag("saved_card_confirm_remove")
            until("an empty photo slot") { id !in vm.savedDetailIds.value && shows(string(R.string.eidui_signed_card_add)) }
            assertTrue(id in vm.savedPinIds.value)
            dialogAction(R.string.eidui_pin_remove)
            awaitText(string(R.string.eidui_pin_remove_hint))
            clickTag("saved_card_confirm_remove")
            until("an empty PIN slot") { id !in vm.savedPinIds.value && shows(string(R.string.eidui_pin_set)) }
            assertEquals(id, vm.defaultCardId.value)
            assertEquals(listOf(id), vm.knownCards.value.map { it.sha1Hex })
        }
    }

    @Test fun disconnectedTokenPinsKeepTheirRolesAndCanBeRemovedWithoutChangingNfcCards() {
        val user = first.copy(isIDPrime = true)
        val signature = user.copy(usesSignaturePin = true)
        val metadata = SavedTokenIdentities(app)
        listOf(user, signature).forEach(metadata::save)
        runBlocking { app.pinStore.edit { records ->
            for (token in listOf(user, signature)) records[stringPreferencesKey("pin_v2_${token.pinAccountId}")] = "opaque"
        } }
        // Recreate the isolated composition exactly as a cold launch reads the saved public metadata.
        installContainer(AppContainer(app, signingFactory = { signing }, readerFactory = { _, _ -> readers },
            nfcFactory = { NfcSigningController(radio, it) }))
        cards(second).use { scenario ->
            val vm = model(scenario)
            val userId = requireNotNull(user.pinAccountId)
            val signatureId = requireNotNull(signature.pinAccountId)
            assertFalse(showsTag("saved_token_$userId"))
            clickTag("saved_cards_back")
            clickTag("settings.usbTokens")
            awaitTag("saved_token_$userId")
            awaitTag("saved_token_$signatureId")
            assertTrue(shows(string(R.string.token_saved_user_pin)))
            assertTrue(shows(string(R.string.token_saved_signature_pin)))
            assertEquals(listOf(second.sha1Hex), vm.knownCards.value.map { it.sha1Hex })
            tag("saved_token_remove_$signatureId").assertContentDescriptionEquals(listOf(
                string(R.string.pin_stored_delete), "SafeNet eToken · ${signature.signingHolder}",
                string(R.string.token_saved_signature_pin), signatureId.takeLast(8)).joinToString(" · "))
            clickTag("saved_token_remove_$signatureId")
            awaitText(string(R.string.token_saved_pin_remove_hint))
            clickTag("saved_card_confirm_remove")
            until("only the selected token PIN has been removed") {
                signatureId !in vm.savedPinIds.value && !showsTag("saved_token_$signatureId")
            }
            assertTrue(userId in vm.savedPinIds.value)
            assertTrue(showsTag("saved_token_$userId"))
            assertEquals(listOf(userId), vm.savedTokenCards.value.map { it.pinAccountId })
            assertEquals(second.sha1Hex, vm.defaultCardId.value)
            assertEquals(second.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
        }
    }

    @Test fun usbTokenPageKeepsDisconnectedAndMetadataMissingPinsManageableWithSupportOff() {
        val user = first.copy(isIDPrime = true)
        val signature = user.copy(usesSignaturePin = true)
        val orphan = first.copy(isEPass2003 = true)
        val userId = requireNotNull(user.pinAccountId)
        val signatureId = requireNotNull(signature.pinAccountId)
        val orphanId = requireNotNull(orphan.pinAccountId)
        listOf(user, signature).forEach { SavedTokenIdentities(app).save(it) }
        runBlocking { app.pinStore.edit { records ->
            listOf(userId, signatureId, orphanId).forEach { records[stringPreferencesKey("pin_v2_$it")] = "opaque" }
        } }
        installContainer(AppContainer(app, signingFactory = { signing }, readerFactory = { _, _ -> readers },
            nfcFactory = { NfcSigningController(radio, it) }))
        app.container.nativeTokensEnabled = true
        cards(second).use { scenario ->
            val vm = model(scenario)
            clickTag("saved_cards_back")
            assertFalse(showsTag("settings.nativeTokens"))
            clickTag("settings.usbTokens")
            awaitTag("usb_tokens")
            tag("settings.nativeTokens").assertIsOn()
            clickTag("settings.nativeTokens")
            tag("settings.nativeTokens").assertIsOff()
            assertFalse(app.container.nativeTokensEnabled)
            listOf(userId, signatureId, orphanId).forEach { awaitTag("saved_token_$it") }
            assertFalse(showsTag("saved_card_${second.sha1Hex}"))
            assertFalse(showsTag("identity.manual"))
            tag("saved_token_remove_$orphanId").assertContentDescriptionEquals(listOf(
                string(R.string.pin_stored_delete), "ePass2003", string(R.string.token_saved_user_pin),
                orphanId.takeLast(8)).joinToString(" · "))
            clickTag("saved_token_remove_$signatureId")
            awaitText(string(R.string.token_saved_pin_remove_hint))
            clickText(string(R.string.action_cancel))
            assertTrue(signatureId in vm.savedPinIds.value)
            clickTag("saved_token_remove_$signatureId")
            clickTag("saved_card_confirm_remove")
            until("only the selected token role is removed") { signatureId !in vm.savedPinIds.value }
            clickTag("saved_token_remove_$orphanId")
            clickTag("saved_card_confirm_remove")
            until("metadata-missing token record removed") { orphanId !in vm.savedPinIds.value }
            assertTrue(userId in vm.savedPinIds.value)
            assertEquals(second.sha1Hex, vm.defaultCardId.value)
            assertEquals(second.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
            clickTag("usb_tokens_back")
            clickTag("settings.usbTokens")
            tag("settings.nativeTokens").assertIsOff()
            awaitTag("saved_token_$userId")
            assertTrue(signing.signed.isEmpty())
            assertTrue(signing.pinChanges.isEmpty())
        }
    }

    @Test fun usbTokenPageExplainsSuccessfulSigningIsRequiredBeforeSaving() {
        launch(capture = false).use {
            navigate("settings")
            clickTag("settings.usbTokens")
            awaitTag("usb_tokens_empty")
            assertTrue(shows(string(R.string.token_list_empty_title)))
            assertFalse(showsTag("identity.manual"))
            assertNull(app.container.consentBroker.pending.value)
        }
    }

    @Test fun legacyAccountWithoutCertificateIsRemovableAndDoesNotBecomeTheDefault() {
        val id = first.sha1Hex
        runBlocking {
            app.pinStore.edit { it[stringPreferencesKey("pin_v2_$id")] = "opaque" }
            app.identityStore.edit { it[stringPreferencesKey(id)] = "opaque" }
        }
        cards(second).use { scenario ->
            val vm = model(scenario)
            awaitText(id.takeLast(8))
            assertFalse(showsTag("saved_card_$id"))
            clickDescription(string(R.string.eidui_remove))
            awaitText(string(R.string.eidui_remove_hint))
            clickTag("saved_card_confirm_remove")
            until("the orphaned card is gone") {
                id !in vm.savedPinIds.value && id !in vm.savedDetailIds.value && !shows(id.takeLast(8))
            }
            assertEquals(second.sha1Hex, vm.defaultCardId.value)
            assertEquals(second.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
        }
    }
}
