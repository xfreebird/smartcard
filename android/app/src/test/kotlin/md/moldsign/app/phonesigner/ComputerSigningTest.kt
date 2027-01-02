package md.moldsign.app.phonesigner

import android.app.Activity
import android.app.Application
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import md.moldsign.app.application.ConsentBroker
import md.moldsign.app.application.PinRequest
import md.moldsign.app.application.PinToSave
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.nfc.FakeIsoDep
import md.moldsign.app.nfc.FakeNfcRadio
import md.moldsign.app.nfc.FakeTag
import md.moldsign.app.nfc.NfcSigningController
import md.moldsign.app.testing.awaitMain
import md.moldsign.core.ApduTransport
import md.moldsign.core.CardError
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ConsentResult
import md.moldsign.core.DigestInfo
import md.moldsign.core.TestEidCard
import md.moldsign.core.TestCeiCard
import md.moldsign.core.CardSigningService
import md.moldsign.core.TransportProvider
import md.moldsign.core.ReaderState
import kotlinx.coroutines.flow.MutableStateFlow
import md.moldsign.core.XadesDigest
import md.moldsign.core.phonesigner.PhoneSigner
import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import md.moldsign.core.phonesigner.PhoneSignerFailure
import md.moldsign.core.phonesigner.PhoneSignerFailureCode
import md.moldsign.core.phonesigner.PhoneSignerMessage
import md.moldsign.core.phonesigner.PhoneSignerPeer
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
import org.robolectric.annotation.Config
import java.io.File
import java.io.IOException
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import md.moldsign.core.SigningService
import md.moldsign.core.Consent
import md.moldsign.core.RawSignature

