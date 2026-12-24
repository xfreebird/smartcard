package md.moldsign.app.phonesigner

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import md.moldsign.app.phonesigner.PhoneSignerPhone.Pairing
import md.moldsign.app.pin.IdentityHolderMismatch
import md.moldsign.app.pin.IdentityRecord
import md.moldsign.core.CertificateSummary
import md.moldsign.core.DigestInfo
import md.moldsign.core.IdentityDocument
import md.moldsign.core.TestEidCard
import md.moldsign.core.phonesigner.PhoneSigner
import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import md.moldsign.core.phonesigner.PhoneSignerFailure
import md.moldsign.core.phonesigner.PhoneSignerFailureCode
import md.moldsign.core.phonesigner.PhoneSignerLinkClosed
import md.moldsign.core.phonesigner.PhoneSignerMessage
import md.moldsign.core.phonesigner.PhoneSignerPairingOffer
import md.moldsign.core.phonesigner.PhoneSignerRecordLink
import md.moldsign.core.phonesigner.PhoneSignerSignRequest
import md.moldsign.core.phonesigner.PhoneSignerStage
import md.moldsign.core.phonesigner.TestComputer
import md.moldsign.core.phonesigner.TestComputerPairing
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec

/**
 * The phone's model of "sign on a computer" with a computer that follows the contract on the other end of an
 * in-memory link: when the phone listens, what the connection sheet shows, who is stored and who is answered.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
@OptIn(ExperimentalCoroutinesApi::class)
class PhoneSignerPhoneTest {
    private val directory = File(ApplicationProvider.getApplicationContext<Application>().noBackupFilesDir, "phone-signer-phone")
        .apply { deleteRecursively() }
    private val seal = TestSeal()
    private val store = PhoneSignerKeyStore(directory, seal)
    private val computer = TestComputer("Birou – Ștefan")
    private val name = "Birou – Ștefan"
    private var radio: FakeRadio? = null
    private var clock = 1_000_000L

    private fun TestScope.phone() = PhoneSignerPhone(store, backgroundScope, { "Pixel 8" },
        { availability, accepted -> FakeRadio(availability, accepted).also { radio = it } }, { clock })

    private fun wrong(code: String) = if (code == "000000") "000001" else "000000"

    /** Scans and accepts the computer's code, then runs the handshake up to the computer's "pair". */
    private suspend fun TestScope.startPairing(phone: PhoneSignerPhone, pairing: TestComputerPairing = computer.pairing()): Triple<TestComputerPairing, TestComputerPairing.Answer, ComputerSide> {
        assertTrue(phone.receive(pairing.url))
        phone.acceptPairing()
        val link = radio!!.connect()
        link.send(pairing.offer)
        val answer = pairing.finish(link.receive())
        val side = ComputerSide(link, answer.channel)
        side.send(PhoneSignerMessage.Pair(name))
        runCurrent()
        return Triple(pairing, answer, side)
    }

    /** Opens a session as the paired computer and says hello. */
    private suspend fun session(): Pair<ComputerSide, PhoneSignerMessage.Identity> {
        val link = radio!!.connect()
        val handshake = computer.handshake(requireNotNull(store.identity()).publicKey)
        link.send(handshake.offer)
        val side = ComputerSide(link, handshake.finish(link.receive()))
        side.send(PhoneSignerMessage.Hello(name, 1))
        return side to side.next() as PhoneSignerMessage.Identity
    }

    private suspend fun closed(link: PhoneSignerRecordLink): Boolean = try { link.receive(); false } catch (_: PhoneSignerLinkClosed) { true }

    private fun sampleDocument(holder: String) = IdentityDocument(
        "AA1111111", "TEST", "ANA", "MDA", "MDA", "F", "990301", "330901",
        // Synthetic 1 × 1 JPEG frame and scan.
        intArrayOf(255, 216, 255, 192, 0, 11, 8, 0, 1, 0, 1, 1, 1, 17, 0,
            255, 218, 0, 8, 1, 1, 0, 0, 63, 0, 0, 255, 217).map { it.toByte() }.toByteArray(),
        personalNumber = holder, fullBirthDate = "19990301")

    @Test
    fun previewNeedsFreshConsentForEachRequestAndNeverUsesSigning() = runTest {
        store.identity()
        store.save(listOf(computer.peer()))
        val holder = "0000000000001"
        val der = TestEidCard(subjectSerial = holder).certificate
        val phone = phone()
        phone.certificate = { der }
        phone.setForeground(true)
        val (side, identity) = session()
        assertTrue(identity.supportsPreview)
        val request = PhoneSignerMessage.PreviewRequest("preview", PhoneSignerDigestPolicy.certificateHash(der))
        phone.previewAvailable = { false }
        side.send(request)
        assertEquals(PhoneSignerFailureCode.NoCard, (side.next() as PhoneSignerMessage.Failure).failure.code)
        assertNull(phone.preview.value)

        phone.previewAvailable = { it.contentEquals(der) }
        side.send(PhoneSignerMessage.Hello("Another computer", 1))
        side.next()
        side.send(request)
        runCurrent()
        val first = requireNotNull(phone.preview.value)
        assertEquals(name, first.computer)
        assertArrayEquals(der, first.certificate)
        phone.declinePreview(first)
        assertEquals(PhoneSignerFailureCode.Declined, (side.next() as PhoneSignerMessage.Failure).failure.code)
        assertNull(phone.preview.value)

        side.send(request)
        runCurrent()
        val second = requireNotNull(phone.preview.value)
        phone.unlockComputerPreview(first) { error("Stale approval must not unlock anything") }

        // Exercise the actual vault record and wire encoder. Only hardware authentication uses a stand-in.
        val document = sampleDocument(holder)
        val key = KeyGenerator.getInstance("AES").run { init(256); generateKey() }
        val encrypt = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key) }
        val record = IdentityRecord.encrypt(encrypt, CertificateSummary.parse(der), document)
        phone.unlockComputerPreview(second) { selected ->
            assertArrayEquals(der, selected)
            IdentityRecord.decrypt(Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, record, 0, 12))
            }, CertificateSummary.parse(selected), record)
        }
        val message = side.next() as PhoneSignerMessage.PreviewChunk
        assertEquals(request.certificateSHA256, message.certificateSHA256)
        assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(der), message.chunk.copyOfRange(4, 36))
        assertArrayEquals(document.savedPreview(der), message.chunk)
        assertFalse(document.mobilePreview().contentEquals(message.chunk))
        assertNull(phone.preview.value)
    }

    @Test
    fun failedOrRevokedUnlockNeverReportsExplicitRefusalOrSendsAPreview() = runTest {
        store.identity()
        store.save(listOf(computer.peer()))
        val holder = "0000000000001"
        val der = TestEidCard(subjectSerial = holder).certificate
        val replacement = TestEidCard(subjectSerial = holder).certificate
        val phone = phone()
        phone.certificate = { der }
        phone.previewAvailable = { it.contentEquals(der) }
        phone.setForeground(true)
        val side = session().first
        val request = PhoneSignerMessage.PreviewRequest("preview", PhoneSignerDigestPolicy.certificateHash(der))
        suspend fun attempt(expected: PhoneSignerFailureCode, load: suspend (ByteArray) -> IdentityDocument?) {
            side.send(request)
            runCurrent()
            val prompt = requireNotNull(phone.preview.value)
            phone.unlockComputerPreview(prompt, load)
            assertEquals(expected, (side.next() as PhoneSignerMessage.Failure).failure.code)
            assertNull(phone.preview.value)
        }
        attempt(PhoneSignerFailureCode.Cancelled) { null }
        attempt(PhoneSignerFailureCode.Cancelled) {
            phone.cancelPreview(requireNotNull(phone.preview.value))
            sampleDocument(holder)
        }
        attempt(PhoneSignerFailureCode.CardError) { throw IOException() }
        attempt(PhoneSignerFailureCode.CardChanged) { throw IdentityHolderMismatch() }
        attempt(PhoneSignerFailureCode.CardChanged) { sampleDocument("0000000000002") }
        // Unlock has returned, but the waiting sender has not yet consumed its result.
        side.send(request)
        runCurrent()
        val pending = requireNotNull(phone.preview.value)
        phone.unlockComputerPreview(pending) { sampleDocument(holder) }
        phone.cancelPreview(pending)
        assertEquals(PhoneSignerFailureCode.Cancelled, (side.next() as PhoneSignerMessage.Failure).failure.code)
        attempt(PhoneSignerFailureCode.CardChanged) {
            phone.certificate = { replacement }
            sampleDocument(holder)
        }
    }

    @Test
    fun previewIsWithdrawnOnBackgroundAndOtherLinksCannotPromptWhilePending() = runTest {
        store.identity()
        store.save(listOf(computer.peer()))
        val der = TestEidCard().certificate
        val phone = phone()
        phone.certificate = { der }
        phone.previewAvailable = { true }
        phone.setForeground(true)
        val first = session().first
        val second = session().first
        val request = PhoneSignerMessage.PreviewRequest("p", PhoneSignerDigestPolicy.certificateHash(der))
        first.send(request)
        runCurrent()
        val prompt = requireNotNull(phone.preview.value)
        second.send(request)
        assertEquals(PhoneSignerFailureCode.Busy, (second.next() as PhoneSignerMessage.Failure).failure.code)
        assertTrue(prompt === phone.preview.value)
        phone.setForeground(false)
        phone.unlockComputerPreview(prompt) { error("Background request must stay cancelled") }
        runCurrent()
        assertNull(phone.preview.value)
        assertTrue(closed(first.link))
    }

    @Test
    fun scanningConfirmingAndTypingTheCodeConnectsAComputer() = runTest {
        val phone = phone()
        phone.setForeground(true)
        // Nobody to listen for yet: the radio is not even created.
        assertNull(radio)
        assertNull(phone.pairing.value)

        val pairing = computer.pairing()
        assertTrue(phone.receive(pairing.url))
        assertEquals(name, (phone.pairing.value as Pairing.Confirm).offer.computerName)
        assertNull(radio)
        phone.acceptPairing()
        assertEquals(Pairing.Waiting(name), phone.pairing.value)
        assertTrue(radio!!.started)
        assertEquals(PhoneSignerAvailability.Ready, phone.availability.value)

        val link = radio!!.connect()
        link.send(pairing.offer)
        val answer = pairing.finish(link.receive())
        assertEquals("Pixel 8", answer.phoneName)
        // Nothing is asked before the computer says that it shows the code.
        assertEquals(Pairing.Waiting(name), phone.pairing.value)
        val side = ComputerSide(link, answer.channel)
        side.send(PhoneSignerMessage.Pair(name))
        runCurrent()
        assertEquals(Pairing.Code(name, null), phone.pairing.value)

        phone.submitCode(wrong(answer.code))
        assertEquals(Pairing.Waiting(name), phone.pairing.value)
        assertEquals(wrong(answer.code), (side.next() as PhoneSignerMessage.PairingCode).code)
        side.send(PhoneSignerMessage.Failure("pair", PhoneSignerFailure(PhoneSignerFailureCode.WrongCode, 2)))
        runCurrent()
        assertEquals(Pairing.Code(name, 2), phone.pairing.value)
        // Typed twice in a row: only the first reaches the computer.
        phone.submitCode(answer.code)
        phone.submitCode("999999")
        assertEquals(answer.code, (side.next() as PhoneSignerMessage.PairingCode).code)
        assertTrue(phone.computers.value.isEmpty())
        side.send(PhoneSignerMessage.Paired(pairing.nonce))
        assertNull((side.next() as PhoneSignerMessage.Paired).nonce)

        assertEquals(Pairing.Connected(name), phone.pairing.value)
        assertEquals(listOf(name), phone.computers.value.map { it.name })
        assertArrayEquals(computer.key, store.peers.single().key)
        phone.endPairing()
        assertNull(phone.pairing.value)
        // The phone keeps listening: a computer is paired now. The same link goes on as a session.
        assertTrue(radio!!.started)
        assertNull(phone.connected.value)
        side.send(PhoneSignerMessage.Hello(name, 1))
        val identity = side.next() as PhoneSignerMessage.Identity
        assertEquals("Pixel 8", identity.name)
        assertNull(identity.certificate)
        assertEquals(name, phone.connected.value?.name)

        // After the app was closed the computer is still known.
        assertEquals(listOf(name), PhoneSignerPhone(store, backgroundScope, { "Pixel 8" }, { a, c -> FakeRadio(a, c) }).computers.value.map { it.name })
    }

    @Test
    fun aPairedComputerIsServedOnlyWhileTheAppIsOnScreen() = runTest {
        store.identity()
        store.save(listOf(computer.peer()))
        val card = TestEidCard()
        val phone = phone()
        assertNull(radio)
        phone.setForeground(true)
        assertTrue(radio!!.started)

        // No screen yet that could ask the owner: the request is answered "busy".
        val (side, identity) = session()
        assertNull(identity.certificate)
        assertEquals(name, phone.connected.value?.name)
        val digestInfo = DigestInfo.sha256("contract".toByteArray())
        val request = PhoneSignerSignRequest("1", "batch", 0, listOf("contract.pdf"), null,
            PhoneSignerDigestPolicy.certificateHash(card.certificate), digestInfo)
        side.send(PhoneSignerMessage.Sign(request))
        assertEquals(PhoneSignerFailureCode.NoCard, (side.next() as PhoneSignerMessage.Failure).failure.code)

        // A card is chosen: the open link hears about it.
        phone.certificate = { card.certificate }
        phone.cardChanged()
        assertArrayEquals(card.certificate, (side.next() as PhoneSignerMessage.Identity).certificate)
        side.send(PhoneSignerMessage.Sign(request))
        assertEquals(PhoneSignerStage.WaitingForApproval, (side.next() as PhoneSignerMessage.Progress).stage)
        assertEquals(PhoneSignerFailureCode.Busy, (side.next() as PhoneSignerMessage.Failure).failure.code)

        var asked: String? = null
        phone.sign = { received, from, progress ->
            asked = "${from.name}: ${received.documents}"
            progress(PhoneSignerStage.WaitingForCard)
            card.sign(received.digestInfo)
        }
        side.send(PhoneSignerMessage.Sign(request))
        var message = side.next()
        while (message is PhoneSignerMessage.Progress) message = side.next()
        val signed = message as PhoneSignerMessage.Signature
        assertTrue(PhoneSignerDigestPolicy.verify(signed.signature, digestInfo, card.certificate))
        assertEquals("$name: [contract.pdf]", asked)

        // The app leaves the screen: the service is withdrawn and the computer's link ends at once.
        phone.setForeground(false)
        assertFalse(radio!!.started)
        assertTrue(closed(side.link))
        assertNull(phone.connected.value)
        phone.setForeground(true)
        assertTrue(radio!!.started)
        assertArrayEquals(card.certificate, session().second.certificate)
    }

    @Test
    fun computersThisPhoneDoesNotKnowAreNotAnswered() = runTest {
        store.identity()
        store.save(listOf(computer.peer()))
        val phone = phone()
        phone.setForeground(true)
        val stranger = TestComputer("Altcineva")
        val link = radio!!.connect()
        link.send(stranger.handshake(requireNotNull(store.identity()).publicKey).offer)
        assertArrayEquals(byteArrayOf(0x0F), link.receive())
        assertTrue(closed(link))
        // A pairing offer without a code that the owner just accepted is refused the same way.
        val uninvited = radio!!.connect()
        uninvited.send(stranger.pairing().offer)
        assertArrayEquals(byteArrayOf(0x0F), uninvited.receive())
        assertNull(phone.connected.value)
        assertNull(phone.pairing.value)
        assertEquals(1, phone.computers.value.size)
        // A computer that connects and says nothing is dropped after the handshake timeout.
        val silent = radio!!.connect()
        assertTrue(closed(silent))
        assertEquals(PhoneSigner.HANDSHAKE_TIMEOUT_MS, testScheduler.currentTime)
    }

    @Test
    fun linksThatAreNotConnectionCodesAreLeftAlone() = runTest {
        val phone = phone()
        assertFalse(phone.receive("https://msign.gov.md/"))
        assertFalse(phone.receive("esemnbun://open"))
        assertNull(phone.pairing.value)
        // A connection code that is damaged says so; accepting or typing does nothing then.
        assertTrue(phone.receive("esemnbun://pair?v=1&k=AAAA&s=AAAA&n=x"))
        assertEquals(Pairing.Failed, phone.pairing.value)
        phone.acceptPairing()
        phone.submitCode("123456")
        assertEquals(Pairing.Failed, phone.pairing.value)
        phone.endPairing()
        assertNull(phone.pairing.value)
        assertNull(radio)
    }

    @Test
    fun aCodeNobodyAnswersExpires() = runTest {
        val phone = phone()
        phone.setForeground(true)
        phone.receive(computer.pairing().url)
        phone.acceptPairing()
        assertTrue(radio!!.started)
        advanceTimeBy(PhoneSigner.PAIRING_CONFIRMATION_TIMEOUT_MS - 1)
        assertEquals(Pairing.Waiting(name), phone.pairing.value)
        advanceTimeBy(2)
        assertEquals(Pairing.Failed, phone.pairing.value)
        // Nothing left to listen for.
        assertFalse(radio!!.started)
        phone.endPairing()
        assertNull(phone.pairing.value)

        // A code scanned long ago is not honoured when its computer finally connects.
        val late = computer.pairing()
        phone.receive(late.url)
        phone.acceptPairing()
        clock += PhoneSignerPairingOffer.LIFETIME_MS
        val link = radio!!.connect()
        link.send(late.offer)
        assertArrayEquals(byteArrayOf(0x0F), link.receive())
    }

    @Test
    fun theOwnerCanGiveUpAtEveryStep() = runTest {
        val phone = phone()
        phone.setForeground(true)
        // Before accepting.
        phone.receive(computer.pairing().url)
        phone.endPairing()
        assertNull(phone.pairing.value)
        assertNull(radio)
        // While the phone looks for the computer.
        phone.receive(computer.pairing().url)
        phone.acceptPairing()
        phone.endPairing()
        assertFalse(radio!!.started)
        advanceTimeBy(PhoneSigner.PAIRING_CONFIRMATION_TIMEOUT_MS + 1)
        assertNull(phone.pairing.value)
        // While typing: the computer is told.
        val (_, _, side) = startPairing(phone)
        assertEquals(Pairing.Code(name, null), phone.pairing.value)
        phone.endPairing()
        assertNull(phone.pairing.value)
        assertTrue(closed(side.link))
        assertTrue(phone.computers.value.isEmpty())
        // Scanning another code while one is in progress starts over with the new one.
        val (_, _, first) = startPairing(phone)
        val other = TestComputer("Laptop").pairing()
        assertTrue(phone.receive(other.url))
        assertEquals("Laptop", (phone.pairing.value as Pairing.Confirm).offer.computerName)
        assertTrue(closed(first.link))
    }

    @Test
    fun aComputerThatGoesAwayOrRunsOutOfTriesFailsTheConnection() = runTest {
        val phone = phone()
        phone.setForeground(true)
        // The computer leaves while the owner types.
        val (_, _, leaving) = startPairing(phone)
        leaving.link.close()
        runCurrent()
        assertEquals(Pairing.Failed, phone.pairing.value)
        assertFalse(radio!!.started)
        phone.endPairing()

        // The tries are used up.
        val (_, answer, side) = startPairing(phone)
        phone.submitCode(wrong(answer.code))
        side.next()
        side.send(PhoneSignerMessage.Failure("pair", PhoneSignerFailure(PhoneSignerFailureCode.WrongCode, 0)))
        runCurrent()
        assertEquals(Pairing.Failed, phone.pairing.value)
        assertTrue(phone.computers.value.isEmpty())
        phone.endPairing()

        // The computer leaves while it checks the typed code.
        val (_, checking, waiting) = startPairing(phone)
        phone.submitCode(checking.code)
        waiting.next()
        assertEquals(Pairing.Waiting(name), phone.pairing.value)
        waiting.link.close()
        runCurrent()
        assertEquals(Pairing.Failed, phone.pairing.value)
        assertTrue(store.peers.isEmpty())
    }

    @Test
    fun pairingNeedsAKeyThisPhoneCanKeep() = runTest {
        seal.failing = true
        val phone = phone()
        phone.setForeground(true)
        phone.receive(computer.pairing().url)
        phone.acceptPairing()
        assertEquals(Pairing.Failed, phone.pairing.value)
        assertNull(radio)
    }

    @Test
    fun aForgottenComputerLosesItsLinkAndTheLastOneTakesTheKeyAlong() = runTest {
        val home = TestComputer("Acasă")
        val identity = requireNotNull(store.identity())
        store.save(listOf(computer.peer(), home.peer()))
        val phone = phone()
        phone.setForeground(true)
        val (side, _) = session()
        assertEquals(name, phone.connected.value?.name)

        phone.forget(computer.peer())
        assertEquals(listOf("Acasă"), phone.computers.value.map { it.name })
        assertEquals(listOf("Acasă"), store.peers.map { it.name })
        assertEquals(1, radio!!.restarts)
        assertTrue(closed(side.link))
        runCurrent()
        assertNull(phone.connected.value)
        assertTrue(radio!!.started)
        // It is a stranger now.
        val again = radio!!.connect()
        again.send(computer.handshake(identity.publicKey).offer)
        assertArrayEquals(byteArrayOf(0x0F), again.receive())

        phone.forget(home.peer())
        assertTrue(phone.computers.value.isEmpty())
        assertFalse(radio!!.started)
        assertEquals(1, seal.discards)
        // The next pairing starts from a fresh key.
        assertFalse(requireNotNull(store.identity()).publicKey.contentEquals(identity.publicKey))
    }

    @Test
    fun bluetoothThatIsOffOrNotAllowedIsReportedAndRecovers() = runTest {
        store.identity()
        store.save(listOf(computer.peer()))
        val phone = phone()
        assertEquals(PhoneSignerAvailability.Unknown, phone.availability.value)
        phone.setForeground(true)
        radio!!.state = PhoneSignerAvailability.NeedsPermission
        phone.bluetoothChanged()
        assertEquals(PhoneSignerAvailability.NeedsPermission, phone.availability.value)
        assertFalse(radio!!.started)
        // The owner allowed it.
        radio!!.state = PhoneSignerAvailability.Ready
        phone.bluetoothChanged()
        assertEquals(PhoneSignerAvailability.Ready, phone.availability.value)
        assertTrue(radio!!.started)
        assertEquals("Pixel 8", session().second.name)
    }
}
