package md.moldsign.app.presentation

import android.app.Activity
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import md.moldsign.app.MoldSignApp
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.nfc.FakeIsoDep
import md.moldsign.app.nfc.FakeNfcRadio
import md.moldsign.app.nfc.FakeTag
import md.moldsign.app.nfc.NfcSigningController
import md.moldsign.app.phonesigner.ComputerSide
import md.moldsign.app.phonesigner.FakeRadio
import md.moldsign.app.phonesigner.PhoneSignerKeyStore
import md.moldsign.app.phonesigner.PhoneSignerPhone
import md.moldsign.app.phonesigner.TestCardReader
import md.moldsign.app.phonesigner.TestSeal
import md.moldsign.app.pin.SavedCardIdentities
import md.moldsign.app.testing.FakeDocumentAccess
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.awaitMain
import md.moldsign.app.testing.awaitReadyCard
import md.moldsign.app.testing.resetStaticAndroidState
import md.moldsign.core.CardError
import md.moldsign.core.ConsentResult
import md.moldsign.core.DigestInfo
import md.moldsign.core.TestEidCard
import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import md.moldsign.core.phonesigner.PhoneSignerFailureCode
import md.moldsign.core.phonesigner.PhoneSignerLinkClosed
import md.moldsign.core.phonesigner.PhoneSignerMessage
import md.moldsign.core.phonesigner.PhoneSignerSignRequest
import md.moldsign.core.phonesigner.PhoneSignerStage
import md.moldsign.core.phonesigner.TestComputer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import java.io.File
import java.util.Collections
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

/**
 * "Sign on a computer" as the app wires it (PS-09): the card chosen for signing on the phone is the one computers
 * are told about, their requests go through the app's own PIN sheet, and nothing is served in demo mode.
 */
@RunWith(RobolectricTestRunner::class)
class ComputerSigningViewModelTest {
    private val app = ApplicationProvider.getApplicationContext<MoldSignApp>()
    private val card = TestEidCard("Ana Semnatar")
    private val reader = TestCardReader(card)
    private val office = TestComputer("Birou")
    private val store = PhoneSignerKeyStore(File(app.noBackupFilesDir, "phone-signer-vm").apply { deleteRecursively() }, TestSeal())
    private val nfcRadio = FakeNfcRadio()
    @Volatile private var radio: FakeRadio? = null
    private lateinit var container: AppContainer
    private lateinit var vm: MainViewModel

    private fun start(nfc: Boolean = false, paired: Boolean = true) {
        resetStaticAndroidState()
        org.robolectric.shadows.ShadowNfcAdapter.setNfcHardwareExists(false)
        FakeMediaStore.install()
        if (paired) { store.identity(); store.save(listOf(office.peer())) }
        container = AppContainer(app, signingFactory = { reader }, readerFactory = { _, _ -> FakeReaderGateway() },
            nfcFactory = { if (nfc) NfcSigningController(nfcRadio, it, scanTimeoutMs = 5_000) else NfcSigningController(it) },
            phoneSignerStore = { store },
            phoneSignerRadio = { { availability, accepted -> FakeRadio(availability, accepted).also { radio = it } } })
        container.start()
        awaitReadyCard(container)
        vm = MainViewModel(app, documents = FakeDocumentAccess(), container = container)
        // MainActivity does this between onStart and onStop.
        container.setComputerSigningActive(true)
    }

    @After fun tearDown() { if (::container.isInitialized) container.stop() }

    /** The computer's part runs on its own thread; the main looper keeps turning meanwhile. */
    private fun <T> later(block: suspend () -> T): () -> T {
        val done = AtomicReference<Result<T>?>()
        thread { done.set(runCatching { runBlocking { withTimeout(30_000) { block() } } }) }
        return { awaitMain { done.get() != null }; done.get()!!.getOrThrow() }
    }

    private fun <T> computer(block: suspend () -> T): T = later(block)()

    private fun session(): Pair<ComputerSide, PhoneSignerMessage.Identity> =
        computer { radio!!.session(office, requireNotNull(store.identity()).publicKey) }

    private fun request(id: String, index: Int = 0, batch: String = "batch") = PhoneSignerSignRequest(id, batch, index,
        listOf("contract.pdf", "anexă.pdf"), "msign.gov.md", PhoneSignerDigestPolicy.certificateHash(card.certificate),
        DigestInfo.sha256("document $id".toByteArray()))