/**
 * Signing for a paired computer (spec/phone-signer.md §5) with a simulated eID: over NFC against the full card
 * protocol, and in a reader that is faked above it. One approval and PIN per batch, one card presentation per
 * document, the exact certificate before the PIN, one VERIFY, nothing retried.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
@OptIn(ExperimentalCoroutinesApi::class)
class ComputerSigningTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    private val radio = FakeNfcRadio()
    private var nfc = NfcSigningController(radio, app, scanTimeoutMs = 5_000)
    private val broker = ConsentBroker()
    private val card = TestEidCard("Ana Semnatar")
    private val certificate = CertificateSummary.parse(card.certificate)
    private val reader = TestCardReader(card)
    private val computer = TestComputer("Birou").peer()
    private val scope = CoroutineScope(Dispatchers.Default)
    private val signedFor = Collections.synchronizedList(mutableListOf<String>())
    private val wrongPins = Collections.synchronizedList(mutableListOf<String>())
    private val failures = Collections.synchronizedList(mutableListOf<String>())
    private val prompts = Collections.synchronizedList(mutableListOf<PinRequest>())
    private val pinSaves = Collections.synchronizedList(mutableListOf<PinToSave>())
    @Volatile private var clock = 10_000L
    @Volatile private var busy = false

    private fun signing(controller: NfcSigningController = nfc) = ComputerSigning(broker, controller, reader,
        whileBusy = { job -> busy = true; try { job() } finally { busy = false } }, isBusy = { busy },
        signed = { document, name -> signedFor += "$document for $name" }, wrongPin = { wrongPins += it }, now = { clock },
        savePin = pinSaves::add).also { made ->
        made.idle = { true }
        made.card = { ComputerSigningCard(certificate, null) }
        scope.launch { made.failures.collect { (document, error) -> failures += "$document: ${error.javaClass.simpleName}" } }
    }

    private val signing by lazy { signing() }

    @After fun tearDown() { pinSaves.forEach { it.pin.fill('\u0000') }; scope.cancel() }

    private fun request(id: String, index: Int = 0, batch: String = "batch", origin: String? = null, card: ByteArray = this.card.certificate) =
        PhoneSignerSignRequest(id, batch, index, listOf("contract.pdf", "anexă.pdf"), origin,
            PhoneSignerDigestPolicy.certificateHash(card), DigestInfo.sha256("document $id".toByteArray()))

    /**
     * One presentation of [eid] to the phone: found when scanning starts, or found again when the phone lets go of
     * the card of the previous document, which may still lie on it. [broken] cuts the connection at that command.
     */
    private fun present(eid: TestEidCard = card, broken: (ByteArray) -> Boolean = { false }) {
        val transport: ApduTransport = eid.transport()
        val tag = FakeTag("eid", FakeIsoDep { apdu -> if (broken(apdu)) throw IOException("lost") else transport.transmit(apdu) })
        radio.cardOnEnable = tag
        radio.representOnIgnore = tag
    }

    /** Runs one request as the session does, answering the sheet with [pin] (null: the owner refuses). */
    private fun sign(request: PhoneSignerSignRequest, pin: String? = card.pin, from: PhoneSignerPeer = computer,
                     with: ComputerSigning = signing, remember: Boolean = false): Pair<Result<ByteArray>, List<PhoneSignerStage>> {
        val stages = Collections.synchronizedList(mutableListOf<PhoneSignerStage>())
        val job = scope.async { runCatching { with.sign(request, from) { stages += it } } }
        answer(job, pin, remember)
        awaitMain { job.isCompleted }
        return job.getCompleted() to stages.toList()
    }

    /** Answers the sheet from another thread, as the screen would, if one comes up before the job ends. */
    private fun answer(job: Deferred<*>, pin: String?, remember: Boolean = false) = Thread {
        while (!job.isCompleted) {
            val prompt = broker.pending.value
            if (prompt == null) { Thread.sleep(5); continue }
            prompts += prompt.request
            if (remember) assertTrue(prompt.rememberAvailable)
            prompt.answer(if (pin == null) ConsentResult.Cancelled else ConsentResult.Pin(pin.toCharArray()), rememberPin = remember,
                number = if (prompt.request.asksAccessNumber) TestCeiCard.ACCESS_NUMBER else null)
            return@Thread
        }
    }.apply { start() }

    private fun verified(result: Result<ByteArray>, request: PhoneSignerSignRequest) =
        PhoneSignerDigestPolicy.verify(result.getOrThrow(), request.digestInfo, card.certificate)

    private fun code(result: Result<ByteArray>) = (result.exceptionOrNull() as? PhoneSignerFailure)?.code

    // MARK: Over NFC, against the simulated card

    @Test fun overNfcTheCardIsPresentedForEachDocumentAndThePinIsTypedOnce() {
        nfc.resumed(activity)
        present()
        val first = request("1")
        val (signature, stages) = sign(first)
        assertTrue(verified(signature, first))
        assertEquals(listOf(PhoneSignerStage.WaitingForCard, PhoneSignerStage.Signing), stages)
        // The sheet named the computer, every document of the batch and the card's holder.
        assertEquals("Birou", prompts.single().requester)
        assertEquals(listOf("contract.pdf", "anexă.pdf"), prompts.single().documentNames)
        assertEquals("Ana Semnatar", prompts.single().certificate?.commonName)
        assertEquals(1, card.pinAttempts)
        assertEquals(1, card.signatures)

        // The second document of the batch: the card again, the sheet not.
        present()
        val second = request("2", index = 1)
        assertTrue(verified(sign(second).first, second))
        assertEquals(1, prompts.size)
        assertEquals(2, card.pinAttempts)
        assertEquals(2, card.signatures)
        assertEquals(listOf("contract.pdf for Birou", "anexă.pdf for Birou"), signedFor)
        assertNull(nfc.phase.value)
        assertFalse(busy)
        assertTrue(failures.isEmpty())
    }

    @Test fun anotherCardHeldToThePhoneNeverReceivesThePin() {
        nfc.resumed(activity)
        val other = TestEidCard("Altcineva")
        present(other)
        val (result, _) = sign(request("1"))
        assertTrue(result.exceptionOrNull() is CardError.CardChanged)
        assertEquals(0, other.pinAttempts)
        assertEquals(0, other.signatures)
        awaitMain { failures.isNotEmpty() }
        assertEquals(listOf("contract.pdf: CardChanged"), failures)
        // The batch is gone: the right card needs the sheet again.
        present()
        val again = request("2")
        assertTrue(verified(sign(again).first, again))
        assertEquals(2, prompts.size)
        assertTrue(wrongPins.isEmpty())
    }

    @Test fun aWrongPinIsTriedOnceAndForgotten() {
        nfc.resumed(activity)
        present()
        val (result, _) = sign(request("1"), pin = "000000")
        val error = result.exceptionOrNull() as CardError.WrongPin
        assertEquals(2, error.remaining)
        // One VERIFY reached the card; nothing was signed and nothing was tried again.
        assertEquals(1, card.pinAttempts)
        assertEquals(0, card.signatures)
        assertEquals(listOf(certificate.sha1Hex), wrongPins)
        assertTrue(signedFor.isEmpty())
        present()
        val next = request("2", index = 1)
        assertTrue(verified(sign(next).first, next))
        assertEquals(2, prompts.size)
    }

    @Test fun aLostConnectionIsReportedAndNothingIsRetried() {
        nfc.resumed(activity)
        // The card leaves the field at the PIN command.
        present(broken = { apdu -> (apdu[0].toInt() and 0x0C) == 0x0C && (apdu[1].toInt() and 0xFF) == 0x20 })
        val (result, stages) = sign(request("1"))
        assertEquals(PhoneSignerFailureCode.ConnectionLost, code(result))
        assertEquals(listOf(PhoneSignerStage.WaitingForCard, PhoneSignerStage.Signing), stages)
        assertEquals(0, card.signatures)
        assertEquals(1, synchronized(radio.calls) { radio.calls.count { it == "enable" } })
        assertNull(nfc.phase.value)
        // What the PIN command did on the card is not known: the batch and its PIN are dropped.
        present()
        val next = request("2")
        assertTrue(verified(sign(next).first, next))
        assertEquals(2, prompts.size)
    }

    @Test fun withoutACardOrWithNfcOffTheComputerIsTold() {
        val impatient = NfcSigningController(radio, app, scanTimeoutMs = 200)
        impatient.resumed(activity)
        val quick = signing(impatient)
        // Nobody holds a card to the phone.
        assertEquals(PhoneSignerFailureCode.Cancelled, code(sign(request("1"), with = quick).first))
        radio.enabled = false
        assertEquals(PhoneSignerFailureCode.NoCard, code(sign(request("2"), with = quick).first))
        assertEquals(2, prompts.size)
        assertEquals(0, card.pinAttempts)
        awaitMain { failures.size == 2 }
        assertEquals(listOf("contract.pdf: NfcScanTimeout", "contract.pdf: NfcUnavailable"), failures)
    }

    @Test fun aWithdrawnRequestClosesTheSheetOrTheScan() {
        nfc.resumed(activity)
        // Withdrawn while the sheet is up.
        val asking = scope.async { runCatching { signing.sign(request("1"), computer) {} } }
        awaitMain { broker.pending.value != null }
        asking.cancel()
        awaitMain { asking.isCompleted && broker.pending.value == null }
        assertTrue(asking.isCancelled)
        assertFalse(busy)

        // Withdrawn while the phone waits for the card.
        val stages = Collections.synchronizedList(mutableListOf<PhoneSignerStage>())
        val waiting = scope.async { runCatching { signing.sign(request("2"), computer) { stages += it } } }
        answer(waiting, card.pin)
        awaitMain { nfc.phase.value == NfcSigningController.Phase.Waiting }
        waiting.cancel()
        awaitMain { waiting.isCompleted && nfc.phase.value == null }
        assertEquals(listOf(PhoneSignerStage.WaitingForCard), stages)
        assertEquals(0, card.pinAttempts)
        assertFalse(busy)
        assertTrue(failures.isEmpty())
        // Its PIN is not kept for the batch.
        present()
        val next = request("3")
        assertTrue(verified(sign(next).first, next))
        assertEquals(2, prompts.size)
    }

    // MARK: In a reader

    @Test fun pairedComputerOffersRememberForExactVerifiedCardsAndBothTokenRoles() {
        val variants = listOf(certificate, certificate.copy(isEPass2003 = true), certificate.copy(isIDPrime = true),
            certificate.copy(isIDPrime = true, usesSignaturePin = true))
        for ((index, selected) in variants.withIndex()) {
            signing.card = { ComputerSigningCard(selected, "usb-1") }
            reader.credential = { it.copy(isEPass2003 = selected.isEPass2003, isIDPrime = selected.isIDPrime,
                usesSignaturePin = selected.usesSignaturePin) }
            val req = request("remember-$index", batch = "remember-$index", origin = "https://example.test")
            assertTrue(verified(sign(req, remember = true).first, req))
            val candidate = pinSaves.last()
            assertEquals(selected.pinAccountId, candidate.certificate.pinAccountId)
            assertTrue(candidate.approval(requireNotNull(selected.pinAccountId)))
            assertArrayEquals(card.pin.toCharArray(), candidate.pin)
        }
        assertEquals(4, pinSaves.size)
    }

    @Test fun pairedComputerFailuresAndDeclinesNeverPublishARememberedPin() {
        signing.card = { ComputerSigningCard(certificate, "usb-1") }
        for ((index, failure) in listOf(CardError.WrongPin(2), CardError.TokenPinOutcomeUnknown(), CardError.Cancelled()).withIndex()) {
            reader.failure = failure
            assertTrue(sign(request("failed-$index", batch = "failed-$index"), remember = true).first.isFailure)
            assertTrue(pinSaves.isEmpty())
        }
        reader.failure = null
        assertTrue(sign(request("declined"), pin = null, remember = true).first.isFailure)
        assertTrue(pinSaves.isEmpty())
    }

    @Test fun cancelledNonCooperativeComputerSignatureCannotPublishARememberedPin() {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val blockingReader = object : SigningService by reader {
            override fun signDigestInfo(digestInfo: ByteArray, documentName: String, consent: Consent, requester: String?,
                                        reader: String?, expectedCertificateSha1: String?, mpassLogin: Boolean): RawSignature {
                entered.countDown()
                assertTrue(release.await(5, TimeUnit.SECONDS))
                return this@ComputerSigningTest.reader.signDigestInfo(digestInfo, documentName, consent, requester, reader, expectedCertificateSha1)
            }
        }
        val made = ComputerSigning(broker, nfc, blockingReader, whileBusy = { it() }, isBusy = { false }, savePin = pinSaves::add)
        made.idle = { true }; made.card = { ComputerSigningCard(certificate, "usb-1") }
        val job = scope.async { made.sign(request("late"), computer) {} }
        answer(job, card.pin, remember = true)
        assertTrue(entered.await(5, TimeUnit.SECONDS))
        job.cancel(); release.countDown()
        awaitMain { job.isCompleted }
        assertTrue(pinSaves.isEmpty())
    }

    @Test fun safeNetAsksForEachDocumentAndChecksThePinRoleBeforeReleasingAPin() {
        val token = certificate.copy(isIDPrime = true, usesSignaturePin = true)
        signing.card = { ComputerSigningCard(token, "usb-1") }
        reader.credential = { it.copy(isIDPrime = true, usesSignaturePin = true) }
        for (index in 0..1) {
            val req = request("sign-$index", index)
            assertTrue(verified(sign(req).first, req))
            assertEquals(listOf(req.documents[index]), prompts[index].documentNames)
            assertTrue(prompts[index].certificate?.usesSignaturePin == true)
        }
        assertEquals(2, prompts.size)
        reader.credential = { it.copy(isIDPrime = true) }
        assertTrue(sign(request("changed")).first.exceptionOrNull() is CardError.CardChanged)
        assertEquals(2, reader.pins.size)
        assertTrue(wrongPins.isEmpty())
    }

    @Test fun safeNetRefusesNfcAndSha1BeforeAskingForAPin() {
        val token = certificate.copy(isIDPrime = true)
        signing.card = { ComputerSigningCard(token, null) }
        val req = request("one")
        assertEquals(PhoneSignerFailureCode.NoCard, code(sign(req).first))
        signing.card = { ComputerSigningCard(token, "usb-1") }
        val unsupported = PhoneSignerSignRequest("two", req.batch, 0, req.documents, null,
            req.certificateSHA256, XadesDigest.SHA1.digestInfo(byteArrayOf(1)))
        assertEquals(PhoneSignerFailureCode.InvalidRequest, code(sign(unsupported).first))
        // The signature-PIN role and other sites stay refused; the exact MPass login does not (test below).
        for ((origin, card) in listOf("https://mpass.gov.md" to token.copy(usesSignaturePin = true), "https://msign.gov.md" to token)) {
            signing.card = { ComputerSigningCard(card, "usb-1") }
            assertEquals(PhoneSignerFailureCode.InvalidRequest, code(sign(PhoneSignerSignRequest("three", req.batch, 0,
                req.documents.take(1), origin, req.certificateSHA256, XadesDigest.SHA1.digestInfo(byteArrayOf(1)))).first))
        }
        assertTrue(prompts.isEmpty())
        assertTrue(reader.calls.isEmpty())
        assertTrue(radio.calls.isEmpty())
    }

    @Test fun safeNetInTheReaderSignsTheExactMPassLoginForAComputer() {
        signing.card = { ComputerSigningCard(certificate.copy(isIDPrime = true), "usb-1") }
        reader.credential = { it.copy(isIDPrime = true) }
        val req = request("one")
        val login = PhoneSignerSignRequest("mpass", req.batch, 0, listOf("XAdES-T"), "https://mpass.gov.md",
            req.certificateSHA256, XadesDigest.SHA1.digestInfo(byteArrayOf(1)))
        assertTrue(login.isMPassLogin)
        assertTrue(verified(sign(login).first, login))
        assertEquals(1, prompts.size)
        assertEquals(listOf(true), reader.mpassLogins)
    }

    @Test fun inAReaderOneApprovalServesTheBatchUntilItEnds() {
        signing.card = { ComputerSigningCard(certificate, "usb-1") }
        val first = request("1", origin = "msign.gov.md")
        val (signature, stages) = sign(first)
        assertTrue(verified(signature, first))
        assertEquals(listOf(PhoneSignerStage.WaitingForCard, PhoneSignerStage.Signing), stages)
        // The origin a computer relays is named next to the computer.
        assertEquals("Birou · msign.gov.md", prompts.single().requester)
        assertEquals("contract.pdf|Birou|usb-1|${certificate.sha1Hex}", reader.calls.single())
        signing.forgetBatch("0".repeat(40))
        assertTrue(verified(sign(request("2", index = 1, origin = "msign.gov.md")).first, request("2", index = 1)))
        assertEquals(1, prompts.size)

        // Another batch, another computer with the same batch name, a long pause, leaving the screen: each asks again.
        sign(request("3", batch = "other"))
        assertEquals(2, prompts.size)
        sign(request("4", batch = "other"), from = TestComputer("Laptop").peer())
        assertEquals(3, prompts.size)
        clock += PhoneSigner.BATCH_IDLE_LIMIT_MS - 1
        sign(request("5", batch = "other"), from = PhoneSignerPeer(prompts.let { computer.key }, "Birou"))
        assertEquals(4, prompts.size)
        clock += PhoneSigner.BATCH_IDLE_LIMIT_MS
        sign(request("6", batch = "other"))
        assertEquals(5, prompts.size)
        sign(request("7", batch = "other"))
        assertEquals(5, prompts.size)
        signing.forgetBatch(certificate.sha1Hex)
        sign(request("8", batch = "other"))
        assertEquals(6, prompts.size)
        assertEquals(List(8) { card.pin }, reader.pins.toList())
    }

    @Test fun requestsThatCannotBeServedAreRefusedBeforeTheOwnerIsAsked() {
        signing.card = { ComputerSigningCard(certificate, "usb-1") }
        signing.idle = { false }
        assertEquals(PhoneSignerFailureCode.Busy, code(sign(request("1")).first))
        signing.idle = { true }
        busy = true
        assertEquals(PhoneSignerFailureCode.Busy, code(sign(request("2")).first))
        busy = false
        signing.card = { null }
        assertEquals(PhoneSignerFailureCode.NoCard, code(sign(request("3")).first))
        signing.card = { ComputerSigningCard(certificate.copy(der = null), "usb-1") }
        assertEquals(PhoneSignerFailureCode.NoCard, code(sign(request("4")).first))
        signing.card = { ComputerSigningCard(certificate, "usb-1") }
        // Built for another card than the one chosen here.
        assertEquals(PhoneSignerFailureCode.CardChanged, code(sign(request("5", card = TestEidCard("Altcineva").certificate)).first))
        assertTrue(prompts.isEmpty())
        assertTrue(reader.calls.isEmpty())

        // Another sheet is already up, for the app's own signing.
        val own = Thread { broker.obtainPin(PinRequest(null, listOf("local.pdf"), "PAdES-T", certificate)) }.apply { start() }
        awaitMain { broker.pending.value != null }
        val job = scope.async { runCatching { signing.sign(request("6"), computer) {} } }
        awaitMain { job.isCompleted }
        assertEquals(PhoneSignerFailureCode.Busy, code(job.getCompleted()))
        broker.cancelPending()
        own.join(5_000)
        assertTrue(failures.isEmpty())
    }

    @Test fun refusingTheSheetSignsNothing() {
        signing.card = { ComputerSigningCard(certificate, "usb-1") }
        val (result, stages) = sign(request("1"), pin = null)
        assertEquals(PhoneSignerFailureCode.Declined, code(result))
        assertTrue(stages.isEmpty())
        assertTrue(reader.calls.isEmpty())
        assertTrue(failures.isEmpty())
        assertFalse(busy)
    }

    @Test fun readerFailuresDropTheBatchAndASwappedCardGetsNoPin() {
        signing.card = { ComputerSigningCard(certificate, "usb-1") }
        val (wrong, _) = sign(request("1"), pin = "000000")
        assertEquals(2, (wrong.exceptionOrNull() as CardError.WrongPin).remaining)
        assertEquals(listOf(certificate.sha1Hex), wrongPins)

        // Another card is in the reader when the PIN would be handed over.
        reader.inserted = TestEidCard("Altcineva").certificate
        val (swapped, _) = sign(request("2"))
        assertTrue(swapped.exceptionOrNull() is CardError.CardChanged)
        assertEquals(listOf("000000"), reader.pins.toList())
        reader.inserted = card.certificate

        reader.failure = CardError.NoCard()
        assertTrue(sign(request("3")).first.exceptionOrNull() is CardError.NoCard)
        reader.failure = CardError.Cancelled()
        assertTrue(sign(request("4")).first.exceptionOrNull() is CardError.Cancelled)
        reader.failure = null
        assertEquals(4, prompts.size)
        awaitMain { failures.size == 3 }
        // A cancelled card step is silent; the others are shown.
        assertEquals(listOf("contract.pdf: WrongPin", "contract.pdf: CardChanged", "contract.pdf: NoCard"), failures)
        assertTrue(signedFor.isEmpty())
        val good = request("5")
        assertTrue(verified(sign(good).first, good))
        assertEquals(5, prompts.size)
    }

    // MARK: From the link to the card and back

    private fun ceiRequest(origin: String? = null): PhoneSignerSignRequest {
        val prefix = "3041300D060960864801650304020205000430".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        return PhoneSignerSignRequest("cei", "documents", 0, listOf("contract.pdf"), origin,
            PhoneSignerDigestPolicy.certificateHash(TestCeiCard.certificate), prefix + ByteArray(48) { it.toByte() })
    }

    @Test fun pairedCeiInReaderChecksTheProfileBeforeAskingForAPin() {
        val cei = TestCeiCard()
        val service = CardSigningService(TransportProvider { cei.local() }, MutableStateFlow(ReaderState.CardPresent("test")))
        val host = ComputerSigning(broker, nfc, service, whileBusy = { it() }, isBusy = { false })
        host.idle = { true }
        host.card = { ComputerSigningCard(CertificateSummary.eid(TestCeiCard.certificate), "test") }
        for (invalid in listOf(ceiRequest("https://example.org"), request("rsa", card = TestCeiCard.certificate))) {
            assertEquals(PhoneSignerFailureCode.InvalidRequest, code(sign(invalid, with = host).first))
        }
        assertTrue(prompts.isEmpty())
        assertEquals(0, cei.attempts)
        val ask = ceiRequest()
        val signature = sign(ask, TestCeiCard.PIN, with = host).first.getOrThrow()
        assertTrue(PhoneSignerDigestPolicy.verify(signature, ask.digestInfo, TestCeiCard.certificate))
        assertFalse(prompts.single().asksAccessNumber)
        assertEquals(1, cei.signatures)
    }

    @Test fun pairedCeiRemembersTheAccessNumberAndDropsItOnRejectionBeforeVerify() {
        val der = TestCeiCard.certificate
        val book = object : md.moldsign.app.nfc.AccessNumberBook {
            var saved: String? = null
            override fun number(certificate: ByteArray): String? {
                assertArrayEquals(der, certificate)
                return saved
            }
            override fun accepted(number: String, certificate: CertificateSummary) {
                assertArrayEquals(der, certificate.der)
                saved = number
            }
            override fun rejected(certificate: ByteArray) {
                assertArrayEquals(der, certificate)
                saved = null
            }
        }
        val host = ComputerSigning(broker, nfc, reader, whileBusy = { it() }, isBusy = { false }, numbers = book)
        host.idle = { true }
        host.card = { ComputerSigningCard(CertificateSummary.eid(der), null) }
        nfc.resumed(activity)
        fun tap(index: Int, names: List<String> = listOf("a.pdf", "b.pdf")): Pair<TestCeiCard, Result<ByteArray>> {
            val cei = TestCeiCard(contactless = true)
            val tag = FakeTag("cei", FakeIsoDep { cei.transmit(it) })
            radio.cardOnEnable = tag
            radio.representOnIgnore = tag
            val ask = PhoneSignerSignRequest("doc$index", "batch", index, names, null,
                PhoneSignerDigestPolicy.certificateHash(der), ceiRequest().digestInfo)
            return cei to sign(ask, TestCeiCard.PIN, with = host).first
        }
        tap(0).second.getOrThrow()
        assertEquals(TestCeiCard.ACCESS_NUMBER, book.saved)
        tap(1).second.getOrThrow()
        assertTrue(prompts.single().asksAccessNumber)
        // A completed batch and a changed list both require new approval.
        tap(0).second.getOrThrow()
        tap(1, listOf("a.pdf", "different.pdf")).second.getOrThrow()
        assertEquals(listOf(true, false, false), prompts.map { it.asksAccessNumber })
        book.saved = "999999"
        val (rejected, failure) = tap(0)
        assertTrue(failure.exceptionOrNull() is md.moldsign.core.RomanianCeiError.AccessNumberRejected)
        assertEquals(0, rejected.attempts)
        assertEquals(0, rejected.signatures)
        assertNull(book.saved)
    }

    @Test fun pairedImagesNeedSeparateApprovalAndNoSigningPin() {
        val cei = TestCeiCard(contactless = true)
        val der = TestCeiCard.certificate
        signing.card = { ComputerSigningCard(CertificateSummary.eid(der), null) }
        val store = PhoneSignerKeyStore(File(app.noBackupFilesDir, "cei-test").apply { deleteRecursively() }, TestSeal())
        val office = TestComputer("Birou")
        val identity = requireNotNull(store.identity())
        store.save(listOf(office.peer()))
        var link: FakeRadio? = null
        val phone = PhoneSignerPhone(store, scope, { "Pixel" }, { availability, accepted -> FakeRadio(availability, accepted).also { link = it } })
        phone.certificate = { der }
        phone.sign = signing::sign
        phone.setForeground(true)
        val payload = requireNotNull(md.moldsign.core.RomanianCEI.readImages(
            cei, "012345", CertificateSummary.eid(der), forPhone = true).phonePayload)
        val exchange = scope.async {
            val wire = link!!.connect()
            val handshake = office.handshake(identity.publicKey)
            wire.send(handshake.offer)
            val side = ComputerSide(wire, handshake.finish(wire.receive()))
            side.send(PhoneSignerMessage.Hello("Other", PhoneSigner.PROTOCOL_VERSION, ceiSigning = 1))
            assertTrue((side.next() as PhoneSignerMessage.Identity).supportsPreview)
            val hash = PhoneSignerDigestPolicy.certificateHash(der)
            side.send(PhoneSignerMessage.PreviewRequest("first", hash))
            assertTrue(side.answer() is PhoneSignerMessage.Failure)
            side.send(PhoneSignerMessage.PreviewRequest("second", hash))
            val bytes = java.io.ByteArrayOutputStream()
            while (bytes.size() < payload.size) {
                val part = side.next() as PhoneSignerMessage.PreviewChunk
                assertEquals(hash, part.certificateSHA256)
                assertEquals(bytes.size(), part.offset)
                assertEquals(payload.size, part.total)
                bytes.write(part.chunk)
            }
            bytes.toByteArray()
        }
        awaitMain { phone.preview.value != null }
        val first = requireNotNull(phone.preview.value)
        assertTrue(first.cei)
        assertEquals("Birou", first.computer)
        phone.cancelPreview(first)
        awaitMain { phone.preview.value != null && phone.preview.value !== first }
        requireNotNull(phone.preview.value).images.complete(payload)
        awaitMain { exchange.isCompleted }
        assertArrayEquals(payload, exchange.getCompleted())
        assertEquals(0, cei.attempts)
        assertTrue(prompts.isEmpty())
        phone.setForeground(false)
    }

    @Test fun pairedCeiOverNfcNeedsACapableComputerAndKeepsTheAccessNumberLocal() {
        val cei = TestCeiCard(contactless = true)
        val der = TestCeiCard.certificate
        signing.card = { ComputerSigningCard(CertificateSummary.eid(der), null) }
        val store = PhoneSignerKeyStore(File(app.noBackupFilesDir, "cei-test").apply { deleteRecursively() }, TestSeal())
        val office = TestComputer("Birou")
        val identity = requireNotNull(store.identity())
        store.save(listOf(office.peer()))
        var link: FakeRadio? = null
        val phone = PhoneSignerPhone(store, scope, { "Pixel" }, { availability, accepted -> FakeRadio(availability, accepted).also { link = it } })
        phone.certificate = { der }
        phone.sign = signing::sign
        phone.setForeground(true)
        nfc.resumed(activity)
        radio.cardOnEnable = FakeTag("cei", FakeIsoDep { cei.transmit(it) })
        val ask = ceiRequest()
        for (version in listOf(null, 1)) {
            val exchange = scope.async {
                val wire = link!!.connect()
                val handshake = office.handshake(identity.publicKey)
                wire.send(handshake.offer)
                val side = ComputerSide(wire, handshake.finish(wire.receive()))
                side.send(PhoneSignerMessage.Hello("Birou", PhoneSigner.PROTOCOL_VERSION, ceiSigning = version))
                val announced = side.next() as PhoneSignerMessage.Identity
                side.send(PhoneSignerMessage.Sign(ask))
                announced to side.answer(mutableListOf())
            }
            answer(exchange, TestCeiCard.PIN)
            awaitMain { exchange.isCompleted }
            val (announced, result) = exchange.getCompleted()
            if (version == null) {
                assertNull(announced.certificate)
                assertTrue(result is PhoneSignerMessage.Failure)
                assertTrue(prompts.isEmpty())
                assertEquals(0, cei.attempts)
                phone.setForeground(false)
                phone.setForeground(true)
            } else {
                assertArrayEquals(der, announced.certificate)
                assertTrue(announced.supportsPreview)
                val signed = result as PhoneSignerMessage.Signature
                assertTrue(PhoneSignerDigestPolicy.verify(signed.signature, ask.digestInfo, der))
                assertTrue(prompts.single().asksAccessNumber)
                assertEquals(1, cei.signatures)
            }
        }
        phone.setForeground(false)
    }

    @Test fun aComputersRequestTravelsFromTheLinkToTheCardAndBack() {
        val store = PhoneSignerKeyStore(File(app.noBackupFilesDir, "phone-signer-e2e").apply { deleteRecursively() }, TestSeal())
        val office = TestComputer("Birou")
        val identity = requireNotNull(store.identity())
        store.save(listOf(office.peer()))
        var link: FakeRadio? = null
        val phone = PhoneSignerPhone(store, scope, { "Pixel 8" }, { availability, accepted -> FakeRadio(availability, accepted).also { link = it } })
        phone.certificate = { card.certificate }
        phone.sign = signing::sign
        phone.setForeground(true)
        nfc.resumed(activity)
        present()

        val request = request("1")
        val stages = Collections.synchronizedList(mutableListOf<PhoneSignerStage>())
        val exchange = scope.async {
            val wire = link!!.connect()
            val handshake = office.handshake(identity.publicKey)
            wire.send(handshake.offer)
            val side = ComputerSide(wire, handshake.finish(wire.receive()))
            side.send(PhoneSignerMessage.Hello("Birou", PhoneSigner.PROTOCOL_VERSION))
            val announced = side.next() as PhoneSignerMessage.Identity
            side.send(PhoneSignerMessage.Sign(request))
            announced to side.answer(stages)
        }
        answer(exchange, card.pin)
        awaitMain { exchange.isCompleted }
        val (announced, answer) = exchange.getCompleted()
        assertArrayEquals(card.certificate, announced.certificate)
        assertEquals("Pixel 8", announced.name)
        val signed = answer as PhoneSignerMessage.Signature
        assertEquals("1", signed.id)
        assertArrayEquals(card.certificate, signed.certificate)
        assertTrue(PhoneSignerDigestPolicy.verify(signed.signature, request.digestInfo, card.certificate))
        assertEquals(listOf(PhoneSignerStage.WaitingForApproval, PhoneSignerStage.WaitingForCard, PhoneSignerStage.Signing), stages)
        assertEquals("Birou", prompts.single().requester)
        assertEquals(1, card.pinAttempts)
        assertEquals(listOf("contract.pdf for Birou"), signedFor)
        phone.setForeground(false)
    }
}
