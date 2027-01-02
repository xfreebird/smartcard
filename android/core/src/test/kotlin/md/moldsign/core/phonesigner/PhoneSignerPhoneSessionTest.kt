package md.moldsign.core.phonesigner

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import md.moldsign.core.CardError
import md.moldsign.core.DigestInfo
import md.moldsign.core.TestCertificates
import md.moldsign.core.TokenFamily
import md.moldsign.core.XadesDigest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature

/**
 * The phone's end of a link, driven by a computer that follows the contract (spec/phone-signer.md §4, §5):
 * who is answered, what is shown before the computer has proven itself, one request at a time, and that only
 * a signature that verifies leaves the phone.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class PhoneSignerPhoneSessionTest {
    private companion object {
        val card: KeyPair = KeyPairGenerator.getInstance("RSA").run { initialize(2048); generateKeyPair() }
        val certificate: ByteArray = TestCertificates.selfSigned(card, "Test Semnatar")
        val otherCertificate: ByteArray = TestCertificates.mdQSign

        fun cardSignature(digestInfo: ByteArray): ByteArray = Signature.getInstance("NONEwithRSA").run {
            initSign(card.private)
            update(digestInfo)
            sign()
        }
    }

    /** Two record links back to back; bytes cross in small pieces, as Bluetooth delivers them. */
    private class Wire {
        lateinit var phone: PhoneSignerRecordLink
        lateinit var computer: PhoneSignerRecordLink
        var beforeDelivery: suspend () -> Unit = {}

        init {
            phone = PhoneSignerRecordLink(write = { framed ->
                beforeDelivery()
                framed.asList().chunked(20).forEach { computer.received(it.toByteArray()) }
            },
                closing = { computer.close() })
            computer = PhoneSignerRecordLink(write = { framed -> framed.asList().chunked(20).forEach { phone.received(it.toByteArray()) } },
                closing = { phone.close() })
        }
    }

    /** One phone and the computer talking to it. */
    private inner class Scene(private val scope: TestScope) {
        val wire = Wire()
        val phoneIdentity = PhoneSignerIdentityKey()
        val computerIdentity = PhoneSignerECKey.generate()
        val computer = PhoneSignerPeer(computerIdentity.publicPoint, "Birou", pairedAt = 1)

        var cardCertificate: ByteArray? = certificate
        var hub: (suspend (PhoneSignerPeer) -> String)? = null
        var preview: (suspend (ByteArray, PhoneSignerPeer) -> ByteArray)? = null
        var token: TokenFamily? = null
        var signer: suspend (PhoneSignerSignRequest, PhoneSignerPeer, (PhoneSignerStage) -> Unit) -> ByteArray =
            { request, _, progress -> progress(PhoneSignerStage.WaitingForCard); cardSignature(request.digestInfo) }
        var codes: suspend (PhoneSignerPeer, Int?) -> String? = { _, _ -> null }
        val asked = mutableListOf<Pair<String, Int?>>()
        val stored = mutableListOf<PhoneSignerPeer>()
        val connections = mutableListOf<String?>()
        val cardChanges = MutableSharedFlow<Unit>(extraBufferCapacity = 4)
        lateinit var channel: PhoneSignerChannel
        lateinit var serving: Deferred<Result<Unit>>

        fun serve(computers: List<PhoneSignerPeer> = listOf(computer), pairing: PhoneSignerPairingOffer? = null) {
            val host = PhoneSignerPhoneHost(
                phoneName = "Pixel 8",
                certificate = { cardCertificate }, tokenFamily = { token },
                sign = { request, peer, progress -> signer(request, peer, progress) },
                pairingCode = { peer, left -> asked += peer.name to left; codes(peer, left) },
                paired = { stored += it },
                connected = { connections += it?.name },
                identityChanges = cardChanges, sharePreview = preview, hubLogin = hub)
            // In the background scope: a test may end with the link still open.
            serving = scope.backgroundScope.async {
                try {
                    Result.success(PhoneSignerPhoneSession.serve(wire.phone, phoneIdentity, computers, pairing, host))
                } catch (error: Exception) {
                    Result.failure(error)
                }
            }
        }

        /** Opens a session as the paired computer and reads the phone's identity. */
        suspend fun connect(identity: PhoneSignerECKey = computerIdentity): PhoneSignerMessage.Identity {
            val handshake = TestComputerHandshake(identity, phoneIdentity.publicKey)
            wire.computer.send(handshake.offer)
            channel = handshake.finish(wire.computer.receive())
            return hello()
        }

        suspend fun hello(version: Int = 1): PhoneSignerMessage.Identity {
            send(PhoneSignerMessage.Hello("Birou nou", version))
            return next() as PhoneSignerMessage.Identity
        }

        suspend fun send(message: PhoneSignerMessage) = wire.computer.send(channel.seal(message))

        suspend fun next(): PhoneSignerMessage = channel.open(wire.computer.receive())

        fun request(id: String, digestInfo: ByteArray = DigestInfo.sha256(id.toByteArray()), index: Int = 0,
                    certificateDer: ByteArray = certificate) =
            PhoneSignerSignRequest(id, "batch", index, listOf("contract.pdf", "anexă.pdf"), null,
                PhoneSignerDigestPolicy.certificateHash(certificateDer), digestInfo)

        suspend fun failureOf(request: PhoneSignerSignRequest): PhoneSignerFailure {
            send(PhoneSignerMessage.Sign(request))
            while (true) {
                val message = next()
                if (message is PhoneSignerMessage.Failure) { assertEquals(request.id, message.id); return message.failure }
                assertTrue(message is PhoneSignerMessage.Progress)
            }
        }

        suspend fun closed(): Boolean = try { wire.computer.receive(); false } catch (_: PhoneSignerLinkClosed) { true }
    }

    private fun scene(block: suspend Scene.(TestScope) -> Unit) = runTest { Scene(this).block(this) }

    @Test
    fun hubLoginUsesOnlyThePairedNameAndAnOfficialDestination() = scene {
        cardCertificate = null
        val id = java.util.UUID.randomUUID().toString()
        var url = "https://example.org/"
        hub = { peer -> assertEquals("Birou", peer.name); url }
        signer = { _, _, _ -> error("HUB never signs a document") }
        serve()
        assertTrue(connect().supportsHUB)
        send(PhoneSignerMessage.HubLogin(id))
        assertEquals(PhoneSignerFailureCode.InvalidRequest, (next() as PhoneSignerMessage.Failure).failure.code)
        url = "https://hub.mai.gov.ro/return"
        send(PhoneSignerMessage.HubLogin(id))
        val answer = next() as PhoneSignerMessage.HubRedirect
        assertEquals(id, answer.id)
        assertEquals(url, answer.destination)
    }

    @Test
    fun previewIsAnIndependentApprovedTransferForThePairedComputer() = scene {
        val payload = ByteArray(2 * PhoneSigner.PREVIEW_CHUNK_BYTES + 3) { -1 }
        val hash = PhoneSignerDigestPolicy.certificateHash(certificate)
        var prompts = 0
        preview = { der, peer ->
            assertArrayEquals(certificate, der)
            assertEquals("Birou", peer.name) // the computer's hello says "Birou nou"
            prompts++
            payload
        }
        serve()
        assertTrue(connect().supportsPreview)
        send(PhoneSignerMessage.Sign(request("sign")))
        var answer = next()
        while (answer is PhoneSignerMessage.Progress) answer = next()
        assertTrue(answer is PhoneSignerMessage.Signature)
        assertEquals(0, prompts)
        signer = { _, _, _ -> error("Preview must not invoke signing") }
        send(PhoneSignerMessage.PreviewRequest("preview", hash))
        var offset = 0
        while (offset < payload.size) {
            val part = next() as PhoneSignerMessage.PreviewChunk
            assertEquals("preview", part.id)
            assertEquals(hash, part.certificateSHA256)
            assertEquals(offset, part.offset)
            assertEquals(payload.size, part.total)
            assertArrayEquals(payload.copyOfRange(offset, offset + part.chunk.size), part.chunk)
            offset += part.chunk.size
        }
        assertEquals(1, prompts)
    }

    @Test
    fun cancellationOnASlowLinkStopsAfterTheOneChunkInFlight() = scene { scope ->
        preview = { _, _ -> ByteArray(PhoneSigner.MAX_PREVIEW_BYTES) }
        serve()
        connect()
        val sending = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        wire.beforeDelivery = { sending.complete(Unit); release.await() }
        send(PhoneSignerMessage.PreviewRequest("p", PhoneSignerDigestPolicy.certificateHash(certificate)))
        sending.await()
        send(PhoneSignerMessage.Cancel("p"))
        scope.runCurrent()
        release.complete(Unit)
        assertEquals(0, (next() as PhoneSignerMessage.PreviewChunk).offset)
        assertEquals(PhoneSignerFailureCode.Cancelled, (next() as PhoneSignerMessage.Failure).failure.code)
        assertTrue(hello().supportsPreview)
    }

    @Test
    fun previewRequiresSupportAndCannotBeEnabledByTheComputer() = scene {
        serve()
        assertFalse(connect().supportsPreview)
        send(PhoneSignerMessage.PreviewRequest("p", PhoneSignerDigestPolicy.certificateHash(certificate)))
        assertEquals(PhoneSignerFailureCode.Unsupported, (next() as PhoneSignerMessage.Failure).failure.code)
    }

    @Test
    fun previewRefusesMismatchesBeforeAndAfterApprovalAndRejectsOversizedData() = scene {
        var prompts = 0
        preview = { _, _ ->
            when (++prompts) {
                1 -> throw PhoneSignerFailure(PhoneSignerFailureCode.Declined)
                2 -> ByteArray(PhoneSigner.MAX_PREVIEW_BYTES + 1)
                else -> { cardCertificate = otherCertificate; byteArrayOf(1) }
            }
        }
        serve()
        connect()
        suspend fun attempt(der: ByteArray = certificate): PhoneSignerFailureCode {
            send(PhoneSignerMessage.PreviewRequest("p", PhoneSignerDigestPolicy.certificateHash(der)))
            return (next() as PhoneSignerMessage.Failure).failure.code
        }
        assertEquals(PhoneSignerFailureCode.CardChanged, attempt(otherCertificate))
        assertEquals(0, prompts)
        assertEquals(PhoneSignerFailureCode.Declined, attempt())
        assertEquals(PhoneSignerFailureCode.InvalidRequest, attempt())
        assertEquals(PhoneSignerFailureCode.CardChanged, attempt())
    }

    @Test
    fun previewAndSignatureShareOneSlotAndPreviewIsWithdrawnOnTimeoutOrCardChange() = scene { scope ->
        var withdrawn = 0
        preview = { _, _ -> try { awaitCancellation() } finally { withdrawn++ } }
        serve()
        connect()
        val request = PhoneSignerMessage.PreviewRequest("p", PhoneSignerDigestPolicy.certificateHash(certificate))
        send(request)
        assertEquals(PhoneSignerFailureCode.Busy, failureOf(request("sign")).code)
        send(PhoneSignerMessage.Cancel("p"))
        assertEquals(PhoneSignerFailureCode.Cancelled, (next() as PhoneSignerMessage.Failure).failure.code)
        send(request)
        assertEquals(PhoneSignerFailureCode.Cancelled, (next() as PhoneSignerMessage.Failure).failure.code)
        assertEquals(PhoneSigner.PREVIEW_TIMEOUT_MS, scope.currentTime)
        send(request)
        scope.runCurrent()
        cardCertificate = null
        cardChanges.emit(Unit)
        val events = listOf(next(), next())
        assertNull(events.filterIsInstance<PhoneSignerMessage.Identity>().single().certificate)
        assertEquals(PhoneSignerFailureCode.CardChanged, events.filterIsInstance<PhoneSignerMessage.Failure>().single().failure.code)
        assertEquals(3, withdrawn)
    }

    @Test
    fun aPairedComputerGetsTheCardAndASignatureThatVerifies() = scene {
        var seen: Pair<PhoneSignerSignRequest, PhoneSignerPeer>? = null
        signer = { request, peer, progress ->
            seen = request to peer
            progress(PhoneSignerStage.WaitingForCard)
            progress(PhoneSignerStage.Signing)
            cardSignature(request.digestInfo)
        }
        serve()
        val identity = connect()
        assertArrayEquals(certificate, identity.certificate)
        assertEquals("Pixel 8", identity.name)
        // The computer proved its key; the phone shows the name it now announces.
        assertEquals(listOf<String?>("Birou nou"), connections)

        for ((id, digestInfo) in listOf("1" to DigestInfo.sha256("a".toByteArray()), "2" to XadesDigest.SHA1.digestInfo("b".toByteArray()))) {
            send(PhoneSignerMessage.Sign(request(id, digestInfo, index = 1)))
            val stages = mutableListOf<PhoneSignerStage>()
            var message = next()
            while (message is PhoneSignerMessage.Progress) { assertEquals(id, message.id); stages += message.stage; message = next() }
            assertEquals(listOf(PhoneSignerStage.WaitingForApproval, PhoneSignerStage.WaitingForCard, PhoneSignerStage.Signing), stages)
            val signed = message as PhoneSignerMessage.Signature
            assertEquals(id, signed.id)
            assertArrayEquals(certificate, signed.certificate)
            assertTrue(PhoneSignerDigestPolicy.verify(signed.signature, digestInfo, certificate))
        }
        assertEquals(listOf("contract.pdf", "anexă.pdf"), seen!!.first.documents)
        assertEquals("Birou nou", seen!!.second.name)
        assertArrayEquals(computer.key, seen!!.second.key)

        wire.computer.close()
        assertTrue(serving.await().isSuccess)
        assertEquals(listOf("Birou nou", null), connections)
    }

    @Test
    fun oneRequestAtATimeAndCancellingWithdrawsIt() = scene { scope ->
        val gate = CompletableDeferred<Unit>()
        var withdrawn = false
        signer = { request, _, progress ->
            progress(PhoneSignerStage.WaitingForCard)
            if (request.id == "1") try { gate.await() } finally { withdrawn = true }
            cardSignature(request.digestInfo)
        }
        serve()
        connect()
        send(PhoneSignerMessage.Sign(request("1")))
        assertEquals(PhoneSignerStage.WaitingForApproval, (next() as PhoneSignerMessage.Progress).stage)
        assertEquals(PhoneSignerStage.WaitingForCard, (next() as PhoneSignerMessage.Progress).stage)

        assertEquals(PhoneSignerFailureCode.Busy, failureOf(request("2")).code)
        // Cancelling something else leaves the request alone.
        send(PhoneSignerMessage.Cancel("2"))
        scope.runCurrent()
        assertFalse(withdrawn)
        send(PhoneSignerMessage.Cancel("1"))
        val cancelled = next() as PhoneSignerMessage.Failure
        assertEquals("1", cancelled.id)
        assertEquals(PhoneSignerFailureCode.Cancelled, cancelled.failure.code)
        assertTrue(withdrawn)

        // The phone is free again.
        send(PhoneSignerMessage.Sign(request("3")))
        var message = next()
        while (message is PhoneSignerMessage.Progress) message = next()
        assertEquals("3", (message as PhoneSignerMessage.Signature).id)
    }

    @Test
    fun requestsOutsideTheContractOrForAnotherCardNeverReachTheOwner() = scene {
        var asked = 0
        signer = { request, _, _ -> asked++; cardSignature(request.digestInfo) }
        serve()
        connect()
        // The index points outside the listed documents.
        assertEquals(PhoneSignerFailureCode.InvalidRequest, failureOf(request("1", index = 7)).code)
        // Built for another card than the one this phone signs with.
        assertEquals(PhoneSignerFailureCode.CardChanged, failureOf(request("2", certificateDer = otherCertificate)).code)
        cardCertificate = null
        assertEquals(PhoneSignerFailureCode.NoCard, failureOf(request("3")).code)
        assertEquals(0, asked)
        cardCertificate = certificate
        // A raw block instead of a DigestInfo would turn the signing key into a decryption oracle.
        assertEquals(PhoneSignerFailureCode.InvalidRequest, failureOf(request("4", digestInfo = ByteArray(256))).code)
        assertEquals(PhoneSignerFailureCode.InvalidRequest,
            failureOf(request("5", digestInfo = DigestInfo.sha256("x".toByteArray()).copyOf(50))).code)
        assertEquals(0, asked)
        // A message that is not part of the contract ends the link.
        wire.computer.send(channel.seal("{\"type\":\"sign\"}".toByteArray()))
        assertTrue(closed())
        assertTrue(serving.await().exceptionOrNull() is PhoneSignerMessageException)
        assertEquals(listOf("Birou nou", null), connections)
    }

    @Test
    fun cardFailuresAreReportedAndABadSignatureNeverLeavesThePhone() = scene {
        val outcomes = ArrayDeque<() -> ByteArray>()
        signer = { request, _, _ -> if (outcomes.isEmpty()) cardSignature(request.digestInfo) else outcomes.removeFirst()() }
        serve()
        connect()
        outcomes += { throw CardError.WrongPin(2) }
        failureOf(request("1")).let { assertEquals(PhoneSignerFailureCode.WrongPin, it.code); assertEquals(2, it.attemptsLeft) }
        val expected = listOf<Pair<() -> ByteArray, PhoneSignerFailureCode>>(
            { throw CardError.PinBlocked() } to PhoneSignerFailureCode.PinBlocked,
            { throw CardError.CardChanged("a", "b") } to PhoneSignerFailureCode.CardChanged,
            { throw CardError.NoReader() } to PhoneSignerFailureCode.NoCard,
            { throw CardError.NoCard() } to PhoneSignerFailureCode.NoCard,
            { throw CardError.CardNotResponding() } to PhoneSignerFailureCode.ConnectionLost,
            { throw CardError.Cancelled() } to PhoneSignerFailureCode.Cancelled,
            { throw CardError.CardStateStuck() } to PhoneSignerFailureCode.CardError,
            { throw IllegalStateException("anything else") } to PhoneSignerFailureCode.CardError,
            { throw PhoneSignerFailure(PhoneSignerFailureCode.Declined) } to PhoneSignerFailureCode.Declined,
            // Bytes that are not this card's signature of this digest.
            { ByteArray(256) { 1 } } to PhoneSignerFailureCode.CardError,
            { cardSignature(DigestInfo.sha256("another document".toByteArray())) } to PhoneSignerFailureCode.CardError)
        expected.forEachIndexed { index, (outcome, code) ->
            outcomes += outcome
            failureOf(request("f$index")).let { assertEquals("f$index", code, it.code); assertNull(it.attemptsLeft) }
        }
        // The link survives every failure.
        send(PhoneSignerMessage.Sign(request("last")))
        var message = next()
        while (message is PhoneSignerMessage.Progress) message = next()
        assertEquals("last", (message as PhoneSignerMessage.Signature).id)
    }

    @Test
    fun computersThisPhoneDoesNotKnowAreToldToLeave() = scene {
        serve()
        val stranger = TestComputerHandshake(PhoneSignerECKey.generate(), phoneIdentity.publicKey)
        wire.computer.send(stranger.offer)
        assertArrayEquals(byteArrayOf(PhoneSignerRecordType.REJECT), wire.computer.receive())
        assertTrue(closed())
        val failure = serving.await().exceptionOrNull() as PhoneSignerHandshakeException
        assertEquals(PhoneSignerHandshakeFailure.UnknownPeer, failure.failure)
        assertTrue(connections.isEmpty())
    }

    @Test
    fun aPairingOfferWithoutAScannedCodeIsRefused() = scene {
        serve()
        wire.computer.send(TestComputerPairing(computerIdentity, "Birou").offer)
        assertArrayEquals(byteArrayOf(PhoneSignerRecordType.REJECT), wire.computer.receive())
        assertEquals(PhoneSignerHandshakeFailure.UnknownPeer, (serving.await().exceptionOrNull() as PhoneSignerHandshakeException).failure)
        assertTrue(asked.isEmpty())
    }

    @Test
    fun aRecordThatIsNoHandshakeIsRefused() = scene {
        serve()
        wire.computer.send(byteArrayOf(0x20, 1, 2, 3))
        assertArrayEquals(byteArrayOf(PhoneSignerRecordType.REJECT), wire.computer.receive())
        assertEquals(PhoneSignerHandshakeFailure.Malformed, (serving.await().exceptionOrNull() as PhoneSignerHandshakeException).failure)
    }

    @Test
    fun aSilentComputerIsDroppedAfterTheHandshakeTimeout() = scene { scope ->
        serve()
        assertTrue(closed())
        assertEquals(PhoneSigner.HANDSHAKE_TIMEOUT_MS, scope.currentTime)
        assertTrue(serving.await().isSuccess)
    }

    @Test
    fun nothingIsShownOrSignedBeforeTheComputerProvesItsKey() = scene {
        var asked = 0
        signer = { request, _, _ -> asked++; cardSignature(request.digestInfo) }
        serve()
        val handshake = TestComputerHandshake(computerIdentity, phoneIdentity.publicKey)
        wire.computer.send(handshake.offer)
        channel = handshake.finish(wire.computer.receive())
        // The answer alone proves nothing about the computer: no status line yet.
        assertTrue(connections.isEmpty())
        send(PhoneSignerMessage.Sign(request("1")))
        assertTrue(closed())
        assertEquals(PhoneSignerHandshakeFailure.Malformed, (serving.await().exceptionOrNull() as PhoneSignerHandshakeException).failure)
        assertEquals(0, asked)
        assertTrue(connections.isEmpty())
    }

    @Test
    fun aRecordedSessionCannotBeReplayedAgainstThePhone() = scene {
        serve()
        val handshake = TestComputerHandshake(computerIdentity, phoneIdentity.publicKey)
        wire.computer.send(handshake.offer)
        handshake.finish(wire.computer.receive())
        // A record sealed for another session (other fresh keys) does not open in this one.
        val other = TestComputerHandshake(computerIdentity, phoneIdentity.publicKey)
        val elsewhere = PhoneSignerPhoneHandshake.answer(other.offer, phoneIdentity, listOf(computer.key))
        wire.computer.send(other.finish(elsewhere.answer).seal(PhoneSignerMessage.Hello("Birou", 1)))
        assertTrue(closed())
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed,
            (serving.await().exceptionOrNull() as PhoneSignerHandshakeException).failure)
        assertTrue(connections.isEmpty())
    }

    @Test
    fun anotherProtocolVersionIsRefusedPolitely() = scene {
        serve()
        val handshake = TestComputerHandshake(computerIdentity, phoneIdentity.publicKey)
        wire.computer.send(handshake.offer)
        channel = handshake.finish(wire.computer.receive())
        send(PhoneSignerMessage.Hello("Birou", 2))
        val refused = next() as PhoneSignerMessage.Failure
        assertEquals("hello", refused.id)
        assertEquals(PhoneSignerFailureCode.Unsupported, refused.failure.code)
        assertTrue(closed())
        assertTrue(serving.await().isSuccess)
        assertTrue(connections.isEmpty())
    }

    @Test
    fun aTokenIsAnnouncedAsOneAndOffersNoPreview() = scene { scope ->
        preview = { _, _ -> ByteArray(1) }
        token = TokenFamily.EPASS2003
        serve()
        connect().let { assertEquals(TokenFamily.EPASS2003, it.token); assertFalse(it.supportsPreview) }
        scope.runCurrent()
        token = null
        cardCertificate = otherCertificate
        cardChanges.emit(Unit)
        (next() as PhoneSignerMessage.Identity).let { assertNull(it.token); assertTrue(it.supportsPreview) }
        wire.computer.close()
        assertTrue(serving.await().isSuccess)
    }

    @Test
    fun aCardChangeIsAnnouncedOverTheOpenLink() = scene { scope ->
        serve()
        assertArrayEquals(certificate, connect().certificate)
        scope.runCurrent()
        cardCertificate = otherCertificate
        cardChanges.emit(Unit)
        assertArrayEquals(otherCertificate, (next() as PhoneSignerMessage.Identity).certificate)
        cardCertificate = null
        cardChanges.emit(Unit)
        assertNull((next() as PhoneSignerMessage.Identity).certificate)
        // A second hello is answered again and does not start a second announcer.
        assertNull(hello().certificate)
        cardCertificate = certificate
        cardChanges.emit(Unit)
        assertArrayEquals(certificate, (next() as PhoneSignerMessage.Identity).certificate)
        wire.computer.close()
        assertTrue(serving.await().isSuccess)
        assertEquals(listOf("Birou nou", "Birou nou", null), connections)
    }

    @Test
    fun aRequestStillRunningWhenTheComputerLeavesIsWithdrawn() = scene {
        var withdrawn = false
        signer = { _, _, _ -> try { awaitCancellation() } finally { withdrawn = true } }
        serve()
        connect()
        send(PhoneSignerMessage.Sign(request("1")))
        assertEquals(PhoneSignerStage.WaitingForApproval, (next() as PhoneSignerMessage.Progress).stage)
        wire.computer.close()
        assertTrue(serving.await().isSuccess)
        assertTrue(withdrawn)
    }

    // MARK: Pairing

    private suspend fun Scene.startPairing(): Pair<TestComputerPairing, TestComputerPairing.Answer> {
        val pairing = TestComputerPairing(computerIdentity, "Birou – Ștefan")
        serve(computers = emptyList(), pairing = PhoneSignerPairingOffer.parse(pairing.url)!!)
        wire.computer.send(pairing.offer)
        val answer = pairing.finish(wire.computer.receive())
        assertArrayEquals(phoneIdentity.publicKey, answer.phoneKey)
        assertEquals("Pixel 8", answer.phoneName)
        channel = answer.channel
        return pairing to answer
    }

    @Test
    fun pairingAsksForTheCodeTheComputerShowsAndStoresItOnlyThen() = scene {
        val typed = ArrayDeque<String>()
        codes = { _, _ -> typed.removeFirst() }
        val (pairing, answer) = startPairing()
        val wrong = if (answer.code == "000000") "000001" else "000000"
        typed += listOf(wrong, answer.code)

        // Nothing is asked before the computer says that it shows the code.
        assertTrue(asked.isEmpty())
        send(PhoneSignerMessage.Pair("Birou nou"))
        assertEquals(wrong, (next() as PhoneSignerMessage.PairingCode).code)
        send(PhoneSignerMessage.Failure("pair", PhoneSignerFailure(PhoneSignerFailureCode.WrongCode, 2)))
        assertEquals(answer.code, (next() as PhoneSignerMessage.PairingCode).code)
        assertTrue(stored.isEmpty())
        send(PhoneSignerMessage.Paired(pairing.nonce))
        assertNull((next() as PhoneSignerMessage.Paired).nonce)

        assertEquals(listOf("Birou nou" to null, "Birou nou" to 2), asked)
        assertEquals(1, stored.size)
        assertArrayEquals(computerIdentity.publicPoint, stored[0].key)
        assertEquals("Birou nou", stored[0].name)
        // The same link goes on as a session.
        assertTrue(connections.isEmpty())
        assertArrayEquals(certificate, hello().certificate)
        assertEquals(listOf<String?>("Birou nou"), connections)
        send(PhoneSignerMessage.Sign(request("1")))
        var message = next()
        while (message is PhoneSignerMessage.Progress) message = next()
        assertTrue(message is PhoneSignerMessage.Signature)
    }

    @Test
    fun aComputerThatDidNotCommitToTheCodeIsNotStored() = scene {
        val (_, answer) = startPairing()
        codes = { _, _ -> answer.code }
        send(PhoneSignerMessage.Pair("Birou"))
        assertEquals(answer.code, (next() as PhoneSignerMessage.PairingCode).code)
        // The digits are right, but the nonce is not the one fixed in the offer.
        send(PhoneSignerMessage.Paired(ByteArray(16) { 9 }))
        assertTrue(closed())
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed,
            (serving.await().exceptionOrNull() as PhoneSignerHandshakeException).failure)
        assertTrue(stored.isEmpty())
    }

    @Test
    fun givingUpOrUsingUpTheTriesEndsPairingWithoutStoringAnything() {
        scene {
            startPairing()
            send(PhoneSignerMessage.Pair("Birou"))
            val gaveUp = next() as PhoneSignerMessage.Failure
            assertEquals("pair", gaveUp.id)
            assertEquals(PhoneSignerFailureCode.Cancelled, gaveUp.failure.code)
            assertTrue(closed())
            assertTrue(serving.await().isSuccess)
            assertTrue(stored.isEmpty())
        }
        scene {
            codes = { _, left -> if (left == 0) null else "123456" }
            startPairing()
            send(PhoneSignerMessage.Pair("Birou"))
            assertTrue(next() is PhoneSignerMessage.PairingCode)
            send(PhoneSignerMessage.Failure("pair", PhoneSignerFailure(PhoneSignerFailureCode.WrongCode, 0)))
            assertTrue(closed())
            assertTrue(serving.await().isSuccess)
            // The owner is shown that the tries are used up.
            assertEquals(listOf("Birou" to null, "Birou" to 0), asked)
            assertTrue(stored.isEmpty())
        }
    }

    @Test
    fun pairingStepsOutOfOrderEndTheLink() {
        // Something else than "pair" first.
        scene {
            startPairing()
            send(PhoneSignerMessage.Hello("Birou", 1))
            assertTrue(closed())
            assertEquals(PhoneSignerHandshakeFailure.Malformed, (serving.await().exceptionOrNull() as PhoneSignerHandshakeException).failure)
            assertTrue(asked.isEmpty())
        }
        // An answer to the code that is neither "paired" with a nonce nor "wrong code".
        scene {
            codes = { _, _ -> "123456" }
            startPairing()
            send(PhoneSignerMessage.Pair("Birou"))
            assertTrue(next() is PhoneSignerMessage.PairingCode)
            send(PhoneSignerMessage.Paired(null))
            assertTrue(closed())
            assertEquals(PhoneSignerHandshakeFailure.Malformed, (serving.await().exceptionOrNull() as PhoneSignerHandshakeException).failure)
            assertTrue(stored.isEmpty())
        }
        // The computer says nothing after the code: the phone does not wait for ever.
        scene { scope ->
            codes = { _, _ -> "123456" }
            startPairing()
            send(PhoneSignerMessage.Pair("Birou"))
            assertTrue(next() is PhoneSignerMessage.PairingCode)
            val before = scope.currentTime
            assertTrue(closed())
            assertEquals(PhoneSigner.HANDSHAKE_TIMEOUT_MS, scope.currentTime - before)
            assertTrue(serving.await().isSuccess)
        }
    }

    @Test
    fun theCodeEntryStopsWhenTheComputerGoesAway() {
        scene { scope ->
            var cancelled = false
            codes = { _, _ -> try { awaitCancellation() } finally { cancelled = true } }
            startPairing()
            send(PhoneSignerMessage.Pair("Birou"))
            scope.runCurrent()
            assertEquals(listOf("Birou" to null), asked)
            wire.computer.close()
            assertTrue(serving.await().isSuccess)
            assertTrue(cancelled)
            assertTrue(stored.isEmpty())
        }
        // A record while the owner types is not part of the contract either.
        scene { scope ->
            var cancelled = false
            codes = { _, _ -> try { awaitCancellation() } finally { cancelled = true } }
            startPairing()
            send(PhoneSignerMessage.Pair("Birou"))
            scope.runCurrent()
            send(PhoneSignerMessage.Paired(ByteArray(16)))
            assertTrue(closed())
            assertTrue(serving.await().isSuccess)
            assertTrue(cancelled)
            assertTrue(stored.isEmpty())
        }
    }

    @Test
    fun aLinkDeliversWholeRecordsInOrderAndEndsOnce() = runTest {
        val written = mutableListOf<ByteArray>()
        var closings = 0
        val link = PhoneSignerRecordLink(write = { written += it }, closing = { closings++ })
        assertTrue(link.isOpen)
        link.send(byteArrayOf(1, 2, 3))
        assertEquals("0003010203", written.single().lowerHex())
        link.received(byteArrayOf(0, 2, 7))
        link.received(byteArrayOf(8, 0, 1, 9))
        link.close()
        link.close()
        assertEquals(1, closings)
        assertFalse(link.isOpen)
        // Records that arrived before the end are still delivered; bytes after it are ignored.
        link.received(byteArrayOf(0, 1, 5))
        assertEquals("0708", link.receive().lowerHex())
        assertEquals("09", link.receive().lowerHex())
        try { link.receive(); fail("closed") } catch (_: PhoneSignerLinkClosed) {}
        try { link.send(byteArrayOf(1)); fail("closed") } catch (_: PhoneSignerLinkClosed) {}

        // A length outside the contract ends the link: nothing after it can be trusted to line up.
        val broken = PhoneSignerRecordLink(write = {})
        broken.received(byteArrayOf(0, 0, 1))
        assertFalse(broken.isOpen)
        try { broken.receive(); fail("closed") } catch (_: PhoneSignerLinkClosed) {}
    }
}
