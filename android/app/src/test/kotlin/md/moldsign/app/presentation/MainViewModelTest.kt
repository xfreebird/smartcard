package md.moldsign.app.presentation

import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.flow.first
import md.moldsign.app.pin.pinStore
import md.moldsign.app.pin.pinAccountId
import android.content.Intent
import android.net.Uri
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import md.moldsign.app.AppShortcuts
import md.moldsign.app.MoldSignApp
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.testing.FakeDocumentAccess
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.app.testing.awaitReadyCard
import md.moldsign.app.testing.mainViewModel
import md.moldsign.app.testing.resetStaticAndroidState
import md.moldsign.core.CardError
import md.moldsign.core.ConsentResult
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampPlacement
import md.moldsign.core.PdfStampRect
import md.moldsign.core.ReaderSlot
import md.moldsign.core.SignFormat
import md.moldsign.core.ValidationReport
import md.moldsign.core.Verdict
import md.moldsign.core.WalletCard
import md.moldsign.core.protection.PasswordFileProtection
import md.moldsign.core.protection.ProtectionHeader
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

/** The screen state machine against fake card, reader and document adapters: no USB, NFC or PIN. */
@RunWith(RobolectricTestRunner::class)
class MainViewModelTest {
    private val app = ApplicationProvider.getApplicationContext<MoldSignApp>()
    private val signing = FakeSigningService.withSigningCertificate()
    private val readers = FakeReaderGateway()
    private val documents = FakeDocumentAccess()
    private val models = ViewModelStore()
    private lateinit var container: AppContainer
    private lateinit var vm: MainViewModel

    @Before fun setUp() {
        resetStaticAndroidState()
        // Reader-method tests: no NFC hardware, whatever an earlier test in this JVM enabled.
        org.robolectric.shadows.ShadowNfcAdapter.setNfcHardwareExists(false)
        FakeMediaStore.install()
        container = AppContainer(app, signingFactory = { signing }, readerFactory = { _, _ -> readers })
        container.start()
        awaitReadyCard(container)
        vm = models.mainViewModel(app, documents, container)
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
    }

    @After fun tearDown() {
        models.clear()
        container.stop()
    }

    @Test fun clearingViewModelReleasesScreenReceiverBeforeSlowChildrenFinish() {
        fun receivers() = shadowOf(app).getReceiversForIntent(Intent(Intent.ACTION_SCREEN_OFF)).size
        val registered = receivers()
        val generation = vm.identityLockGeneration.value
        // Keep cancellation pending until after the point where Robolectric could reset the app.
        val finish = CompletableDeferred<Unit>()
        val child = vm.viewModelScope.launch(start = CoroutineStart.UNDISPATCHED) {
            withContext(NonCancellable) { finish.await() }
        }
        try {
            models.clear()
            assertFalse(child.isCompleted)
            assertEquals(registered - 1, receivers())
            assertEquals(generation + 1, vm.identityLockGeneration.value)
        } finally {
            finish.complete(Unit)
            awaitMain { child.isCompleted }
        }
        assertEquals(registered - 1, receivers())
        assertEquals(generation + 1, vm.identityLockGeneration.value)
    }

    /**
     * Nothing runs any more as far as sign() can tell: it checks the derived [AppContainer.status], which follows
     * the busy light on a background dispatcher, so the next signing must wait for that too.
     */
    private fun idle() = !vm.working.value && !container.status.value.busy

    private fun queue(vararg names: String): List<Uri> {
        val uris = names.map { documents.add(it, if (it.endsWith(".pdf")) "%PDF-1.7\n%%EOF\n".toByteArray() else it.toByteArray()) }
        vm.addForSigning(uris)
        awaitMain { vm.signItems.value.size >= names.size }
        return uris
    }

