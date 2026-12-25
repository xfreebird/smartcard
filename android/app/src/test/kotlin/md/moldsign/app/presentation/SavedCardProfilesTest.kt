package md.moldsign.app.presentation

import android.app.Activity
import android.content.Context
import android.util.Base64
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import md.moldsign.app.MoldSignApp
import md.moldsign.app.application.AppContainer
import md.moldsign.app.nfc.FakeIsoDep
import md.moldsign.app.nfc.FakeNfcRadio
import md.moldsign.app.nfc.FakeTag
import md.moldsign.app.nfc.NfcSigningController
import md.moldsign.app.pin.SavedCardIdentities
import md.moldsign.app.pin.identityStore
import md.moldsign.app.pin.pinStore
import md.moldsign.app.testing.FakeDocumentAccess
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.app.testing.awaitReadyCard
import md.moldsign.app.testing.mainViewModel
import md.moldsign.app.testing.resetStaticAndroidState
import md.moldsign.app.ui.components.UsbTokenBrand
import md.moldsign.core.CardError
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ChainCerts
import md.moldsign.core.ConsentRequest
import md.moldsign.core.IdentityDocument
import md.moldsign.core.ReaderSlot
import md.moldsign.core.SigningService
import md.moldsign.core.TestEidCard
import md.moldsign.core.TravelDocumentException
import md.moldsign.core.TravelDocumentFailure
import org.junit.After
import org.junit.Before
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class SavedCardProfilesTest {
    private val app = ApplicationProvider.getApplicationContext<MoldSignApp>()
    private val first = CertificateSummary.parse(ChainCerts.chain.first())
    private val second = CertificateSummary.parse(ChainCerts.chain.last())
    private val signing = FakeSigningService(first)
    private val documents = FakeDocumentAccess()
    private val radio = FakeNfcRadio()
    private lateinit var container: AppContainer
    private val models = ViewModelStore()
    private lateinit var vm: MainViewModel

    private val readers = FakeReaderGateway()

    @Before fun resetStores() {
        app.getSharedPreferences("saved_card_identities", Context.MODE_PRIVATE).edit().clear().apply()
        runBlocking {
            app.pinStore.edit { it.clear() }
            app.identityStore.edit { it.clear() }
        }
    }

    private fun start() {
        resetStaticAndroidState()
        FakeMediaStore.install()
        val readerSigning = object : SigningService by signing {
            override fun certificate(reader: String?) = if (reader == "usb-2") second else first
            override fun certificates(reader: String?) = listOf(certificate(reader))
        }
        container = AppContainer(app, signingFactory = { readerSigning }, readerFactory = { _, _ -> readers },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 1_000) })
        container.start()
        awaitReadyCard(container)
        vm = models.mainViewModel(app, documents, container)
    }

    @After fun stop() {
        models.clear()
        if (::container.isInitialized) container.stop()
    }

    @Test fun upgradeKeepsExistingCredentialsAndSharesDefaultAcrossSigningAndBrowser() {
        val old = app.getSharedPreferences("saved_card_identities", Context.MODE_PRIVATE)
        old.edit().putString(first.sha1Hex, Base64.encodeToString(first.der!!, Base64.NO_WRAP)).apply()
        val oldPin = stringPreferencesKey("pin_v2_${first.sha1Hex}")
        runBlocking { app.pinStore.edit { it[oldPin] = "unchanged" } }
        start()
        assertEquals(first.sha1Hex, vm.defaultCardId.value)
        assertEquals(first.sha1Hex, vm.nfcIdentity.value?.sha1Hex)
        assertEquals(first.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
        container.savedCardIdentities.save(second)
        assertEquals(first.sha1Hex, vm.defaultCardId.value)
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        assertFalse(vm.browserNfc.enabled.value)
        vm.selectBrowserCard(second)
        assertTrue(vm.browserNfc.enabled.value)
        assertEquals(MainViewModel.SigningMethod.NFC, vm.signingMethod.value)
        assertEquals(second.sha1Hex, vm.nfcIdentity.value?.sha1Hex)
        assertEquals(second.sha1Hex, SavedCardIdentities(app).defaultCardId.value)
        assertEquals("unchanged", runBlocking { app.pinStore.data.first()[oldPin] })
    }

    @Test fun matchingCardRepairsUnreadableMetadataWithoutReplacingTheExistingPin() {
        val id = first.sha1Hex
        app.getSharedPreferences("saved_card_identities", Context.MODE_PRIVATE).edit()
            .putString(id, "damaged").putBoolean("default_card", true).apply()
        val account = stringPreferencesKey("pin_v2_$id")
        runBlocking { app.pinStore.edit { it[account] = "preserved" } }
        start()
        awaitMain { vm.defaultCardId.value == id }
        assertArrayEquals(first.der, SavedCardIdentities(app).read().single().der)
        assertEquals("preserved", runBlocking { app.pinStore.data.first()[account] })
        assertFalse(container.savedCardIdentities.save(first.copy(der = second.der)))
    }

    @Test fun upgradeWithSeveralCardsRequiresAnExplicitChoiceAndRejectsAReplacement() {
        val old = app.getSharedPreferences("saved_card_identities", Context.MODE_PRIVATE)
        old.edit().apply {
            for (card in listOf(first, second)) putString(card.sha1Hex, Base64.encodeToString(card.der!!, Base64.NO_WRAP))
        }.apply()
        start()
        assertEquals(2, vm.knownCards.value.size)
        assertNull(vm.defaultCardId.value)
        assertNull(vm.nfcIdentity.value)
        vm.selectNfcCard(first.copy(der = second.der))
        assertNull(vm.defaultCardId.value)
        vm.selectNfcCard(second)
        assertEquals(second.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
        vm.selectNfcCard(null)
        assertNull(vm.browserNfc.certificate.value)
        assertEquals(second.sha1Hex, vm.defaultCardId.value)
    }

    @Test fun homeReaderSelectionWaitsForExactCardAndNeverChangesTheDefault() {
        start()
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        container.savedCardIdentities.save(first)
        container.savedCardIdentities.save(second)
        awaitMain { vm.signCards.value.pages.size == 2 && vm.browserNfc.certificate.value?.sha1Hex == first.sha1Hex }
        val saved = vm.signCards.value.pages.single { it.reader == null }
        assertEquals(second.sha1Hex, saved.certificate?.sha1Hex)
        assertTrue(vm.savedPinIds.value.isEmpty())
        assertTrue(vm.savedDetailIds.value.isEmpty())
        vm.selectSigningCard(saved)
        awaitMain { vm.signCards.value.waitingForCard }
        val original = container.wallet.value.selectedCard!!
        assertFalse(vm.isCurrentPinChangeCard(original))
        vm.addForSigning(listOf(documents.add("queued.pdf", "%PDF-1.7\n%%EOF\n".toByteArray())))
        awaitMain { vm.signItems.value.size == 1 && !vm.working.value }
        vm.sign()
        assertFalse(vm.working.value)
        assertTrue(signing.signed.isEmpty())
        assertNull(container.consentBroker.pending.value)

        readers.readers.value += ReaderSlot("usb-2", "Second", ReaderSlot.State.Card, 2)
        awaitMain { vm.signCards.value.selected.reader?.readerId == "usb-2" && vm.signCards.value.canSign }
        assertEquals(2, vm.signCards.value.pages.size)
        assertTrue(vm.isCurrentPinChangeCard(vm.signCards.value.selected.reader!!))
        readers.readers.value = readers.readers.value.take(1)
        awaitMain { vm.signCards.value.waitingForCard }
        assertEquals(second.sha1Hex, vm.signCards.value.selected.certificate?.sha1Hex)
        assertFalse(vm.signCards.value.canSign)
        assertEquals(first.sha1Hex, vm.defaultCardId.value)
        assertEquals(first.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
        vm.forgetCard(second.sha1Hex)
        awaitMain { vm.signCards.value.pages.size == 1 && vm.signCards.value.selected.reader == original }
    }

    @Test fun homeNfcChoiceIsTemporaryAndTheOtherCardPageClearsTheBinding() {
        start()
        container.savedCardIdentities.save(first)
        container.savedCardIdentities.save(second)
        vm.selectSigningMethod(MainViewModel.SigningMethod.NFC)
        awaitMain { vm.signCards.value.pages.size == 3 && vm.signCards.value.selected.certificate?.sha1Hex == first.sha1Hex }
        val pages = vm.signCards.value.pages
        assertTrue(pages.all { it.reader == null })
        vm.selectSigningCard(pages.single { it.saved?.sha1Hex == second.sha1Hex })
        awaitMain { vm.signCards.value.selected.certificate?.sha1Hex == second.sha1Hex }
        assertEquals(first.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
        vm.selectSigningCard(pages.single { it.saved == null })
        awaitMain { vm.signCards.value.selected.certificate == null }
        assertNull(vm.nfcPhase.value)
        assertNull(container.consentBroker.pending.value)
        assertEquals(first.sha1Hex, vm.defaultCardId.value)
        assertEquals(first.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
    }

    @Test fun tokenChoicesAreAvailableToTheBrowserBeforeLocalSelectionAndResetOnReread() =
        checkTokenChoices(UsbTokenBrand.EPASS2003)

    @Test fun safeNetBrowserAndLocalChoicesKeepTheirPinRoleAndStayOutOfSavedCards() =
        checkTokenChoices(UsbTokenBrand.SAFENET)

    private fun checkTokenChoices(brand: UsbTokenBrand) {
        resetStaticAndroidState()
        val choices = List(2) { index ->
            CertificateSummary.parse(TestEidCard("Synthetic renewal").certificate).copy(
                isEPass2003 = brand == UsbTokenBrand.EPASS2003,
                isIDPrime = brand == UsbTokenBrand.SAFENET,
                usesSignaturePin = brand == UsbTokenBrand.SAFENET && index == 1,
            )
        }
        val labels = choices.map { it.tokenDescription() }
        assertEquals(2, labels.distinct().size)
        for ((index, choice) in choices.withIndex()) {
            val prompt = ConsentRequest(null, listOf("sample.pdf"), "PAdES-T", choice).toPinPromptContent()
            assertTrue(prompt.holder.contains(labels[index]))
            assertEquals(brand, prompt.tokenBrand)
            assertEquals(choice.usesSignaturePin, prompt.usesSignaturePin)
        }
        val readerSigning = object : SigningService by signing {
            override fun certificates(reader: String?) = choices
            override fun certificate(reader: String?) = error("Token has multiple credentials")
        }
        container = AppContainer(app, signingFactory = { readerSigning }, readerFactory = { _, _ -> readers },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 1_000) })
        container.start()
        vm = models.mainViewModel(app, documents, container)
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        awaitMain { container.wallet.value.selectedCard?.needsCertificateChoice == true }
        val card = requireNotNull(container.wallet.value.selectedCard)
        assertTrue(container.wallet.value.readyCards.isEmpty())
        assertEquals(choices.map { it.sha1Hex }, container.bridgeCards().map { it.certificate.sha1Hex })
        vm.selectSigningCertificate(card, choices.first())
        awaitMain { vm.signCards.value.selected.certificate?.sha1Hex == choices.first().sha1Hex }
        assertNull(container.wallet.value.selectedCard?.certificate)
        assertFalse(vm.isCurrentPinChangeCard(requireNotNull(vm.signCards.value.selected.reader)))
        vm.selectCertificate(card, choices.last())
        awaitMain { container.wallet.value.selectedCard?.certificate?.sha1Hex == choices.last().sha1Hex }
        assertEquals(choices.first().sha1Hex, vm.signCards.value.selected.certificate?.sha1Hex)
        assertEquals(2, container.bridgeCards().size)
        assertEquals(choices.map { it.usesSignaturePin }, container.bridgeCards().map { it.certificate.usesSignaturePin })
        assertFalse(container.savedCardIdentities.save(choices.last()))
        vm.useReaderCardForNfc(choices.last().sha1Hex)
        assertNull(vm.nfcIdentity.value)
        assertTrue(vm.knownCards.value.isEmpty())
        assertNull(vm.defaultCardId.value)
        vm.rereadCards()
        awaitMain { container.wallet.value.selectedCard?.needsCertificateChoice == true }
        assertNull(container.wallet.value.selectedCard?.certificate)
        awaitMain { vm.signCards.value.selected.reader?.needsCertificateChoice == true }
        vm.selectSigningCertificate(card, choices.first())
        assertNull(vm.signCards.value.selected.certificate)
    }

    @Test fun readerAndBrowserFollowAnExactDefaultWhenMultipleCardsArePresent() {
        start()
        container.savedCardIdentities.save(first)
        container.savedCardIdentities.save(second)
        vm.selectBrowserCard(second)
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        readers.readers.value += ReaderSlot("usb-2", "Reader 2", ReaderSlot.State.Card, 1)
        awaitMain { container.wallet.value.selectedCard?.readerId == "usb-2" }
        assertEquals(second.sha1Hex, container.bridgeCards().first().certificate.sha1Hex)
        vm.selectCard("usb-1")
        assertEquals(first.sha1Hex, vm.defaultCardId.value)
        assertEquals(first.sha1Hex, vm.browserNfc.certificate.value?.sha1Hex)
        vm.selectSigningMethod(MainViewModel.SigningMethod.NFC)
        assertEquals(first.sha1Hex, vm.nfcIdentity.value?.sha1Hex)
        assertEquals(first.sha1Hex, container.bridgeCards().single().certificate.sha1Hex)
    }

    @Test fun forgettingSelectedReaderPromotesRemainingCardForSigningAndBrowser() {
        start()
        container.savedCardIdentities.save(first)
        container.savedCardIdentities.save(second)
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        readers.readers.value += ReaderSlot("usb-2", "Reader 2", ReaderSlot.State.Card, 1)
        awaitMain { container.wallet.value.readyCards.size == 2 }
        vm.selectCard("usb-1")
        vm.forgetCard(first.sha1Hex)
        awaitMain { !vm.working.value && container.wallet.value.selectedCard?.readerId == "usb-2" }
        assertEquals(second.sha1Hex, vm.defaultCardId.value)
        assertEquals(second.sha1Hex, vm.nfcIdentity.value?.sha1Hex)
        assertEquals(second.sha1Hex, container.bridgeCards().first().certificate.sha1Hex)
        assertEquals(listOf(second.sha1Hex), vm.knownCards.value.map { it.sha1Hex })
    }

    @Test fun pinOnlyLegacyRecordIsAssociatedOnceAndForgettingDoesNotRelearnAnInsertedCard() {
        val id = first.sha1Hex
        val other = second.sha1Hex
        runBlocking {
            app.pinStore.edit {
                it[stringPreferencesKey("pin_v2_$id")] = "old"
                it[stringPreferencesKey("pin_$id")] = "legacy"
                it[stringPreferencesKey("pin_v2_$other")] = "second"
            }
            app.identityStore.edit {
                it[stringPreferencesKey(id)] = "first"
                it[stringPreferencesKey(other)] = "second"
            }
        }
        start()
        awaitMain { vm.defaultCardId.value == id && vm.savedDetailIds.value.size == 2 }
        container.savedCardIdentities.save(second)
        vm.forgetCard(id)
        awaitMain { !vm.working.value && vm.defaultCardId.value == other &&
            vm.savedPinIds.value == setOf(other) && vm.savedDetailIds.value == setOf(other) }
        assertEquals(listOf(other), SavedCardIdentities(app).read().map { it.sha1Hex })
        assertNull(runBlocking { app.pinStore.data.first()[stringPreferencesKey("pin_$id")] })
        assertEquals(other, vm.nfcIdentity.value?.sha1Hex)
        assertEquals(other, vm.browserNfc.certificate.value?.sha1Hex)
        assertNotNull(container.wallet.value.selectedCard)
    }

    @Test fun signingRegistersOnlyTheCertificateAndWrongPinKeepsTheProfileAndSignedDocuments() {
        start()
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        fun queue(name: String) {
            vm.addForSigning(listOf(documents.add(name, "%PDF-1.7\n%%EOF\n".toByteArray())))
            awaitMain { vm.signItems.value.size == 1 && !vm.working.value }
        }
        queue("a.pdf")
        vm.sign()
        awaitMain { !vm.working.value && !container.status.value.busy }
        assertEquals("Signed document result, ${vm.message.value} ${vm.signItems.value.firstOrNull()?.error}", 1, vm.signedResults.value.size)
        assertEquals(first.sha1Hex, vm.defaultCardId.value)
        assertTrue(vm.savedDetailIds.value.isEmpty())
        assertTrue(vm.savedPinIds.value.isEmpty())
        awaitMain { vm.signedCardForDetails.value == first.sha1Hex }
        queue("b.pdf")
        awaitMain { vm.signedCardForDetails.value == null }
        signing.failure = CardError.WrongPin(2)
        vm.sign()
        awaitMain { !vm.working.value && !container.busy.value }
        assertEquals(first.sha1Hex, vm.defaultCardId.value)
        assertNull(vm.signedCardForDetails.value)
        awaitMain { vm.savedDocuments.value.isNotEmpty() }
        val before = vm.savedDocuments.value
        vm.forgetCard(first.sha1Hex)
        awaitMain { !vm.working.value && vm.knownCards.value.isEmpty() }
        assertEquals(before, vm.savedDocuments.value)
    }

    @Test fun postSignDetailsFollowTheExactSignerAndDisappearAfterSavingOrClosing() {
        start()
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        vm.addForSigning(listOf(documents.add("one.pdf", "%PDF-1.7\n%%EOF\n".toByteArray())))
        awaitMain { vm.signItems.value.size == 1 && !vm.working.value }
        vm.sign()
        awaitMain { !vm.working.value && !container.status.value.busy && vm.signedCardForDetails.value == first.sha1Hex }
        assertTrue(vm.unlockedDetails.value.isEmpty())
        assertNull(vm.detailNfcPhase.value)

        // Switching methods must never offer to attach the wrong card's photo.
        container.savedCardIdentities.save(second)
        vm.selectBrowserCard(second)
        awaitMain { vm.signedCardForDetails.value == null }
        vm.selectNfcCard(first)
        awaitMain { vm.signedCardForDetails.value == first.sha1Hex }

        val key = stringPreferencesKey(first.sha1Hex)
        runBlocking { app.identityStore.edit { it[key] = "saved" } }
        awaitMain { vm.signedCardForDetails.value == null }
        assertTrue(vm.unlockedDetails.value.isEmpty())
        runBlocking { app.identityStore.edit { it.remove(key) } }
        awaitMain { vm.signedCardForDetails.value == first.sha1Hex }

        vm.clearSignedResults()
        awaitMain { vm.signedCardForDetails.value == null }
    }

    @Test fun nfcRefusesConflictingHolderBeforeOpeningTheReader() {
        start()
        val eid = TestEidCard(subjectSerial = "0000000000001")
        val known = CertificateSummary.parse(eid.certificate)
        assertTrue(container.savedCardIdentities.save(known))
        awaitMain { vm.knownCards.value.any { it.sha1Hex == known.sha1Hex } }
        val failure = assertThrows(TravelDocumentException::class.java) {
            runBlocking {
                vm.readCardDetails(MainViewModel.SigningMethod.NFC, "AA1111111", "990301", "330901",
                    expectedId = known.sha1Hex, expectedHolderId = "0000000000002")
            }
        }
        assertEquals(TravelDocumentFailure.WRONG_CARD, failure.reason)
        assertFalse("enable" in radio.calls)
        assertFalse(container.busy.value)
    }

    @Test fun nfcCertificateStepUsesOnlyTheDetailsProgressAndNeverSendsAPin() {
        start()
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        val eid = TestEidCard(subjectSerial = "0000000000001")
        val document = IdentityDocument("AA1111111", "TEST", "ANA", "MDA", "MDA", "F", "990301", "330901",
            byteArrayOf(1), personalNumber = "0000000000001")
        val transport = eid.transport()
        radio.cardOnEnable = FakeTag("eid", FakeIsoDep { transport.transmit(it) })
        container.nfc.resumed(activity)
        val reader = CardPreviewReader(container)
        val preview = reader.nfc(null) {
            assertNull(vm.nfcPhase.value)
            assertEquals(NfcSigningController.Phase.Reading, vm.detailNfcPhase.value)
            document
        }
        assertArrayEquals(eid.certificate, preview.certificate.der)
        assertNull(vm.detailNfcPhase.value)
        assertTrue(vm.knownCards.value.isEmpty())
        assertEquals(0, eid.pinAttempts)
        val error = assertThrows(TravelDocumentException::class.java) {
            reader.usb("AA1111111", "990301", "330901", preview.certificate)
        }
        assertEquals(TravelDocumentFailure.WRONG_CARD, error.reason)
    }
}
