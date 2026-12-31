package md.moldsign.core.phonesigner

import md.moldsign.core.DigestInfo
import md.moldsign.core.MiniJson
import md.moldsign.core.TokenFamily
import md.moldsign.core.XadesDigest
import md.moldsign.core.hex
import md.moldsign.core.list
import md.moldsign.core.obj
import md.moldsign.core.str
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

/**
 * spec/vectors/phone-signer.json (PS-11): the Kotlin port must produce the bytes of the Swift reference for
 * the phone's half of the handshakes, the connection code, channel records and messages.
 */
class PhoneSignerVectorTest {
    private val root = PhoneSignerVectors.root
    private val phoneIdentity get() = PhoneSignerIdentityKey(PhoneSignerVectors.key("phoneIdentity"))
    private val computerKey get() = PhoneSignerVectors.key("computerIdentity").publicPoint

    private fun failure(block: () -> Unit): PhoneSignerHandshakeFailure =
        assertThrows(PhoneSignerHandshakeException::class.java) { block() }.failure

    @Test
    fun compressedPointsAndKeyAgreementMatch() {
        for (name in listOf("computerIdentity", "phoneIdentity", "computerEphemeral", "phoneEphemeral")) {
            val point = root.obj("keys").obj(name).hex("public")
            assertArrayEquals(point, PhoneSignerVectors.key(name).publicPoint)
            assertArrayEquals(point, PhoneSignerPrimitives.compress(PhoneSignerPrimitives.decompress(point)!!))
        }
        val ecdh = root.obj("ecdh")
        fun agree(own: String, other: String) = PhoneSignerVectors.key(own).agree(PhoneSignerVectors.key(other).publicPoint)
        assertArrayEquals(ecdh.hex("es"), agree("computerEphemeral", "phoneIdentity"))
        assertArrayEquals(ecdh.hex("ss"), agree("computerIdentity", "phoneIdentity"))
        assertArrayEquals(ecdh.hex("ee"), agree("computerEphemeral", "phoneEphemeral"))
        assertArrayEquals(ecdh.hex("se"), agree("computerIdentity", "phoneEphemeral"))
        // Both sides of an agreement reach the same bytes.
        assertArrayEquals(ecdh.hex("es"), agree("phoneIdentity", "computerEphemeral"))
        assertEquals(root.str("prologue"), String(PhoneSignerKDF.PROLOGUE))
    }