    private fun answerSheet(pin: String?) {
        awaitMain { container.consentBroker.pending.value != null }
        container.consentBroker.pending.value!!.answer(if (pin == null) ConsentResult.Cancelled else ConsentResult.Pin(pin.toCharArray()))
    }

    @Test fun aComputersBatchGoesThroughTheAppsPinSheetOnce() {
        start()
        awaitMain { vm.computerCard.value != null }
        assertEquals("usb-1", vm.computerCard.value?.readerId)
        assertEquals("Ana Semnatar", vm.computerCard.value?.certificate?.commonName)
        val (side, identity) = session()
        assertArrayEquals(card.certificate, identity.certificate)
        awaitMain { vm.phoneSigner.connected.value != null }

        val first = request("1")
        val stages = Collections.synchronizedList(mutableListOf<PhoneSignerStage>())
        val signing = later { side.send(PhoneSignerMessage.Sign(first)); side.answer(stages) }
        awaitMain { container.consentBroker.pending.value != null }
        val sheet = container.consentBroker.pending.value!!.request
        assertEquals("Birou · msign.gov.md", sheet.requester)
        assertEquals(listOf("contract.pdf", "anexă.pdf"), sheet.documentNames)
        assertEquals("", sheet.format)
        assertEquals("Ana Semnatar", sheet.certificate?.commonName)
        answerSheet(card.pin)
        val signed = signing() as PhoneSignerMessage.Signature
        assertTrue(PhoneSignerDigestPolicy.verify(signed.signature, first.digestInfo, card.certificate))
        assertEquals(listOf(PhoneSignerStage.WaitingForApproval, PhoneSignerStage.WaitingForCard, PhoneSignerStage.Signing), stages)

        // The second document of the batch is signed without another sheet.
        val second = request("2", index = 1)
        val next = computer { side.send(PhoneSignerMessage.Sign(second)); side.answer() } as PhoneSignerMessage.Signature
        assertTrue(PhoneSignerDigestPolicy.verify(next.signature, second.digestInfo, card.certificate))
        assertNull(container.consentBroker.pending.value)
        assertEquals(listOf(card.pin, card.pin), reader.pins.toList())
        // Both are in the phone's history, with the computer they were signed for.
        awaitMain { container.activity.entries.value.size == 2 }
        assertEquals(setOf("contract.pdf", "anexă.pdf"), container.activity.entries.value.map { it.title }.toSet())
        assertTrue(container.activity.entries.value.all { it.ok && it.subtitle == app.getString(R.string.computer_activity_signed, "Birou") })
    }

    @Test fun aFailedCardStepIsShownOnThePhoneAndToldToTheComputer() {
        start()
        val (side, _) = session()
        val wrong = later { side.send(PhoneSignerMessage.Sign(request("1"))); side.answer() }
        answerSheet("000000")
        val failure = (wrong() as PhoneSignerMessage.Failure).failure
        assertEquals(PhoneSignerFailureCode.WrongPin, failure.code)
        assertEquals(2, failure.attemptsLeft)
        awaitMain { (vm.message.value as? UiMessage.Error)?.error is CardError.WrongPin }
        // Refusing the sheet is the owner's choice: the computer is told, the phone shows no error.
        vm.consumeMessage()
        val refused = later { side.send(PhoneSignerMessage.Sign(request("2"))); side.answer() }
        answerSheet(null)
        assertEquals(PhoneSignerFailureCode.Declined, (refused() as PhoneSignerMessage.Failure).failure.code)
        assertNull(vm.message.value)
        assertTrue(container.activity.entries.value.none { it.ok })
    }

    @Test fun leavingTheScreenEndsTheLinkAndReturningServesAgain() {
        start()
        val (side, _) = session()
        awaitMain { vm.phoneSigner.connected.value != null }
        container.setComputerSigningActive(false)
        assertTrue(computer { try { side.next(); false } catch (_: PhoneSignerLinkClosed) { true } })
        awaitMain { vm.phoneSigner.connected.value == null }
        assertFalse(radio!!.started)
        container.setComputerSigningActive(true)
        assertTrue(radio!!.started)
        assertArrayEquals(card.certificate, session().second.certificate)
    }