    private fun pdf(pages: Int): ByteArray {
        val kids = (0 until pages).joinToString(" ") { "${3 + it} 0 R" }
        val text = StringBuilder("%PDF-1.7\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
        text.append("2 0 obj\n<< /Type /Pages /Kids [$kids] /Count $pages >>\nendobj\n")
        for (page in 0 until pages) text.append("${3 + page} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>\nendobj\n")
        text.append("trailer\n<< /Root 1 0 R >>\n%%EOF\n")
        return text.toString().toByteArray(Charsets.ISO_8859_1)
    }

    /** Seen on a phone: pages 5–7 for all, and the two-page file's row and editor showed pages it does not have. */
    @Test fun theSameStampForAllShowsOnEachRowThePagesItsDocumentHas() {
        val uris = listOf(documents.add("long.pdf", pdf(24)), documents.add("short.pdf", pdf(2)), documents.add("broken.pdf"))
        vm.addForSigning(uris)
        awaitMain { vm.signItems.value.size == 3 }
        val long = vm.signItems.value.first()
        val chosen = PdfStampPlacement(page = 4).selecting(listOf(4, 5, 6), preferred = 4).boundTo(pdf(24))

        vm.setBatchStamp(long, chosen)
        assertEquals("the document it was placed on has it at once", chosen, vm.signItems.value[0].stamp)
        assertNotNull("and so has every other PDF, for a signature that starts now", vm.signItems.value[1].stamp)
        awaitMain { vm.signItems.value[1].stamp?.page == 1 }
        val short = vm.signItems.value[1].stamp!!
        assertEquals(listOf(1), short.stampedPages(2))
        assertNull(short.documentSHA256)
        assertEquals(chosen, vm.signItems.value[0].stamp)
        assertEquals("a file whose pages cannot be counted keeps the pages chosen", listOf(4, 5, 6), vm.signItems.value[2].stamp!!.stampedPages(24))

        // A row edited while the files were read keeps the edit.
        vm.setBatchStamp(long, chosen)
        val edited = PdfStampPlacement(page = 0)
        vm.setStamp(vm.signItems.value[1], edited)
        awaitMain { true }
        Thread.sleep(200)
        awaitMain { true }
        assertEquals(edited, vm.signItems.value[1].stamp)

        vm.setBatchStamp(long, null)
        assertTrue(vm.signItems.value.all { it.stamp == null })
    }

    /**
     * "Apply to all queued PDFs" with a place of its own on pages 1 and 3: the three-page document is signed with
     * both places, the two-page one with page 1 where it stood, and the signer receives what the rows show.
     */
    @Test fun theSameStampForAllKeepsEachPagesPlaceUpToTheSigner() {
        val topLeft = PdfStampRect(0.05, 0.05, 0.3, 0.1)
        val bottomRight = PdfStampRect(0.65, 0.85, 0.3, 0.1)
        vm.addForSigning(listOf(documents.add("three.pdf", pdf(3)), documents.add("two.pdf", pdf(2)), documents.add("four.pdf", pdf(4))))
        awaitMain { vm.signItems.value.size == 3 }
        val source = vm.signItems.value.first()
        val chosen = PdfStampPlacement(x = 0.25, y = 0.5, width = 0.3, height = 0.1).selecting(listOf(0, 2), preferred = 0)
            .placing(topLeft, 0).placing(bottomRight, 2).boundTo(pdf(3))

        // No file is read until the rows were looked at: a short PDF can be read, and its stamp fitted, before
        // setBatchStamp returns.
        documents.holdingReads {
            vm.setBatchStamp(source, chosen)
            assertEquals(chosen, vm.signItems.value[0].stamp)
            assertEquals("at once, with the places, for a signature that starts now", chosen.pagePlaces, vm.signItems.value[1].stamp?.pagePlaces)
            assertEquals("and the longer one too", chosen.pagePlaces, vm.signItems.value[2].stamp?.pagePlaces)
        }
        awaitMain { vm.signItems.value[1].stamp?.pagePlaces?.isEmpty() == true }
        val short = vm.signItems.value[1].stamp!!
        assertEquals(listOf(0), short.stampedPages(2))
        assertEquals("page 1 where it stood, as the one place", topLeft, short.place)
        assertNull(short.documentSHA256)
        val long = vm.signItems.value[2].stamp!!
        assertEquals(chosen.copy(documentSHA256 = null), long)
        assertEquals(topLeft, long.placeOn(0))
        assertEquals(bottomRight, long.placeOn(2))

        vm.sign()
        awaitMain(30_000) { idle() && vm.signedResults.value.size == 3 }
        assertEquals(listOf("three.pdf", "two.pdf", "four.pdf"), signing.signed)
        assertEquals(listOf<PdfStampPlacement?>(chosen, short, long), signing.stamps)
    }

    @Test fun documentQueueEditing() {
        val (pdf, text) = queue("a.pdf", "b.txt")
        vm.addForSigning(listOf(pdf))
        awaitMain { true }
        assertEquals(2, vm.signItems.value.size)
        assertEquals(listOf(SignFormat.PadesT, SignFormat.XadesT), vm.signItems.value.map { it.format })
        assertTrue(documents.kept.containsAll(listOf(pdf, text)))

        val first = vm.signItems.value.first()
        vm.setFormat(first, SignFormat.XadesC)
        assertEquals(SignFormat.XadesC, vm.signItems.value.first().format)
        vm.setFormat(vm.signItems.value.first(), SignFormat.PadesT)
        val stamp = PdfStampPlacement(page = 1)
        vm.setStamp(vm.signItems.value.first(), stamp)
        assertEquals(1, vm.signItems.value.first().stamp?.page)
        vm.setBatchStamp(vm.signItems.value.first(), stamp.copy(page = 2))
        assertEquals(2, vm.signItems.value.first().stamp?.page)
        vm.remove(vm.signItems.value.last())
        assertEquals(listOf("a.pdf"), vm.signItems.value.map { it.doc.name })
        vm.removeGroup()
        assertTrue(vm.signItems.value.isEmpty())
        vm.addForSigning(emptyList())
    }

    @Test fun sharedFilesOpenTheSigningTab() {
        val shared = documents.add("shared.pdf")
        vm.receiveShared(listOf(shared))
        awaitMain { vm.signItems.value.isNotEmpty() }
        vm.receiveShared(listOf(Uri.parse("test://documents/missing.pdf")))
        awaitMain { vm.message.value != null }
        assertEquals(UiMessage.Text(R.string.share_unreadable), vm.message.value)
        vm.consumeMessage()
        var released = false
        vm.receiveDroppedForSigning(listOf(documents.add("dropped.pdf"))) { released = true }
        awaitMain { vm.signItems.value.size == 2 && released }
    }

    @Test fun readerSigningRecordsEachDocumentAndClearsTheQueue() {
        queue("a.pdf", "b.txt")
        vm.sign()
        awaitMain(30_000) { idle() && vm.signedResults.value.size == 2 }
        assertTrue(vm.signItems.value.isEmpty())
        assertEquals(listOf("a.pdf", "b.txt"), signing.signed)
        assertEquals(2, vm.savedDocuments.value.count { it.signedOutput })
        assertNull("the results list is the one confirmation", vm.message.value)
        vm.clearSignedResults()
        assertTrue(vm.signedResults.value.isEmpty())
    }

    @Test fun failedDocumentKeepsItsErrorAndCanBeRetried() {
        queue("a.pdf")
        signing.failure = CardError.Network("TSA")
        vm.sign()
        awaitMain(30_000) { idle() && vm.signItems.value.single().error != null }
        assertTrue(vm.signItems.value.single().error is CardError.Network)
        assertFalse(vm.activity.value.single().ok)
        signing.failure = null
        vm.retry(vm.signItems.value.single())
        awaitMain(30_000) { idle() && vm.signItems.value.isEmpty() }
        assertEquals(1, vm.signedResults.value.size)
    }

    @Test fun cardErrorsBecomeMessages() {
        queue("a.pdf")
        signing.failure = CardError.CardChanged("A", "B")
        vm.sign()
        awaitMain(30_000) { idle() }
        signing.failure = CardError.Cancelled()
        vm.sign()
        awaitMain(30_000) { idle() }
        signing.failure = IllegalStateException("unexpected")
        vm.sign()
        awaitMain(30_000) { idle() }
        assertEquals(0, vm.signedResults.value.size)
    }

    @Test fun pinConsentIsCollectedOnceForTheBatch() {
        signing.askConsent = true
        queue("a.pdf", "b.pdf")
        vm.sign()
        awaitMain(30_000) { vm.pendingConsent.value != null }
        val prompt = vm.pendingConsent.value!!
        assertEquals(listOf("a.pdf", "b.pdf"), prompt.request.documentNames)
        prompt.answer(ConsentResult.Pin("1234".toCharArray()), rememberPin = true)
        awaitMain(30_000) { idle() && vm.signedResults.value.size == 2 }
        // The remembered PIN waits for a biometric confirmation; forgetting the card discards it.
        assertNotNull(vm.pendingPinSave.value)
        vm.forgetCard(signing.certificate.sha1Hex)
        awaitMain { vm.pendingPinSave.value == null && !vm.working.value }
        assertEquals(UiMessage.Text(R.string.card_forgotten), vm.message.value)
    }

    @Test fun tokenPinFailuresClearOnlyTheBoundSavedCredentialAndNeverStartTheNextDocument() {
        val eid = signing.certificate
        val tokens = listOf(eid.copy(isEPass2003 = true), eid.copy(isIDPrime = true),
            eid.copy(isIDPrime = true, usesSignaturePin = true))
        try {
            for (token in tokens) for (failure in listOf(CardError.WrongPin(2), CardError.PinBlocked(), CardError.TokenPinOutcomeUnknown())) {
                signing.certificate = token
                vm.rereadCards()
                awaitMain { container.wallet.value.selectedCard?.certificate?.pinAccountId == token.pinAccountId }
                val account = requireNotNull(token.pinAccountId)
                runBlocking { app.pinStore.edit {
                    it[stringPreferencesKey("pin_v2_$account")] = "synthetic encrypted record"
                    it[stringPreferencesKey("pin_v2_${eid.sha1Hex}")] = "other account"
                } }
                vm.signItems.value.toList().forEach(vm::remove)
                queue("one.pdf", "two.pdf")
                signing.failure = failure
                vm.sign()
                awaitMain { idle() && vm.signItems.value.firstOrNull()?.error === failure }
                assertTrue(signing.signed.isEmpty())
                assertNull(vm.signItems.value.last().error)
                val records = runBlocking { app.pinStore.data.first() }
                assertNull(records[stringPreferencesKey("pin_v2_$account")])
                assertEquals("other account", records[stringPreferencesKey("pin_v2_${eid.sha1Hex}")])
                assertNull(vm.pendingPinSave.value)
                signing.failure = null
            }
        } finally {
            runBlocking { app.pinStore.edit { it.clear() } }
            signing.certificate = eid
            signing.failure = null
        }
    }

    @Test fun wrongPinForgetsTheIdentity() {
        queue("a.pdf")
        signing.failure = CardError.WrongPin(2)
        vm.sign()
        awaitMain(30_000) { idle() }
        assertTrue(vm.knownCards.value.none { it.sha1Hex == signing.certificate.sha1Hex })
    }

    private fun changePin(current: String, new: String, target: WalletCard = container.wallet.value.selectedCard!!): MainViewModel.PinChangeOutcome {
        val activity = org.robolectric.Robolectric.buildActivity(androidx.fragment.app.FragmentActivity::class.java).setup().get()
        val typed = current.toCharArray() to new.toCharArray()
        val outcome = runBlocking { vm.changeCardPin(activity, target, typed.first, typed.second) }
        assertTrue("both typed PINs are wiped", (typed.first + typed.second).all { it == '\u0000' })
        assertFalse(vm.working.value)
        assertNull(vm.pinChangeStep.value)
        return outcome
    }

    @Test fun anEidFormOpenedBeforeDeleteAllCannotRestoreOrReplaceCredentialsAfterLateEntry() {
        val id = signing.certificate.sha1Hex
        val oldSetForm = vm.pinSaveAuthority()
        val oldChangeForm = vm.pinSaveAuthority()
        val activity = org.robolectric.Robolectric.buildActivity(androidx.fragment.app.FragmentActivity::class.java).setup().get()
        try {
            // Robolectric has no AndroidKeyStore. DeleteAll still clears/revokes before its key deletion attempt.
            runBlocking { runCatching { container.pinVault.deleteAll() } }
            assertFalse(oldSetForm(id))
            assertFalse(oldChangeForm(id))
            val typed = CharArray(6) { '7' }
            assertFalse(runBlocking { vm.setCardPin(activity, id, typed, oldSetForm) })
            assertTrue(typed.all { it == '\u0000' })
            assertTrue(vm.pinSaveAuthority()(id)) // A newly opened form has new authority.

            // A stale Change PIN form must not overwrite or delete a credential saved by a newer form.
            runBlocking { app.pinStore.edit { it[stringPreferencesKey("pin_v2_$id")] = "newer opaque encrypted record" } }
            awaitMain { id in vm.savedPinIds.value }
            val current = "12345678".toCharArray()
            val new = "87651234".toCharArray()
            val outcome = runBlocking { vm.changeCardPin(activity, container.wallet.value.selectedCard!!, current, new, oldChangeForm) }
            assertTrue(outcome is MainViewModel.PinChangeOutcome.Changed)
            assertEquals(md.moldsign.core.SavedPinAction.KEEP, (outcome as MainViewModel.PinChangeOutcome.Changed).saved)
            assertEquals("newer opaque encrypted record", runBlocking { app.pinStore.data.first()[stringPreferencesKey("pin_v2_$id")] })
            assertEquals("The simulated card operation is unchanged", 1, signing.pinChanges.size)
            assertTrue(current.all { it == '\u0000' } && new.all { it == '\u0000' })
        } finally {
            runBlocking { app.pinStore.edit { it.clear() } }
            activity.finish()
        }
    }

    @Test fun pinChangeGoesToTheSelectedReaderCardAndReportsTheCounters() {
        val forgotten = mutableListOf<String>()
        container.forgetBrowserPin = {
            assertTrue(container.busy.value)
            assertTrue(container.bridgeCards().isEmpty())
            forgotten += it
        }
        val outcome = changePin("12345678", "87651234")

        val card = container.wallet.value.selectedCard!!
        assertEquals(listOf(card.readerId to signing.certificate.sha1Hex), signing.pinChanges)
        assertEquals(listOf(signing.certificate.sha1Hex), forgotten)
        assertEquals(card.readerId, container.bridgeCards().single().readerId)
        assertEquals(MainViewModel.PinChangeOutcome.Changed(md.moldsign.core.CardPinStatus(10, 10, 5, 5), md.moldsign.core.SavedPinAction.KEEP), outcome)
        assertTrue(outcome.isFinal)
        assertEquals(2, pinChangeLines(app, outcome).size) // changed, attempts left; no PIN was saved for this card
    }

    @Test fun pinChangeRejectsAStaleSheetAfterRemovalReinsertionOrSelectionOfAnotherReader() {
        val original = container.wallet.value.selectedCard!!
        val first = readers.readers.value.single()
        readers.readers.value = emptyList()
        awaitMain { container.wallet.value.selectedCard == null }
        assertEquals(MainViewModel.PinChangeOutcome.Unavailable, changePin("12345678", "87651234", original))

        readers.readers.value = listOf(first.copy(generation = 2), first.copy(id = "usb-2", generation = 3))
        awaitMain { container.wallet.value.readyCards.size == 2 }
        val reinserted = container.wallet.value.selectedCard!!
        assertEquals(original.certificate, reinserted.certificate)
        assertEquals(MainViewModel.PinChangeOutcome.Unavailable, changePin("12345678", "87651234", original))
        vm.selectCard("usb-2")
        assertEquals(MainViewModel.PinChangeOutcome.Unavailable, changePin("12345678", "87651234", reinserted))
        assertTrue(signing.pinChanges.isEmpty())
    }

    @Test fun pinChangeRequiresAnIdleReaderAndChecksTheMonitorWhileWalletUpdatesAreDeferred() {
        val original = container.wallet.value.selectedCard!!
        container.beginBusy()
        try {
            assertEquals(MainViewModel.PinChangeOutcome.Unavailable, changePin("12345678", "87651234", original))
            assertTrue(container.busy.value)
            readers.readers.value = emptyList()
            assertEquals(original, container.wallet.value.selectedCard)
            assertFalse(vm.isCurrentPinChangeCard(original))
            assertTrue(signing.pinChanges.isEmpty())
        } finally { container.endBusy() }
    }

    @Test fun pinChangeRefusesNfcEvenWhenTheReaderWalletStillContainsTheCard() {
        val original = container.wallet.value.selectedCard!!
        container.showDemo(container.wallet.value) { signing.certificate }
        vm.selectSigningMethod(MainViewModel.SigningMethod.NFC)
        assertEquals(MainViewModel.SigningMethod.NFC, vm.signingMethod.value)
        assertEquals(MainViewModel.PinChangeOutcome.Unavailable, changePin("12345678", "87651234", original))
        assertTrue(signing.pinChanges.isEmpty())
    }

    @Test fun pinChangeRefusesPinsTheCardCannotTakeBeforeAnythingIsSent() {
        for ((current, new) in listOf("12345678" to "1234", "123456" to "87651234", "12345678" to "12345678")) {
            val outcome = changePin(current, new)
            assertTrue(outcome is MainViewModel.PinChangeOutcome.Stopped)
            assertFalse(outcome.isFinal)
            assertEquals(1, pinChangeLines(app, outcome).size)
        }
        assertTrue(signing.pinChanges.isEmpty())
    }

    @Test fun pinChangeSaysHowFarItGotAndNeverRetries() {
        val forgotten = mutableListOf<String>()
        container.forgetBrowserPin = { forgotten += it }
        val two = listOf(md.moldsign.core.CardPinReference.SIGNATURE, md.moldsign.core.CardPinReference.ENCRYPTION)
        signing.pinChangeFailure = md.moldsign.core.PinChangeError.OutcomeUnknown(md.moldsign.core.CardPinReference.MAIN, two)
        val unknown = changePin("12345678", "87651234")
        assertEquals(listOf(signing.certificate.sha1Hex), forgotten)
        assertFalse(unknown.isFinal)
        assertEquals(3, pinChangeLines(app, unknown).size) // interrupted, run it again, the new PIN may already sign

        signing.pinChangeFailure = md.moldsign.core.PinChangeError.WrongPin(9)
        assertFalse(changePin("11112222", "87651234").isFinal)
        signing.pinChangeFailure = md.moldsign.core.PinChangeError.Blocked(md.moldsign.core.CardPinReference.MAIN, emptyList())
        assertTrue(changePin("12345678", "87651234").isFinal)

        signing.pinChangeFailure = CardError.NoCard()
        val failed = changePin("12345678", "87651234")
        assertTrue(failed is MainViewModel.PinChangeOutcome.Failed)
        assertFalse(failed.isFinal)
        assertEquals("one command sequence per request", 4, signing.pinChanges.size)
        assertEquals("definite failures leave cached credentials alone", 1, forgotten.size)
    }

    @Test fun signingNeedsAReadyCard() {
        readers.readers.value = emptyList()
        // Wait for the derived status, which is what sign() checks.
        awaitMain { container.status.value.wallet.readyCards.isEmpty() }
        queue("a.pdf")
        assertEquals(MainViewModel.SigningMethod.Reader, vm.signingMethod.value)
        vm.sign()
        awaitMain { vm.message.value is UiMessage.Status }
        assertTrue(signing.signed.isEmpty())
    }

    @Test fun verificationVerdictsAndDetachedDocuments() {
        val signed = documents.add("signed.pdf")
        vm.pickForVerify(signed)
        awaitMain { vm.verifyOutcome.value != null }
        assertEquals(Verdict.Valid, vm.verifyOutcome.value!!.verdict)
        assertEquals(string(R.string.activity_verified), vm.activity.value.first().subtitle)

        signing.verification = listOf(ValidationReport("X", null, null, "XAdES-T", true, true, true, missingDocuments = listOf("doc.txt")))
        val xml = documents.add("sig.xml")
        vm.pickForVerify(xml)
        awaitMain { vm.verifyOutcome.value?.missingDocuments == listOf("doc.txt") }
        signing.verification = listOf(ValidationReport("X", null, null, "XAdES-T", true, true, null))
        vm.addVerifyDocuments(listOf(documents.add("doc.txt")))
        awaitMain { vm.verifyDetached.value.size == 1 && vm.verifyOutcome.value?.missingDocuments?.isEmpty() == true }
        assertEquals(Verdict.Unconfirmed, vm.verifyOutcome.value!!.verdict)
        assertEquals(2, vm.verifiedDocuments.value.size)
        vm.removeVerifiedDocument(signed)
        assertEquals(1, vm.verifiedDocuments.value.size)
        vm.clearVerifyDoc()
        assertNull(vm.verifyDoc.value)

        signing.verification = listOf(ValidationReport("X", null, null, "PAdES", false, true, true))
        vm.pickMultipleForVerify(listOf(documents.add("one.pdf"), documents.add("two.pdf")))
        awaitMain { vm.verifiedDocuments.value.size == 2 }
        assertTrue(vm.verifiedDocuments.value.all { it.second.verdict == Verdict.Invalid })
        signing.verification = emptyList()
        vm.receiveDroppedForVerify(documents.add("plain.pdf"))
        awaitMain { vm.verifiedDocuments.value.any { it.second.verdict == Verdict.NoSignature } }
        vm.clearVerifyResults()
        assertTrue(vm.verifiedDocuments.value.isEmpty())
        runBlocking { assertEquals(Verdict.NoSignature, vm.inspectSavedDocument(signed).verdict) }
    }

    @Test fun unreadableVerificationIsReported() {
        vm.receiveDroppedForVerify(listOf(Uri.parse("test://documents/gone.pdf")))
        awaitMain { vm.message.value == UiMessage.Text(R.string.share_unreadable) }
    }

    @Test fun savedDocumentsCopyDeleteAndHistory() {
        queue("a.pdf")
        vm.sign()
        awaitMain(30_000) { vm.savedDocuments.value.size == 1 && !vm.working.value }
        val entry = vm.savedDocuments.value.single()
        vm.saveCopy(Uri.parse(entry.documentUri), Uri.parse("test://target/a.pdf"))
        awaitMain { vm.message.value == UiMessage.Text(R.string.copy_saved) }
        documents.copyResult = false
        vm.saveCopy(Uri.parse(entry.documentUri), Uri.parse("test://target/b.pdf"))
        awaitMain { vm.message.value == UiMessage.Text(R.string.copy_failed) }
        vm.saveCopy(null, null)
        // A file that cannot be deleted stays listed and is reported.
        vm.deleteSavedDocuments(listOf(entry))
        awaitMain { vm.message.value == UiMessage.Text(R.string.saved_delete_failed) }
        assertEquals(1, vm.savedDocuments.value.size)
        documents.deletable += Uri.parse(entry.documentUri)
        vm.deleteSavedDocuments(listOf(entry))
        awaitMain { vm.savedDocuments.value.isEmpty() }
        vm.pruneActivity()
        vm.clearActivity()
        awaitMain { vm.activity.value.isEmpty() }
    }

    @Test fun shortcutsWidgetAndWalletSelection() {
        vm.receiveShortcut(AppShortcuts.Destination.Verify)
        val request = vm.shortcutRequest.value!!
        vm.consumeShortcut("other")
        assertNotNull(vm.shortcutRequest.value)
        vm.consumeShortcut(request.id)
        assertNull(vm.shortcutRequest.value)
        vm.selectWidgetDocument("missing")
        assertNull(vm.widgetDocument.value)
        vm.consumeWidgetDocument()

        readers.readers.value = listOf(ReaderSlot("usb-1", "Test reader", ReaderSlot.State.Card, 1), ReaderSlot("usb-2", "Second", ReaderSlot.State.Card, 2))
        awaitMain { container.wallet.value.readyCards.size == 2 }
        vm.selectCard("usb-2")
        assertEquals("usb-2", container.wallet.value.selectedCard?.readerId)
        vm.rereadCards()
        vm.requestUsbPermission("usb-1")
        assertEquals(listOf<String?>("usb-1"), readers.permissionRequests)
        vm.setBridge(false)
        assertFalse(vm.pinVaultAvailable && vm.demoMode)
    }

    @Test fun nfcChoicesWithoutAnAdapterStayOnTheReader() {
        vm.selectSigningMethod(MainViewModel.SigningMethod.NFC)
        if (!vm.nfcAvailable) assertEquals(MainViewModel.SigningMethod.Reader, vm.signingMethod.value)
        vm.selectNfcCard(null)
        vm.selectBrowserCard(signing.certificate)
        vm.useReaderCardForNfc("unknown")
        vm.cancelNfc()
        vm.identifyBrowserCard()
        awaitMain { !container.busy.value }
    }

    @Test fun passwordProtectionRoundTrip() = runBlocking {
        val source = documents.add("secret.txt", "classified".toByteArray())
        val encrypted = vm.protectDocument(source, "correct horse".toCharArray(), decrypt = false, keySize = 256)
        val bytes = app.contentResolver.openInputStream(encrypted)!!.use { it.readBytes() }
        val protectedUri = documents.add("secret.txt" + PasswordFileProtection.SUFFIX, bytes)
        assertEquals(false, vm.protectionHeader(protectedUri)?.certificate)
        assertEquals("secret.txt" + PasswordFileProtection.SUFFIX, vm.protectionDocumentName(protectedUri))
        val decrypted = vm.protectDocument(protectedUri, "correct horse".toCharArray(), decrypt = true, keySize = 256)
        assertArrayEquals("classified".toByteArray(), app.contentResolver.openInputStream(decrypted)!!.use { it.readBytes() })
        assertEquals(listOf("decrypt", "encrypt"), vm.activity.value.mapNotNull { it.protectionOperation })
        assertNull(vm.protectionPreviewState("protect-encrypt"))
        assertNull(ProtectionHeader.detect(ByteArray(4)))
    }


    @Test fun certificateProtectionAndCardKeys() = runBlocking {
        val der = md.moldsign.core.ChainCerts.chain.first()
        val certificateFile = documents.add("recipient.cer", der)
        try { vm.importRecipient(certificateFile); throw AssertionError("a CA certificate is no encryption certificate") }
        catch (_: IllegalArgumentException) {}
        val cardKey = vm.importRecipient(certificateFile, md.moldsign.core.protection.CertificateRecipientPolicy.CARD_PUBLIC_KEY)
        val source = documents.add("plan.txt", "plan".toByteArray())
        val encrypted = vm.encryptForRecipient(source, cardKey, md.moldsign.core.protection.CertificateRecipientPolicy.CARD_PUBLIC_KEY)
        val envelope = app.contentResolver.openInputStream(encrypted)!!.use { it.readBytes() }
        assertEquals(true, md.moldsign.core.protection.ProtectionHeader.detect(envelope)?.certificate)
        try { vm.encryptForRecipient(source, cardKey); throw AssertionError("encryption certificate policy") }
        catch (_: IllegalArgumentException) {}
        // This card adapter has no decryption key: both card operations report it.
        try { vm.encryptionIdentities(); throw AssertionError("no card encryption") } catch (_: CardError.Format) {}
        assertTrue(vm.exportPublicCertificate(der, Uri.parse("test://export/recipient.cer")))
        assertArrayEquals(der, documents.written[Uri.parse("test://export/recipient.cer")])
        try { vm.protectionPreview(decrypt = false); throw AssertionError("preview needs demo mode") } catch (_: IllegalStateException) {}
    }

    @Test fun theReasonFromSettingsReachesEveryPdfSignature() {
        assertEquals(PdfSignatureReason.Standard, vm.signatureReason)
        vm.signatureReason = PdfSignatureReason.Custom("Verificat")
        assertEquals(PdfSignatureReason.Custom("Verificat"), container.stampPreferences.reason)
        queue("a.pdf", "b.txt", "c.pdf")
        val stamp = PdfStampPlacement(reason = PdfSignatureReason.Endorsed)
        vm.setStamp(vm.signItems.value[2], stamp)
        vm.sign()
        awaitMain(30_000) { idle() && vm.signedResults.value.size == 3 }
        assertEquals(listOf("a.pdf", "b.txt", "c.pdf"), signing.signed)
        // The XML signature has no reason. A stamp goes along with the reason from Settings and names its own.
        assertEquals(listOf(PdfSignatureReason.Custom("Verificat"), PdfSignatureReason.Custom("Verificat")), signing.reasons)
        assertEquals(listOf(null, stamp), signing.stamps)
    }

    @Test fun theDeviceReportStartsWithTheAppLine() = runBlocking {
        assertTrue(vm.deviceReportAvailable)
        assertNull("no device in the reader", vm.readDeviceReport())
        assertNull(vm.deviceReport.value)
        signing.deviceReport = "reader Test-reader\natr 3B9F\n"
        val report = vm.readDeviceReport()!!
        assertEquals(listOf(container.diagnostics.appLine, "reader Test-reader", "atr 3B9F"), report.trim().lines())
        assertEquals("kept for the page that shows it", report, vm.deviceReport.value)
        assertEquals("the reader of the selected card", listOf<String?>("usb-1", "usb-1"), signing.probedReaders)
        assertFalse("the light goes off again", container.busy.value)

        // A device the app could not read is the one a report is wanted for.
        signing.unreadable = setOf("usb-2")
        readers.readers.value = listOf(ReaderSlot("usb-1", "Test reader", ReaderSlot.State.Card, 1), ReaderSlot("usb-2", "Token", ReaderSlot.State.Card, 2))
        awaitMain { container.wallet.value.cards.size == 2 && container.wallet.value.cards.none { it.isReading } && !container.status.value.busy }
        assertEquals("usb-1", container.wallet.value.selectedCard?.readerId)
        assertNotNull(container.wallet.value.cards.single { it.readerId == "usb-2" }.problem)
        assertNotNull(vm.readDeviceReport())
        assertEquals("usb-2", signing.probedReaders.last())
    }

    @Test fun aLogThatIsOnNotesTheCodeOfEveryShownError() {
        val log = container.diagnostics
        try {
            log.setEnabled(true)
            queue("Contract Ion Exemplu.pdf")
            signing.failure = CardError.Network("http://tsp.pki.gov.md/moldsign2/ did not answer")
            vm.sign()
            awaitMain(30_000) { idle() && vm.signItems.value.single().error != null }
            val written = log.file.readLines()
            assertEquals(1, written.count { it.contains("\"e\":\"ui.error\"") && it.contains("\"error\":\"net.transport\"") })
            assertFalse("no document name and no address", written.any { it.contains("Exemplu") || it.contains("tsp.pki") })
        } finally {
            md.moldsign.core.DiagnosticLog.shared.stop()
        }
    }

    private fun string(id: Int, vararg args: Any) = app.getString(id, *args)
}