    @Test
    fun pointsOffTheCurveAreRefused() {
        val point = PhoneSignerVectors.key("phoneIdentity").publicPoint
        assertFalse(PhoneSignerPrimitives.isPoint(point.copyOfRange(1, 33)))
        assertFalse(PhoneSignerPrimitives.isPoint(byteArrayOf(4) + point.copyOfRange(1, 33)))
        assertFalse(PhoneSignerPrimitives.isPoint(byteArrayOf(2) + ByteArray(32) { 0xFF.toByte() }))
        // x = 1 has no point on P-256.
        val off = ByteArray(33).also { it[0] = 2; it[32] = 1 }
        assertFalse(PhoneSignerPrimitives.isPoint(off))
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { PhoneSignerVectors.key("computerIdentity").agree(off) })
        val offer = root.obj("session").hex("offer")
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure {
            PhoneSignerPhoneHandshake.answer(byteArrayOf(1) + off + offer.copyOfRange(34, offer.size), phoneIdentity, listOf(computerKey))
        })
    }

    @Test
    fun aStoredIdentityKeyReadsBackAndADamagedOneIsRefused() {
        val identity = PhoneSignerIdentityKey()
        val restored = PhoneSignerIdentityKey(identity.rawRepresentation, identity.publicKey)
        assertArrayEquals(identity.publicKey, restored.publicKey)
        assertEquals(33, identity.publicKey.size)
        assertEquals(32, identity.rawRepresentation.size)
        val peer = PhoneSignerECKey.generate()
        assertArrayEquals(identity.key.agree(peer.publicPoint), peer.agree(restored.publicKey))

        val other = PhoneSignerECKey.generate()
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { PhoneSignerIdentityKey(identity.rawRepresentation, other.publicPoint) })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { PhoneSignerIdentityKey(ByteArray(32), identity.publicKey) })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { PhoneSignerIdentityKey(ByteArray(32) { 0xFF.toByte() }, identity.publicKey) })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { PhoneSignerIdentityKey(ByteArray(31), identity.publicKey) })
    }

    /** Replays the phone's side of a stored conversation: opens what the computer sent, seals what the phone sent. */
    private fun replay(records: List<Any?>, channel: PhoneSignerChannel) {
        for (record in records) {
            val plaintext = record.str("plaintext").toByteArray(Charsets.UTF_8)
            if (record.str("from") == "phone") assertEquals(record.str("record"), channel.seal(plaintext).lowerHex())
            else assertArrayEquals(plaintext, channel.openBytes(record.hex("record")))

            // This port reads the message and writes the same JSON value back, whatever the spelling.
            val written = PhoneSignerMessage.decode(plaintext).encode()
            assertEquals(record.str("plaintext"), MiniJson.parse(record.str("plaintext")), MiniJson.parse(String(written, Charsets.UTF_8)))
        }
    }

    @Test
    fun sessionAnswerAndRecordsMatch() {
        val session = root.obj("session")
        val reply = PhoneSignerPhoneHandshake.answer(session.hex("offer"), phoneIdentity, listOf(ByteArray(33), computerKey),
            PhoneSignerVectors.key("phoneEphemeral"))
        assertEquals(session.str("answer"), reply.answer.lowerHex())
        assertArrayEquals(computerKey, reply.computer)
        replay(session.list("records"), reply.channel)
    }

    @Test
    fun sessionOffersFromOtherComputersOrForOtherPhonesAreRefused() {
        val offer = root.obj("session").hex("offer")
        // Not paired with the computer that asks.
        assertEquals(PhoneSignerHandshakeFailure.UnknownPeer, failure {
            PhoneSignerPhoneHandshake.answer(offer, phoneIdentity, listOf(PhoneSignerVectors.key("computerEphemeral").publicPoint))
        })
        assertEquals(PhoneSignerHandshakeFailure.UnknownPeer, failure { PhoneSignerPhoneHandshake.answer(offer, phoneIdentity, emptyList()) })
        // An offer meant for another phone does not open.
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure {
            PhoneSignerPhoneHandshake.answer(offer, PhoneSignerIdentityKey(), listOf(computerKey))
        })
        val altered = offer.copyOf().also { it[it.size - 1] = (it[it.size - 1].toInt() xor 1).toByte() }
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure {
            PhoneSignerPhoneHandshake.answer(altered, phoneIdentity, listOf(computerKey))
        })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure {
            PhoneSignerPhoneHandshake.answer(offer.copyOfRange(1, offer.size), phoneIdentity, listOf(computerKey))
        })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure {
            PhoneSignerPhoneHandshake.answer(root.obj("pairing").hex("offer"), phoneIdentity, listOf(computerKey))
        })
        assertFalse(PhoneSignerPhoneHandshake.isPairingOffer(offer))
        assertFalse(PhoneSignerPhoneHandshake.isPairingOffer(ByteArray(0)))
        assertTrue(PhoneSignerPhoneHandshake.isPairingOffer(root.obj("pairing").hex("offer")))
        assertArrayEquals(root.hex("reject"), byteArrayOf(PhoneSignerRecordType.REJECT))
    }

    @Test
    fun pairingLinkAnswerCodeAndRecordsMatch() {
        val stored = root.obj("pairing")
        val scanned = PhoneSignerPairingOffer.parse(stored.str("url"))!!
        assertArrayEquals(computerKey, scanned.computerKey)
        assertArrayEquals(stored.hex("secret"), scanned.secret)
        assertEquals(stored.str("computerName"), scanned.computerName)

        val reply = PhoneSignerPhoneHandshake.answerPairing(stored.hex("offer"), phoneIdentity, scanned, stored.str("phoneName"),
            PhoneSignerVectors.key("phoneEphemeral"))
        assertEquals(stored.str("answer"), reply.answer.lowerHex())
        assertTrue(reply.check.accepts(stored.str("code"), stored.hex("nonce")))
        assertFalse(reply.check.accepts("000000", stored.hex("nonce")))
        assertFalse(reply.check.accepts(stored.str("code"), ByteArray(16)))
        replay(stored.list("records"), reply.channel)

        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure {
            PhoneSignerPhoneHandshake.answerPairing(root.obj("session").hex("offer"), phoneIdentity, scanned, "x")
        })
    }

    @Test
    fun theTestComputerSpeaksTheReferenceProtocol() {
        val session = root.obj("session")
        val handshake = TestComputerHandshake(PhoneSignerVectors.key("computerIdentity"), PhoneSignerVectors.key("phoneIdentity").publicPoint,
            PhoneSignerVectors.key("computerEphemeral"))
        assertEquals(session.str("offer"), handshake.offer.lowerHex())
        val channel = handshake.finish(session.hex("answer"))
        val first = session.list("records").first()
        assertEquals(first.str("record"), channel.seal(first.str("plaintext").toByteArray()).lowerHex())
        assertEquals(PhoneSignerHandshakeFailure.UnknownPeer, failure { handshake.finish(root.hex("reject")) })

        val stored = root.obj("pairing")
        val pairing = TestComputerPairing(PhoneSignerVectors.key("computerIdentity"), stored.str("computerName"),
            PhoneSignerVectors.key("computerEphemeral"), stored.hex("secret"), stored.hex("nonce"))
        assertEquals(stored.str("url"), pairing.url)
        assertEquals(stored.str("offer"), pairing.offer.lowerHex())
        val answer = pairing.finish(stored.hex("answer"))
        assertEquals(stored.str("code"), answer.code)
        assertEquals(stored.str("phoneName"), answer.phoneName)
        assertArrayEquals(PhoneSignerVectors.key("phoneIdentity").publicPoint, answer.phoneKey)
    }

    @Test
    fun recordsOutOfOrderAlteredOrReflectedDoNotOpen() {
        val session = root.obj("session")
        fun fresh() = PhoneSignerPhoneHandshake.answer(session.hex("offer"), phoneIdentity, listOf(computerKey),
            PhoneSignerVectors.key("phoneEphemeral")).channel
        val records = session.list("records")
        val fromComputer = records.filter { it.str("from") == "computer" }.map { it.hex("record") }
        val fromPhone = records.first { it.str("from") == "phone" }.hex("record")

        val replayed = fresh()
        replayed.openBytes(fromComputer[0])
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure { replayed.openBytes(fromComputer[0]) })
        // The first record was dropped.
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure { fresh().openBytes(fromComputer[1]) })
        val altered = fromComputer[0].copyOf().also { it[5] = (it[5].toInt() xor 0x80).toByte() }
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure { fresh().openBytes(altered) })
        // What the phone sent does not open as something the computer said.
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure { fresh().openBytes(fromPhone) })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { fresh().openBytes(byteArrayOf(0x20)) })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { fresh().openBytes(session.hex("offer")) })
        // A failed record does not advance the counter: the right one still opens.
        assertNotNull(replayed.open(fromComputer[1]))
    }

    @Test
    fun pairingLinksOutsideTheContractAreRefused() {
        val url = root.obj("pairing").str("url")
        assertTrue(PhoneSignerPairingOffer.isPairingLink(url))
        assertNotNull(PhoneSignerPairingOffer.parse(url.replace("esemnbun://pair?", "ESEMNBUN://Pair/?") + "#later"))
        // The first value of a name counts, and a plus sign in a computer's name is a plus sign.
        assertEquals("A+B", PhoneSignerPairingOffer.parse(url.replace(Regex("n=.*"), "n=A+B&n=C"))!!.computerName)
        val refused = listOf(
            url.replace("v=1", "v=2"), url.replace("v=1&", ""), url.replace(Regex("&s=[^&]*"), ""), url.replace(Regex("&s=[^&]*"), "&s=AAEC"),
            url.replace(Regex("k=[^&]*"), "k=AAEC"), url.replace(Regex("k=[^&]*"), "k=" + "A".repeat(44)), url.replace(Regex("k=[^&]*"), "k=%%%"),
            url.replace(Regex("&n=.*"), ""), url.replace(Regex("&n=.*"), "&n="), url.replace(Regex("&n=.*"), "&n=%C8"),
            url.replace(Regex("&n=.*"), "&n=" + "x".repeat(201)), url.replace(Regex("&n=.*"), "&n=%4"), url.replace(Regex("&n=.*"), "&n=%zz"))
        for (link in refused) {
            assertTrue(link, PhoneSignerPairingOffer.isPairingLink(link))
            assertNull(link, PhoneSignerPairingOffer.parse(link))
        }
        for (link in listOf("", "https://esemnbun.md/pair?v=1", "esemnbun://sign?v=1", "esemnbun://pair", "esemnbun://pairs?v=1", "esemnbun:pair?v=1")) {
            assertFalse(link, PhoneSignerPairingOffer.isPairingLink(link))
            assertNull(link, PhoneSignerPairingOffer.parse(link))
        }
        // Names are clipped like every other device name.
        val named = PhoneSignerPairingOffer(computerKey, ByteArray(16), "  Birou\u0007 ")
        assertEquals("Birou", named.computerName)
    }

    @Test
    fun namesAreClippedTheSameWay() {
        for (name in root.list("names")) {
            assertEquals(name.str("document"), PhoneSigner.documentName(name.str("input")))
            assertEquals(name.str("display"), PhoneSigner.displayName(name.str("input")))
        }
        assertEquals("-", PhoneSigner.deviceName("  \u0007 "))
        assertEquals(PhoneSigner.MAX_NAME_LENGTH, PhoneSigner.scalarCount(PhoneSigner.displayName("😀".repeat(300))))
        assertEquals(PhoneSigner.MAX_DOCUMENT_NAME_LENGTH, PhoneSigner.scalarCount(PhoneSigner.documentName("😀".repeat(90) + ".pdf")))
    }

    @Test
    fun onlyCompleteDigestInfosAreAccepted() {
        val digests = root.obj("digestInfo")
        assertEquals(XadesDigest.SHA256, PhoneSignerDigestPolicy.algorithm(digests.hex("sha256")))
        assertEquals(XadesDigest.SHA1, PhoneSignerDigestPolicy.algorithm(digests.hex("sha1")))
        assertArrayEquals(digests.hex("sha256"), DigestInfo.sha256("document".toByteArray()))
        assertArrayEquals(digests.hex("sha1"), XadesDigest.SHA1.digestInfo("document".toByteArray()))
        for (refused in digests.list("refused")) {
            assertNull(PhoneSignerDigestPolicy.algorithm((refused as String).unhex()))
            assertFalse(PhoneSignerDigestPolicy.verify(ByteArray(256), refused.unhex(), ByteArray(0)))
        }
        // A certificate that does not parse verifies nothing.
        assertFalse(PhoneSignerDigestPolicy.verify(ByteArray(256), digests.hex("sha256"), byteArrayOf(0x30, 0x00)))
    }

    @Test
    fun messagesOutsideTheContractAreRefused() {
        fun refused(text: String) {
            assertThrows(text, PhoneSignerMessageException::class.java) { PhoneSignerMessage.decode(text.toByteArray(Charsets.UTF_8)) }
        }
        root.list("refusedMessages").forEach { refused(it as String) }
        listOf("[]", "\"hello\"", """{"type":"hello","name":"x","version":"1"}""", """{"type":"hello","name":"x","version":1.5}""",
            """{"type":"hello","name":"x","version":9999999999}""", """{"type":"cancel","id":"1","index":"0"}""",
            """{"type":"cancel","id":""}""", """{"type":"cancel","id":1}""", """{"type":"identity","name":"x","certificate":"AA =="}""",
            """{"type":"identity","name":"x","certificate":"AAE"}""", """{"type":"pair","name":"\ud800"}""",
            """{"type":"sign","id":"1","batch":"b","index":0,"documents":"a.pdf"}""",
            """{"type":"sign","id":"1","batch":"b","index":0,"documents":[1]}""", """{"type":"cancel","id":"1"} x""",
            """{"type":"cancel","id":"${"x".repeat(201)}"}""", "[".repeat(12_000)).forEach(::refused)
        assertThrows(PhoneSignerMessageException::class.java) { PhoneSignerMessage.decode(byteArrayOf(0xC3.toByte(), 0x28)) }
        assertThrows(PhoneSignerMessageException::class.java) { PhoneSignerMessage.decode(ByteArray(PhoneSigner.MAX_MESSAGE_BYTES + 1)) }

        // Fields this port does not know are ignored; an unknown failure code still ends the request.
        val failure = PhoneSignerMessage.decode("""{"type":"failure","id":"1","code":"fromTheFuture","extra":[1,2]}""".toByteArray())
        assertEquals(PhoneSignerFailureCode.CardError, (failure as PhoneSignerMessage.Failure).failure.code)
        // A whole number may be written with a fraction part of zero.
        assertEquals(1, (PhoneSignerMessage.decode("""{"type":"hello","name":"x","version":1.0}""".toByteArray()) as PhoneSignerMessage.Hello).version)
    }

    @Test
    fun theIdentityNamesTheTokenThatHoldsTheCertificate() {
        fun read(json: String) = PhoneSignerMessage.decode(json.toByteArray()) as PhoneSignerMessage.Identity
        assertEquals(TokenFamily.IDPRIME, read("""{"type":"identity","name":"x","certificate":"AQID","token":"idprime"}""").token)
        // An identity card, an older phone, a family of a later version: the certificate still signs.
        assertNull(read("""{"type":"identity","name":"x","certificate":"AQID"}""").token)
        assertNull(read("""{"type":"identity","name":"x","certificate":"AQID","token":"future-token"}""").token)
        assertNull(PhoneSignerMessage.Identity(null, "x", token = TokenFamily.EPASS2003).token)
        assertThrows(PhoneSignerMessageException::class.java) { read("""{"type":"identity","name":"x","token":1}""") }
    }

    @Test
    fun everyMessageKindSurvivesTheWire() {
        val digest = root.obj("digestInfo").hex("sha1")
        val request = PhoneSignerSignRequest("7", "b", 1, listOf("a.pdf", "ă \"2\".pdf"), "https://msign.gov.md", "AB".repeat(32), digest)
        val messages = listOf(
            PhoneSignerMessage.Hello(" Birou\n", 1), PhoneSignerMessage.Identity(byteArrayOf(1, 2, 3), "Pixel"),
            PhoneSignerMessage.Identity(null, ""), PhoneSignerMessage.Pair("Birou"), PhoneSignerMessage.PairingCode("004200"),
            PhoneSignerMessage.Paired(ByteArray(16) { it.toByte() }), PhoneSignerMessage.Paired(null), PhoneSignerMessage.Sign(request),
            PhoneSignerMessage.Progress("7", PhoneSignerStage.Signing), PhoneSignerMessage.Signature("7", byteArrayOf(9), byteArrayOf(8)),
            PhoneSignerMessage.Failure("7", PhoneSignerFailure(PhoneSignerFailureCode.WrongPin, 2)),
            PhoneSignerMessage.Failure("7", PhoneSignerFailure(PhoneSignerFailureCode.Busy)), PhoneSignerMessage.Cancel("7"),
            PhoneSignerMessage.Identity(null, "Pixel", supportsPreview = true),
            PhoneSignerMessage.Identity(byteArrayOf(1, 2, 3), "Pixel", token = TokenFamily.EPASS2003),
            PhoneSignerMessage.PreviewRequest("7", "ab".repeat(32)),
            PhoneSignerMessage.PreviewChunk("7", "ab".repeat(32), 0, 3, byteArrayOf(-1, -1, -1)))
        for (message in messages) {
            val encoded = message.encode()
            val text = String(encoded, Charsets.UTF_8)
            val read = PhoneSignerMessage.decode(encoded)
            assertEquals(message::class, read::class)
            assertEquals(text, String(read.encode(), Charsets.UTF_8))
            // Keys are written in alphabetical order.
            val keys = (MiniJson.parse(text) as Map<*, *>).keys.map { it as String }
            assertEquals(text, keys.sorted(), keys)
        }
        val read = PhoneSignerMessage.decode(PhoneSignerMessage.Sign(request).encode()) as PhoneSignerMessage.Sign
        assertEquals(listOf("a.pdf", "ă \"2\".pdf"), read.request.documents)
        assertEquals("https://msign.gov.md", read.request.origin)
        assertEquals("ab".repeat(32), read.request.certificateSHA256)
        assertArrayEquals(digest, read.request.digestInfo)
        assertEquals("Birou", (PhoneSignerMessage.decode(messages[0].encode()) as PhoneSignerMessage.Hello).name)
        assertEquals("-", (PhoneSignerMessage.decode(messages[2].encode()) as PhoneSignerMessage.Identity).name)
        assertEquals(2, (PhoneSignerMessage.decode(messages[10].encode()) as PhoneSignerMessage.Failure).failure.attemptsLeft)
        assertEquals(PhoneSignerFailureCode.entries.size, PhoneSignerFailureCode.entries.mapNotNull { PhoneSignerFailureCode.of(it.wire) }.size)
        assertEquals(PhoneSignerStage.entries, PhoneSignerStage.entries.map { PhoneSignerStage.of(it.wire) })
    }

    @Test
    fun previewWireMatchesSwiftAndRejectsBadIdentifiersAndBounds() {
        val hash = "ab".repeat(32)
        val part = PhoneSignerMessage.PreviewChunk("p", hash, 0, 3, byteArrayOf(-1, -1, -1))
        assertEquals("""{"certificateSHA256":"$hash","chunk":"////","id":"p","offset":0,"total":3,"type":"previewChunk"}""",
            part.encode().decodeToString())
        for (bad in listOf(
            PhoneSignerMessage.PreviewRequest("ă".repeat(33), hash),
            PhoneSignerMessage.PreviewRequest("p", hash.uppercase()),
            PhoneSignerMessage.PreviewRequest("p", hash.dropLast(1)),
            PhoneSignerMessage.PreviewChunk("p", hash, Int.MAX_VALUE, 3, byteArrayOf(1)),
            PhoneSignerMessage.PreviewChunk("p", hash, 0, PhoneSigner.MAX_PREVIEW_BYTES + 1, byteArrayOf(1)),
            PhoneSignerMessage.PreviewChunk("p", hash, 2, 3, byteArrayOf(1, 2))
        )) assertThrows(PhoneSignerMessageException::class.java) { PhoneSignerMessage.decode(bad.encode()) }
    }

    @Test
    fun requestsAreBoundedBeforeAnythingIsShown() {
        val digest = root.obj("digestInfo").hex("sha256")
        val hash = "a".repeat(64)
        fun request(index: Int = 0, documents: List<String> = listOf("a.pdf"), certificate: String = hash, digestInfo: ByteArray = digest,
                    id: String = "1", origin: String? = null) = PhoneSignerSignRequest(id, "b", index, documents, origin, certificate, digestInfo)
        assertTrue(request().isWellFormed)
        assertFalse(request(index = 1).isWellFormed)
        assertFalse(request(index = -1).isWellFormed)
        assertFalse(request(documents = emptyList()).isWellFormed)
        assertFalse(request(certificate = "abc").isWellFormed)
        assertFalse(request(certificate = "g".repeat(64)).isWellFormed)
        assertFalse(request(digestInfo = digest.copyOf(digest.size - 1)).isWellFormed)
        assertFalse(request(id = "").isWellFormed)
        assertFalse(request(id = "x".repeat(65)).isWellFormed)
        assertEquals(hash, request(certificate = hash.uppercase()).certificateSHA256)
        assertEquals(PhoneSigner.MAX_NAME_LENGTH, PhoneSigner.scalarCount(request(origin = "o".repeat(300)).origin!!))

        // More names than one approval may list are cut, and a full batch of the longest names still fits a record.
        val many = (0 until 80).map { "😀".repeat(70) + it + ".pdf" }
        val full = request(index = 49, documents = many)
        assertEquals(PhoneSigner.MAX_DOCUMENTS, full.documents.size)
        assertTrue(full.isWellFormed)
        val encoded = PhoneSignerMessage.Sign(full).encode()
        assertTrue(encoded.size <= PhoneSigner.MAX_MESSAGE_BYTES)
        assertEquals(full.documents, (PhoneSignerMessage.decode(encoded) as PhoneSignerMessage.Sign).request.documents)

        // A request that lists more than the limit is refused whole, not clipped into an acceptable one.
        val info = Base64.getEncoder().encodeToString(digest)
        fun sign(documents: String, origin: String = "") =
            """{"type":"sign","id":"1","batch":"b","index":0,"documents":[$documents],$origin"certificateSHA256":"$hash","digestInfo":"$info"}"""
        assertNotNull(PhoneSignerMessage.decode(sign("\"a\"").toByteArray()))
        for (text in listOf(sign(List(51) { "\"a\"" }.joinToString(",")), sign("\"${"x".repeat(65)}\""), sign("\"a\\u0007\""),
            sign("\"a\"", "\"origin\":\"${"o".repeat(201)}\","))) {
            assertThrows(PhoneSignerMessageException::class.java) { PhoneSignerMessage.decode(text.toByteArray()) }
        }
        // A message that would not fit one record is never written.
        assertThrows(PhoneSignerMessageException::class.java) {
            PhoneSignerMessage.Signature("1", ByteArray(PhoneSigner.MAX_MESSAGE_BYTES), ByteArray(1)).encode()
        }
    }

    @Test
    fun recordsAreFramedAndReassembledFromAnyChunking() {
        for (frame in root.list("frames")) {
            assertEquals(frame.str("framed"), PhoneSignerRecordStream.frame(frame.hex("record")).lowerHex())
        }
        val records = listOf(byteArrayOf(0x20, 1, 2), PhoneSignerPrimitives.random(700),
            PhoneSignerPrimitives.random(PhoneSignerRecordStream.MAX_RECORD_BYTES))
        val wire = records.map(PhoneSignerRecordStream::frame).reduce(ByteArray::plus)
        for (size in listOf(1, 2, 3, 20, 182, 509, wire.size)) {
            val stream = PhoneSignerRecordStream()
            val seen = wire.asList().chunked(size).flatMap { stream.append(it.toByteArray()) }
            assertEquals(records.map { it.lowerHex() }, seen.map { it.lowerHex() })
        }
        assertEquals(listOf(20, 20, 12), PhoneSignerRecordStream.chunks(ByteArray(50), 20).map { it.size })
        assertEquals(52, PhoneSignerRecordStream.chunks(ByteArray(50), 0).size)
        assertThrows(PhoneSignerRecordStream.Oversized::class.java) { PhoneSignerRecordStream.frame(ByteArray(0)) }
        assertThrows(PhoneSignerRecordStream.Oversized::class.java) {
            PhoneSignerRecordStream.frame(ByteArray(PhoneSignerRecordStream.MAX_RECORD_BYTES + 1))
        }
        assertThrows(PhoneSignerRecordStream.Oversized::class.java) { PhoneSignerRecordStream().append(byteArrayOf(0, 0)) }
        assertThrows(PhoneSignerRecordStream.Oversized::class.java) { PhoneSignerRecordStream().append(byteArrayOf(0x40, 0x01, 0)) }
    }

    @Test
    fun theKeyScheduleMatchesTheReference() {
        // RFC 5869, test case 1.
        assertEquals("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865",
            PhoneSignerPrimitives.hkdf(ByteArray(22) { 0x0b }, "000102030405060708090a0b0c".unhex(), "f0f1f2f3f4f5f6f7f8f9".unhex(), 42).lowerHex())
        val pairing = root.obj("pairing")
        assertEquals(pairing.str("code"), PhoneSignerKDF.pairingCode(pairing.hex("codeKey"), pairing.hex("nonce")))
        // Tampered or misused AEAD inputs never open.
        val key = ByteArray(32) { 7 }
        val sealed = PhoneSignerKDF.seal("text".toByteArray(), key, byteArrayOf(1))
        assertArrayEquals("text".toByteArray(), PhoneSignerKDF.open(sealed, key, byteArrayOf(1)))
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure { PhoneSignerKDF.open(sealed, key, byteArrayOf(2)) })
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure { PhoneSignerKDF.open(ByteArray(15), key, byteArrayOf(1)) })
        assertEquals(PhoneSignerHandshakeFailure.AuthenticationFailed, failure { PhoneSignerKDF.open(sealed, ByteArray(16), byteArrayOf(1)) })
        assertEquals(PhoneSignerHandshakeFailure.Malformed, failure { PhoneSignerKDF.seal(ByteArray(0), ByteArray(16), ByteArray(0)) })
    }
}