    @Test fun interruptedComputerCardReadHasAnInlineErrorAndOnlySavesOnExplicitRetry() {
        start(nfc = true, paired = false)
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        container.nfc.resumed(activity)
        val interrupted = card.transport()
        var exchanges = 0
        nfcRadio.cardOnEnable = FakeTag("interrupted", FakeIsoDep {
            if (++exchanges == 8) throw java.io.IOException("field lost")
            interrupted.transmit(it)
        })
        vm.identifyNfcCard()
        awaitMain { vm.computerCardRead.value == MainViewModel.ComputerCardRead.Lost && !container.busy.value }
        assertEquals(8, exchanges)
        assertNull(vm.message.value)
        assertNull(vm.computerCard.value)
        assertTrue(SavedCardIdentities(app).read().isEmpty())

        repeat(2) {
            val transport = card.transport()
            nfcRadio.representOnIgnore = FakeTag("again", FakeIsoDep { transport.transmit(it) })
            vm.identifyNfcCard()
            awaitMain { vm.computerCardRead.value == MainViewModel.ComputerCardRead.Ready && !container.busy.value }
            val saved = SavedCardIdentities(app)
            assertArrayEquals(card.certificate, saved.read().single().der)
            assertEquals(saved.defaultCardId.value, vm.computerCard.value?.certificate?.sha1Hex)
            assertEquals(saved.defaultCardId.value, vm.browserNfc.certificate.value?.sha1Hex)
            vm.clearComputerCardRead()
            assertNull(vm.computerCardRead.value)
        }
        assertEquals(0, card.pinAttempts)
    }

    @Test fun theCardReadOverNfcBecomesTheCardForComputers() {
        start(nfc = true)
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        container.nfc.resumed(activity)
        // An NFC phone starts with NFC and no card: a computer is told that there is none yet.
        assertEquals(MainViewModel.SigningMethod.NFC, vm.signingMethod.value)
        assertNull(vm.computerCard.value)
        val (side, identity) = session()
        assertNull(identity.certificate)

        val transport = card.transport()
        nfcRadio.cardOnEnable = FakeTag("eid", FakeIsoDep { transport.transmit(it) })
        vm.identifyNfcCard()
        awaitMain { vm.computerCard.value != null && !container.busy.value }
        assertEquals(MainViewModel.ComputerCardRead.Ready, vm.computerCardRead.value)
        assertNull(vm.computerCard.value?.readerId)
        assertArrayEquals(card.certificate, vm.computerCard.value?.certificate?.der)
        // Reading who the card belongs to needs no PIN; the public identity is remembered.
        assertEquals(0, card.pinAttempts)
        assertEquals(listOf(vm.computerCard.value?.certificate?.sha1Hex), SavedCardIdentities(app).read().map { it.sha1Hex })
        // The open link heard about the card at once.
        assertArrayEquals(card.certificate, (computer { side.next() } as PhoneSignerMessage.Identity).certificate)

        // Switching to the reader announces the card in the reader, here the same one, so nothing is sent twice.
        vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
        awaitMain { vm.computerCard.value?.readerId == "usb-1" }

        // With NFC switched off the owner is told to turn it on; closing a scan is not an error.
        vm.consumeMessage()
        nfcRadio.enabled = false
        vm.identifyNfcCard()
        assertEquals(MainViewModel.ComputerCardRead.Disabled, vm.computerCardRead.value)
        vm.consumeMessage()
        nfcRadio.enabled = true
        nfcRadio.cardOnEnable = null
        nfcRadio.representOnIgnore = null
        vm.identifyNfcCard()
        awaitMain { container.nfc.phase.value == NfcSigningController.Phase.Waiting }
        container.nfc.cancel()
        awaitMain { !container.busy.value && container.nfc.phase.value == null }
        assertNull(vm.computerCardRead.value)
        assertNull(vm.message.value)
    }

    @Test fun connectionCodesOpenTheSheetButNotInDemoMode() {
        start(paired = false)
        assertNull(radio)
        assertFalse(vm.receivePairingLink("https://msign.gov.md/"))
        assertNull(vm.phoneSigner.pairing.value)
        assertTrue(vm.receivePairingLink(office.pairing().url))
        assertEquals("Birou", (vm.phoneSigner.pairing.value as PhoneSignerPhone.Pairing.Confirm).offer.computerName)
        vm.phoneSigner.endPairing()

        // Demo mode shows fictional cards: no computer is paired or served from there.
        container.showDemo(container.wallet.value) { throw CardError.NoCard() }
        assertFalse(vm.receivePairingLink(office.pairing().url))
        assertNull(vm.phoneSigner.pairing.value)
        assertFalse(vm.computerSigningAvailable)
        // The card in the reader is not offered to anyone, and nothing can be signed with it for a computer.
        assertNull(container.computerSigning.card())
        assertNull(runBlocking { container.phoneSigner.certificate() })
        vm.identifyNfcCard()
        assertFalse(container.busy.value)
    }
}
