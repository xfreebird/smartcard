package md.moldsign.core

import kotlinx.coroutines.flow.MutableStateFlow
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.Signature
import org.junit.Assert.*
import org.junit.Test

/**
 * The Romanian identity card (CEI) in the ordinary flow (spec/country-profiles.md): the card says which card it
 * is, and the standard signing calls serve it. Everything here is synthetic: no real card, credential or person.
 */
class RomanianCEITest {
    private fun bytes(name: String) = TestCeiCard.fixture(name)
    private val pdf = TestDocuments.samplePdf()
    private val certificate = bytes("certificate")
    private val moldovan = CertificateSummary.parse(TestCertificates.mdQSign)

    /** The instructions that verify a PIN, choose a key, authenticate or sign. Recognition sends none of them. */
    private val secret = setOf(0x20, 0x22, 0x82, 0x84, 0x86, 0x88, 0x2A)

    private class Tsa : TrustServices {
        private val inner = OfflineValidatorTest.FakeTsa()
        var requests = 0
        override fun timestamp(messageImprint: ByteArray): ByteArray = inner.timestamp(messageImprint).also { requests++ }
        override fun fetchCrl(url: String): ByteArray = error("A Romanian signature asks for no revocation list")
        override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = error("A Romanian signature asks for no OCSP answer")
    }

    private class Asked(private val pin: String = "123456") : Consent {
        val requests = mutableListOf<ConsentRequest>()
        override fun obtain(request: ConsentRequest): ConsentResult {
            requests += request
            return ConsentResult.Pin(pin.toCharArray())
        }
    }

    private fun service(tsa: TrustServices, steps: MutableList<SigningStep>? = null, open: (String?) -> ApduTransport) =
        CardSigningService(TransportProvider(open), MutableStateFlow(ReaderState.NoReader), pades = PadesCmsSigner(tsa),
            xades = XadesDocumentSigner(tsa), onProgress = { steps?.add(it) })

    /** One operation on the card: in a reader, or inside the channel of one NFC presentation. */
    private fun operation(card: TestCeiCard): RomanianCeiCard =
        if (card.contactless) RomanianCeiCard.resume(ContactlessEid.identify(card, TestCeiCard.ACCESS_NUMBER).session!!)
        else RomanianCeiCard.probe(card.local())!!

    /** What the card was sent about the PIN, the signing key and the signature, with the class byte of a reader. */
    private fun sent(card: TestCeiCard): List<String> =
        card.commands.filter { it.u8(1) in setOf(0x20, 0x2A, 0x88) || (it.u8(1) == 0x22 && it.u8(2) == 0x41) }
            .map { "00" + it.toHex().uppercase().drop(2) }

    /** VERIFY as the card sees it: the PIN as ASCII, the rest of the twelve bytes FF. */
    private fun verifyCommand(pin: String) = "00200005" + (pin.encodeToByteArray() + ByteArray(12 - pin.length) { -1 }).toHex().uppercase()

    // ------------------------------------------------------------------ the card says which card it is

    @Test fun hubUsesAuthenticationIdentityOnceOverUsbAndNfc() {
        for (nfc in listOf(false, true)) for (status in listOf(0x9000, 0x63C2, 0)) {
            val card = TestCeiCard(contactless = nfc).apply {
                authentication = true
                files[0xCE81] = certificate
                pin = "0246"
                pinStatus = status
            }
            RomanianHub.withCard(if (nfc) card else card.local(), if (nfc) TestCeiCard.ACCESS_NUMBER else null) { applet ->
                val approved = applet.readHubCertificate()
                assertArrayEquals(certificate, approved)
                val result = runCatching { applet.authenticateHub(ByteArray(48), if (status == 0) byteArrayOf() else approved, card.pin.toCharArray()) {} }
                when (status) {
                    0x9000 -> assertTrue(result.getOrThrow().isNotEmpty())
                    0x63C2 -> assertTrue(result.exceptionOrNull() is CardError.WrongPin)
                    else -> assertTrue(result.exceptionOrNull() is CardError.CardChanged)
                }
                assertTrue(runCatching { applet.authenticateHub(ByteArray(48), approved, card.pin.toCharArray()) {} }.isFailure)
            }
            assertEquals(if (status == 0) 0 else 1, card.attempts)
            assertEquals(if (status == 0x9000) 1 else 0, card.signatures)
        }
    }

    @Test fun hubRejectsForeignRedirectsAndUntrustedCard() {
        assertTrue(runCatching { RomanianHub.validateClient(certificate) }.isFailure)
        fun parse(url: String) = RomanianHub.redirect("HTTP/1.1 302 Found\r\nLocation: $url\r\nSet-Cookie: test=123\r\n\r\n".encodeToByteArray())
        assertEquals(RomanianHub.LOGIN, parse(RomanianHub.LOGIN))
        listOf("https://hub.mai.gov.ro.evil/", "http://hub.mai.gov.ro/", "https://hub.mai.gov.ro@another.example/",
            RomanianHub.LOGIN + "\r\nLocation: " + RomanianHub.LOGIN).forEach { assertTrue(runCatching { parse(it) }.isFailure) }
    }

    @Test fun aCardInAReaderIsRecognisedWithoutASettingOrAPin() {
        val card = TestCeiCard()
        val found = service(Tsa()) { card.local() }.certificates("test").single()
        assertTrue(found.isRomanianCEI)
        assertArrayEquals(certificate, found.der)
        assertEquals("The saved PIN of a CEI is kept under the same account as a Moldovan card's", Sha.sha1(certificate).toHex(), found.sha1Hex)
        assertFalse("Recognition reads files. It never verifies or authenticates", card.commands.any { it.u8(1) in secret })
        assertTrue(card.closed)
        // A saved identity says which card it is by its key.
        assertTrue(CertificateSummary.eid(certificate).isRomanianCEI)
        assertFalse(CertificateSummary.eid(TestCertificates.mdQSign).isRomanianCEI)
        assertFalse(CertificateSummary.parse(certificate).isRomanianCEI)
        assertTrue(RomanianCEI.issued(certificate))
        assertFalse(RomanianCEI.issued(TestCertificates.mdQSign) || RomanianCEI.issued(byteArrayOf(0x30, 0)) || RomanianCEI.issued(null))
    }

    @Test fun aRomanianCardNeverReachesTheMoldovanAuthentication() {
        val card = TestCeiCard()
        val service = service(Tsa()) { card.local() }
        val consent = Consent { error("Another country's card must stop before a PIN is asked for") }
        // A Moldovan identity was approved; the card in the reader is another country's.
        assertThrows(CardError.CardChanged::class.java) { service.signPdf(Document("a.pdf", pdf), consent, null, "test", moldovan.sha1Hex) }
        // What only the Moldovan card offers is refused, not tried.
        assertThrows(RomanianCeiError.Unavailable::class.java) { service.pinStatus("test", Sha.sha1(certificate).toHex()) }
        assertThrows(RomanianCeiError.Unavailable::class.java) { service.encryptionIdentities("test") }
        assertThrows(RomanianCeiError.Unavailable::class.java) {
            service.signDigestInfo(DigestInfo.sha256(byteArrayOf(1)), "login", consent, "https://msign.gov.md", "test", Sha.sha1(certificate).toHex())
        }
        val current = "12345678".toCharArray()
        val replacement = "87654321".toCharArray()
        assertThrows(RomanianCeiError.Unavailable::class.java) {
            service.changePin(current, replacement, WalletCard("test", "test", 1, CertificateSummary.eid(certificate)))
        }
        assertFalse(card.commands.any { it.u8(1) in secret })
        assertEquals(0, card.attempts)
    }

    @Test fun aCardThatSaysItIsRomanianNeverGetsTheMoldovanSession() {
        val contact = "3BDF96008131FE4580738421E05569780000808307900024".decodeHex()
        val contactless = "3B8F800180738421E05569780000808307900068".decodeHex()
        assertTrue(RomanianCEI.isRomanian(contact) && RomanianCEI.isRomanian(contactless))
        assertTrue("Android hands over the historical bytes alone", RomanianCEI.isRomanian("80738421E055697800008083079000".decodeHex()))
        assertFalse(RomanianCEI.isMoldovan(contact))
        val named = "3BDF96008131FE4580738421E0574D44415F415350810F78".decodeHex()
        assertTrue(RomanianCEI.isMoldovan(named))
        assertFalse(RomanianCEI.isRomanian(named))
        // Same family, another country: neither.
        val other = "3BDF96008131FE4580738421E05065727500000000000000".decodeHex()
        assertFalse(RomanianCEI.isRomanian(other) || RomanianCEI.isMoldovan(other))
        assertFalse(RomanianCEI.isRomanian(null) || RomanianCEI.isMoldovan(null) || RomanianCEI.isRomanian(ByteArray(40) { contact[it % contact.size] }))
        // Its signing certificate cannot be read: stop. The Moldovan mutual authentication is not tried on it.
        val simulated = SimulatedCard(SpecFiles.cardCrypto, TestCertificates.mdQSign)
        val service = service(Tsa()) { object : LocalReaderTransport by simulated { override fun answerToReset() = contact } }
        assertThrows(RomanianCeiError.Unavailable::class.java) { service.certificates("usb-1") }
        assertThrows(RomanianCeiError.Unavailable::class.java) {
            service.signPdf(Document("a.pdf", pdf), Consent { error("No PIN for an unreadable card") }, null, "usb-1", moldovan.sha1Hex)
        }
        assertFalse(simulated.plainLog.any { it.startsWith("SM:") || it.substring(2, 4).toInt(16) in secret })
        // Over NFC a card that names itself Romanian is never asked the Moldovan card's questions either.
        val tapped = SimulatedCard(SpecFiles.cardCrypto, TestCertificates.mdQSign)
        val nfc = service(Tsa()) { object : ApduTransport by tapped { override fun answerToReset() = contactless } }
        assertThrows(RomanianCeiError.Unavailable::class.java) { nfc.certificates(null) }
        assertTrue(tapped.plainLog.isEmpty())
    }

    @Test fun aMoldovanCardIsNotAskedWhetherItIsRomanian() {
        // The real card: its answer to reset names it, and the session starts as it always did.
        val named = SimulatedCard(SpecFiles.cardCrypto, TestCertificates.mdQSign)
        val atr = "3BDF96008131FE4580738421E0574D44415F415350810F78".decodeHex()
        val known = service(Tsa()) { object : LocalReaderTransport by named { override fun answerToReset() = atr } }.certificates("usb-1").single()
        assertFalse(known.isRomanianCEI)
        assertTrue("The Moldovan session begins with its own first command", named.plainLog.first().startsWith("00A40400"))
        assertFalse(named.plainLog.any { it.startsWith("00A4040C") || it.endsWith("CE8E") })
        // A card that does not name itself is asked once, read-only, and then served as before.
        val unnamed = SimulatedCard(SpecFiles.cardCrypto, TestCertificates.mdQSign)
        val unknown = service(Tsa()) { unnamed }.certificates("usb-1").single()
        assertArrayEquals(known.der, unknown.der)
        assertFalse(unknown.isRomanianCEI)
        assertEquals(1, unnamed.plainLog.count { it.startsWith("00A4040C10A000000077") })
        assertTrue(unnamed.plainLog[1].startsWith("00A40400"))
        assertEquals(0, unnamed.verifyAttempts)
    }

    // ------------------------------------------------------------------ one flow, adjusted by the card

    @Test fun theStandardSigningPathSignsABatchOnAReaderAndAsksNoTimestampService() {
        val tsa = Tsa()
        val sessions = mutableListOf<TestCeiCard>()
        val steps = mutableListOf<SigningStep>()
        val service = service(tsa, steps) { TestCeiCard().also(sessions::add).local() }
        val card = service.certificates("test").single()
        steps.clear()
        // Two documents, one PIN entry: each document is its own reader session and its own VERIFY.
        val asked = Asked()
        val names = listOf("a.pdf", "b.pdf")
        val second = BatchConsent(asked, names, CardSigningService.FORMAT_PADES_B, card.sha1Hex).use { batch ->
            val first = service.signPdf(Document("a.pdf", pdf), batch, null, "test", card.sha1Hex)
            assertEquals("A PDF signature without a timestamp", CardSigningService.FORMAT_PADES_B, first.format)
            // No timestamp step: the card signs and the document is done.
            assertEquals(listOf(SigningStep.Connecting, SigningStep.Authenticating, SigningStep.ReadingCertificate, SigningStep.VerifyingPin,
                SigningStep.Signing, SigningStep.Done), steps)
            service.signPdf(Document("b.pdf", first.output), batch, PdfSignatureReason.Approved, null, null, "test", card.sha1Hex).output
        }
        assertEquals("One PIN entry for the batch", 1, asked.requests.size)
        assertTrue(asked.requests.single().certificate.isRomanianCEI)
        assertEquals(CardSigningService.FORMAT_PADES_B, asked.requests.single().format)
        val reports = OfflineValidator().verifyPdf(second)
        assertEquals(2, reports.size)
        assertTrue(reports.all { it.signatureOk && it.integrityOk && it.timestampTime == null && it.level == "PAdES-B-B" })
        assertEquals("A synthetic issuer is not the CEI authority", listOf(false, false), reports.map { it.chainOk })
        assertEquals("A Romanian card's signature is not sent to the Moldovan timestamp service", 0, tsa.requests)
        assertFalse(steps.contains(SigningStep.Timestamping))
        val appended = second.copyOfRange(pdf.size, second.size).toString(Charsets.ISO_8859_1)
        assertFalse(appended.contains("/Location(Moldova)"))
        assertFalse("The standard reason names the Moldovan suite", appended.contains("MoldSign Signature"))
        assertTrue(appended.contains("/Reason(Approved)") || appended.contains("/Reason(Aprobat)") || appended.contains("/Reason<"))
        assertEquals(3, sessions.size)
        for (session in sessions.drop(1)) {
            // A reader and NFC get the same commands: the first form is the one a real card is known to take.
            assertEquals(listOf("00200005", "002241A4", "00880000"), sent(session).map { it.take(8) })
            assertEquals(listOf(verifyCommand("123456"), "002241A4" + "8004FF20080084018E"), sent(session).take(2))
            assertEquals(1, session.signatures)
            val verify = session.commands.indexOfFirst { it.u8(1) == 0x20 }
            assertTrue("The certificate is read again before the PIN", session.commands.take(verify).count { it.u8(1) == 0xA4 && it.takeLast(2) == listOf(0xCE.toByte(), 0x8E.toByte()) } >= 2)
            assertTrue(session.closed)
        }
        // Changing one byte is seen.
        second[7] = '7'.code.toByte()
        assertTrue(OfflineValidator().verifyPdf(second).none { it.integrityOk })
    }

    @Test fun aWrongCardOrAWrongPinIsOneAttemptAndNothingIsSigned() {
        val tsa = Tsa()
        var next = TestCeiCard()
        val service = service(tsa) { next.local() }
        // Another certificate than the approved one: before the PIN.
        val other = Asked()
        assertThrows(CardError.CardChanged::class.java) { service.signPdf(Document("a.pdf", pdf), other, null, "test", "00".repeat(20)) }
        assertTrue(other.requests.isEmpty())
        assertEquals(0, next.attempts)
        // A wrong PIN is one attempt. The counter reaches the caller and nothing is signed.
        for ((status, expected) in listOf(0x63C2 to 2, 0x63C1 to 1)) {
            next = TestCeiCard().apply { pinStatus = status }
            val error = assertThrows(CardError.WrongPin::class.java) { service.signPdf(Document("a.pdf", pdf), Asked(), null, "test", Sha.sha1(certificate).toHex()) }
            assertEquals(expected, error.remaining)
            assertEquals(1, next.attempts)
            assertEquals(0, next.signatures)
        }
        for (status in listOf(0x63C0, 0x6983)) {
            next = TestCeiCard().apply { pinStatus = status }
            assertThrows(CardError.PinBlocked::class.java) { service.signPdf(Document("a.pdf", pdf), Asked(), null, "test", Sha.sha1(certificate).toHex()) }
            assertEquals(1, next.attempts)
            assertEquals(0, next.signatures)
        }
        // A PIN the card cannot hold never reaches it: too short, too long, or not ASCII.
        for (invalid in listOf("12345", "1234567890123", "12345\u00E9", "12345\uFF16")) {
            next = TestCeiCard()
            assertThrows(invalid, CardError.Protocol::class.java) { service.signPdf(Document("a.pdf", pdf), Asked(invalid), null, "test", Sha.sha1(certificate).toHex()) }
            assertEquals(0, next.attempts)
            assertFalse(next.commands.any { it.u8(1) in secret })
        }
        // The person closes the PIN dialog: nothing was sent.
        next = TestCeiCard()
        assertThrows(CardError.Cancelled::class.java) {
            service.signPdf(Document("a.pdf", pdf), Consent { ConsentResult.Cancelled }, null, "test", Sha.sha1(certificate).toHex())
        }
        assertEquals(0, next.attempts)
        assertEquals(0, tsa.requests)
    }

    // ------------------------------------------------------------------ the PIN and the signing commands

    @Test fun pinAndAccessNumberRequireExactAsciiAndSeparateRules() {
        // The signing PIN: six to twelve printable ASCII characters. Letters, signs and a space count.
        for (pin in listOf("123456", "246810246810", "Ab3\$efgh90", "abc def", "~!@#\$%^&*()_"))
            assertTrue(pin, RomanianCEI.acceptsPin(pin.toCharArray()))
        for (pin in listOf("", "1234", "12345", "1234567890123", "12345\u00E9", "12345\uFF16", "12345\n", "12345\u007F", "1234\u0000\u0000"))
            assertFalse(RomanianCEI.acceptsPin(pin.toCharArray()))
        assertEquals(6, RomanianCEI.PIN_MINIMUM)
        assertEquals(12, RomanianCEI.PIN_MAXIMUM)
        // The card access number: exactly the six digits on the card's front. What a PIN may be, it may not.
        assertTrue(RomanianCEI.accepts("012345"))
        for (number in listOf("", "12345", "1234567", "12345a", "12345 ", "Ab3\$ef", "246810246810", "12345\uFF16"))
            assertFalse(number, RomanianCEI.accepts(number))
        // A long PIN is not taken for an access number: the channel is never opened with it.
        val card = TestCeiCard(contactless = true)
        assertThrows(CardError.Protocol::class.java) { ContactlessEid.identify(card, "246810246810", expectingRomanian = true) }
        assertTrue(card.commands.isEmpty())
    }

    @Test fun theSigningPinMayBeLongerThanSixAndHoldLetters() {
        for (contactless in listOf(false, true)) {
            for ((pin, block) in listOf("Ab3\$efgh90" to "41623324656667683930FFFF", "246810246810" to "323436383130323436383130")) {
                val card = TestCeiCard(contactless).apply { this.pin = pin }
                val digest = ByteArray(48) { 0x31 }
                val signature = operation(card).signSha384(digest, certificate, pin.toCharArray())
                assertTrue(CeiSignature.verify(signature, digest, certificate))
                assertEquals("The PIN as ASCII, filled to twelve bytes with FF", listOf("00200005$block"), sent(card).filter { it.startsWith("0020") })
                assertEquals(1, card.attempts)
            }
            // The same through the standard path: the PIN the person typed reaches the card as it is.
            val card = TestCeiCard(contactless).apply { pin = "Semnez-2026!" }
            val tapped = if (contactless) ContactlessEid.identify(card, TestCeiCard.ACCESS_NUMBER) else null
            val service = service(Tsa()) { tapped?.transport ?: card.local() }
            val signed = service.signPdf(Document("a.pdf", pdf), Asked("Semnez-2026!"), null, if (contactless) null else "test", Sha.sha1(certificate).toHex()).output
            assertTrue(OfflineValidator().verifyPdf(signed).single().let { it.signatureOk && it.integrityOk })
            assertEquals(listOf(verifyCommand("Semnez-2026!")), sent(card).filter { it.startsWith("0020") })
            // One character off is a wrong PIN: one attempt, nothing signed.
            val wrong = TestCeiCard(contactless).apply { pin = "Semnez-2026!" }
            assertThrows(CardError.WrongPin::class.java) { operation(wrong).signSha384(ByteArray(48), certificate, "Semnez-2026?".toCharArray()) }
            assertEquals(1, wrong.attempts)
            assertEquals(0, wrong.signatures)
            assertFalse(sent(wrong).any { it.startsWith("0022") })
        }
    }

    @Test fun aCardThatRefusesAFormIsAskedTheNextWithThePinItJustAccepted() {
        val forms = CeiSigningCommand.signing
        // The commands are the ones of spec/country-profiles.md, in its order; the card of the tests holds its own copy.
        assertEquals(TestCeiCard.FORMS, forms.map { (it.selection.copyOf(4) + it.selection.copyOfRange(5, it.selection.size)).toHex().uppercase() })
        assertEquals(listOf("002241A4098004FF20080084018E", "002241B6098004FF15080084018E", "002241B60384018E", "002241B60680010484018E"),
            forms.map { it.selection.toHex().uppercase() })
        assertEquals(listOf("00880000", "002A9E9A", "002A9E9A", "002A9E9A"), forms.map { it.header.toHex().uppercase() })
        assertEquals(listOf(false, true, true, true), forms.map { it.asksPinAgain })
        for (contactless in listOf(false, true)) {
            // Each later form alone: the earlier ones are refused, then the key is chosen, the PIN the card has
            // accepted goes once more, and the card signs.
            for (index in 1 until forms.size) {
                val card = TestCeiCard(contactless).apply { accepted = setOf(index) }
                val digest = ByteArray(48) { index.toByte() }
                val signature = operation(card).signSha384(digest, certificate, "123456".toCharArray())
                assertTrue(CeiSignature.verify(signature, digest, certificate))
                val sent = sent(card)
                assertEquals(TestCeiCard.FORMS.take(index + 1), sent.drop(1).take(index + 1))
                assertEquals(listOf("00200005", "002A9E9A"), sent.takeLast(2).map { it.take(8) })
                assertEquals("00" + "2A9E9A" + digest.toHex().uppercase(), sent.last())
                assertEquals(2, sent.count { it.startsWith("0020") })
                assertEquals("The same PIN both times", 1, sent.filter { it.startsWith("0020") }.toSet().size)
                assertEquals(2, card.attempts)
                assertEquals(1, card.signatures)
                assertFalse(sent.any { it.startsWith("0088") })
                assertEquals(index + 4, sent.size)
            }
            // A card that takes none of them: the PIN went once, nothing was signed, and the card's last word is told.
            val none = TestCeiCard(contactless).apply { accepted = emptySet() }
            val refusal = assertThrows(CardError.UnexpectedStatus::class.java) { operation(none).signSha384(ByteArray(48), certificate, "123456".toCharArray()) }
            assertEquals(0x6A80, refusal.sw)
            assertEquals(listOf(verifyCommand("123456")) + TestCeiCard.FORMS, sent(none))
            assertEquals(1, none.attempts)
            assertEquals(0, none.signatures)
            // A successful status can mean the card signed even if the response is incomplete.
            for (size in listOf(0, 95, 97)) {
                val short = TestCeiCard(contactless).apply {
                    accepted = setOf(0, 1, 2, 3)
                    signer = { ByteArray(size) }
                }
                assertThrows(CardError.Protocol::class.java) {
                    operation(short).signSha384(ByteArray(48), certificate, "123456".toCharArray())
                }
                assertEquals(listOf("00200005", "002241A4", "00880000"), sent(short).map { it.take(8) })
                assertEquals(1, short.attempts)
            }
        }
    }

    @Test fun aPinRefusedOnTheSecondAskOrAForeignSignatureStopsAtOnce() {
        for (contactless in listOf(false, true)) {
            // The key is chosen and the card then refuses the PIN it accepted a moment ago: nothing more is sent.
            var card = TestCeiCard(contactless).apply { accepted = setOf(1, 2, 3); laterPinStatus = 0x63C2 }
            assertEquals(2, assertThrows(CardError.WrongPin::class.java) { operation(card).signSha384(ByteArray(48), certificate, "123456".toCharArray()) }.remaining)
            assertEquals(listOf("00200005", "002241A4", "002241B6", "00200005"), sent(card).map { it.take(8) })
            assertEquals(2, card.attempts)
            assertEquals(0, card.signatures)
            for (status in listOf(0x63C0, 0x6983)) {
                card = TestCeiCard(contactless).apply { accepted = setOf(2); laterPinStatus = status }
                assertThrows(CardError.PinBlocked::class.java) { operation(card).signSha384(ByteArray(48), certificate, "123456".toCharArray()) }
                assertEquals("00200005", sent(card).last().take(8))
                assertEquals(2, card.attempts)
                assertEquals(0, card.signatures)
            }
            // Any other answer to the second ask ends the operation as well: the PIN is not sent a third time.
            card = TestCeiCard(contactless).apply { accepted = setOf(1, 2, 3); laterPinStatus = 0x6982 }
            assertEquals(0x6982, assertThrows(CardError.UnexpectedStatus::class.java) {
                operation(card).signSha384(ByteArray(48), certificate, "123456".toCharArray())
            }.sw)
            assertEquals(2, card.attempts)
            assertEquals(2, sent(card).count { it.startsWith("0022") })
            assertEquals(0, card.signatures)
            // Ninety-six bytes that are not this certificate's signature are not a reason to try another form.
            card = TestCeiCard(contactless).apply { accepted = setOf(0, 1, 2, 3); signer = { ByteArray(96) { 7 } } }
            assertThrows(CardError.Protocol::class.java) { operation(card).signSha384(ByteArray(48), certificate, "123456".toCharArray()) }
            assertEquals(listOf("00200005", "002241A4", "00880000"), sent(card).map { it.take(8) })
            assertEquals(1, card.attempts)
            // A lost connection while the card signs ends the operation too.
            card = TestCeiCard(contactless).apply { accepted = setOf(0, 1, 2, 3); signer = { throw CardError.CardNotResponding() } }
            assertThrows(CardError.CardNotResponding::class.java) { operation(card).signSha384(ByteArray(48), certificate, "123456".toCharArray()) }
            assertEquals(1, sent(card).count { it.startsWith("0022") })
            assertEquals(1, card.attempts)
        }
    }

    @Test fun anotherProgramsTimestampOnARomanianSignatureIsStillRead() {
        // This app adds none, and a document signed elsewhere may carry one: the validator reports it.
        val tsa = Tsa()
        val signed = PadesCmsSigner(tsa).signRomanian(pdf, certificate, software(), PdfSignatureReason.Standard, null) { tsa.timestamp(Sha.sha256(it)) }
        val report = OfflineValidator().verifyPdf(signed).single()
        assertTrue(report.integrityOk && report.signatureOk)
        assertNotNull(report.timestampTime)
        assertEquals("PAdES-B-T", report.level)
        assertEquals(1, tsa.requests)
        // The signer the apps use asks for none.
        val plain = OfflineValidator().verifyPdf(PadesCmsSigner(tsa).signRomanian(pdf, certificate, software())).single()
        assertTrue(plain.integrityOk && plain.signatureOk)
        assertNull(plain.timestampTime)
        assertEquals("PAdES-B-B", plain.level)
        assertEquals(1, tsa.requests)
    }

    @Test fun aRomanianCardIsOfferedThePlainFormsOnly() {
        assertEquals(listOf(SignFormat.PadesT, SignFormat.XadesBes), SignFormat.options(isPdf = true, romanian = true))
        assertEquals(listOf(SignFormat.XadesBes), SignFormat.options(isPdf = false, romanian = true))
        assertEquals(SignFormat.PadesT, SignFormat.default(isPdf = true, romanian = true))
        assertEquals("Another file is signed as plain XAdES", SignFormat.XadesBes, SignFormat.default(isPdf = false, romanian = true))
        assertEquals(listOf(SignFormat.PadesT, SignFormat.XadesBes, SignFormat.XadesBes, SignFormat.XadesBes), SignFormat.entries.map { it.available(romanian = true) })
        assertEquals(listOf("PAdES-B-B", "XAdES-BES", "XAdES-BES", "XAdES-BES"), SignFormat.entries.map { it.label(romanian = true) })
        // A Moldovan card keeps every form and every name.
        assertEquals(SignFormat.entries.toList(), SignFormat.options(isPdf = true))
        assertEquals(listOf(SignFormat.XadesBes, SignFormat.XadesT, SignFormat.XadesC), SignFormat.options(isPdf = false))
        assertEquals(SignFormat.XadesT, SignFormat.default(isPdf = false))
        assertEquals(SignFormat.entries.toList(), SignFormat.entries.map { it.available(romanian = false) })
        assertEquals(SignFormat.entries.map { it.label }, SignFormat.entries.map { it.label(romanian = false) })
        // The standard call with a chosen format: what the card cannot make is refused, not made as something else.
        val card = TestCeiCard()
        val service = service(Tsa()) { card.local() }
        val sha1 = Sha.sha1(certificate).toHex()
        val document = Document("contract.txt", "Synthetic document".toByteArray())
        for (format in listOf(SignFormat.XadesT, SignFormat.XadesC)) {
            assertThrows(RomanianCeiError.Unavailable::class.java) { service.sign(document, format, Asked(), null, "test", sha1) }
        }
        assertEquals(0, card.attempts)
        assertEquals("XAdES-BES", service.sign(document, SignFormat.XadesBes, Asked(), null, "test", sha1).format)
        assertEquals("PAdES-B-B", service.sign(Document("a.pdf", pdf), SignFormat.PadesT, Asked(), null, "test", sha1).format)
    }

    @Test fun xadesUsesTheCardsOwnAlgorithmAndTheStandardPath() {
        val tsa = Tsa()
        val sessions = mutableListOf<TestCeiCard>()
        val service = service(tsa) { TestCeiCard().also(sessions::add).local() }
        val sha1 = Sha.sha1(certificate).toHex()
        val document = Document("contract.txt", "Synthetic document".toByteArray())
        val level = XadesLevel.BES
        for (packaging in listOf(XadesPackaging.Detached, XadesPackaging.Enveloping)) {
            // The portals ask for SHA-1 or SHA-256. The card's key decides, not the request.
            val result = service.signXades(listOf(document), level, packaging, Asked(), null, "test", sha1, XadesDigest.SHA1)
            val text = result.output.toString(Charsets.UTF_8)
            assertTrue(text.contains("xmldsig-more#ecdsa-sha384"))
            assertTrue(text.contains("xmldsig-more#sha384"))
            assertFalse(text.contains("rsa-sha") || text.contains("xmldsig#sha1"))
            assertEquals("XAdES-${level.name}", result.format)
            val report = OfflineValidator().verifyXades(result.output, listOf(document)).single()
            assertTrue("$level $packaging", report.integrityOk && report.signatureOk)
            assertEquals(false, report.chainOk)
            assertNull(report.timestampTime)
            assertFalse(text.contains("SignatureTimeStamp"))
            assertEquals("XAdES-${level.name}", report.level)
            if (packaging == XadesPackaging.Detached) {
                assertFalse(OfflineValidator().verifyXades(result.output, listOf(Document("contract.txt", "Another document".toByteArray()))).single().integrityOk)
            }
            // One changed character in the signature value is not a signature.
            val at = text.indexOf('>', text.indexOf("<ds:SignatureValue")) + 60
            val changed = text.substring(0, at) + (if (text[at] == 'A') 'B' else 'A') + text.substring(at + 1)
            assertFalse(OfflineValidator().verifyXades(changed.toByteArray(), listOf(document)).single().signatureOk)
        }
        assertEquals(2, sessions.sumOf { it.attempts })
        // The forms with time and with validation data belong to the Moldovan services: refused before anybody is
        // asked for a PIN and before the card is asked for anything but which card it is.
        for (refusedLevel in listOf(XadesLevel.T, XadesLevel.C)) {
            val refused = Asked()
            assertThrows(refusedLevel.name, RomanianCeiError.Unavailable::class.java) {
                service.signXades(listOf(document), refusedLevel, XadesPackaging.Detached, refused, null, "test", sha1)
            }
            assertTrue(refused.requests.isEmpty())
            assertEquals(0, sessions.last().attempts)
            assertFalse(sessions.last().commands.any { it.u8(1) in secret })
            assertEquals("The probe's four questions and nothing more", 4, sessions.last().commands.size)
            assertTrue(sessions.last().closed)
        }
        assertEquals(0, tsa.requests)
        // The Moldovan card keeps its own algorithms: the Romanian one is never a choice.
        assertEquals(XadesDigest.SHA256, XadesDigest.fromRequested("SHA-384"))
        assertEquals(48, XadesDigest.SHA384.digestInfo(byteArrayOf(1)).size)
    }

    // ------------------------------------------------------------------ NFC

    @Test fun anNfcCardIsIdentifiedWithoutAnyoneChoosingACountry() {
        // Unknown card, no access number: the app learns that it is a CEI, and the card was asked for nothing secret.
        var card = TestCeiCard(contactless = true)
        assertThrows(RomanianCeiError.AccessNumberRequired::class.java) { ContactlessEid.identify(card) }
        assertFalse(card.commands.any { it.u8(1) in secret })
        assertEquals(0, card.attempts)
        // With the number: one channel, the signing certificate, still no PIN.
        card = TestCeiCard(contactless = true)
        val found = ContactlessEid.identify(card, "012345")
        assertTrue(found.certificate.isRomanianCEI)
        assertArrayEquals(certificate, found.certificate.der)
        assertNotNull(found.session)
        assertSame(found.session, found.transport)
        assertEquals(0, card.attempts)
        assertTrue("The certificate is read inside the channel", card.commands.filter { it.takeLast(2) == listOf(0xCE.toByte(), 0x8E.toByte()) }.all { it.u8(0) == 0x0C })
        // The card names itself (Android hands over its historical bytes): the Moldovan questions are not asked.
        card = TestCeiCard(contactless = true).apply { atr = "80738421E055697800008083079000".decodeHex() }
        assertThrows(RomanianCeiError.AccessNumberRequired::class.java) { ContactlessEid.identify(card) }
        assertTrue(card.commands.isEmpty())
        ContactlessEid.identify(card, "012345").session!!.end()
        assertFalse(card.commands.any { it.u8(1) == 0xA4 && it.size > 4 && it.u8(2) == 2 && it.takeLast(2) == listOf(0.toByte(), 1.toByte()) })
        // A wrong number is said to be wrong. It is not a PIN and spends none.
        card = TestCeiCard(contactless = true)
        assertThrows(RomanianCeiError.AccessNumberRejected::class.java) { ContactlessEid.identify(card, "111111", expectingRomanian = true) }
        assertEquals(0, card.attempts)
        assertFalse(card.commands.any { it.u8(1) == 0x20 })
        card = TestCeiCard(contactless = true)
        assertThrows(RomanianCeiError.AccessNumberRejected::class.java) { ContactlessEid.identify(card, "111111") }
        // A valid channel followed by an unavailable certificate is not evidence of a wrong number.
        card = TestCeiCard(contactless = true).apply {
            refusal = { ins, data -> if (ins == 0xA4 && data.contentEquals("CE8E".decodeHex())) 0x6A82 else null }
        }
        assertEquals(0x6A82, assertThrows(CardError.UnexpectedStatus::class.java) {
            ContactlessEid.identify(card, "012345", expectingRomanian = true)
        }.sw)
        assertEquals(0, card.attempts)
        // Something that is not six digits is never sent to a card.
        card = TestCeiCard(contactless = true)
        assertThrows(CardError.Protocol::class.java) { ContactlessEid.identify(card, "12345", expectingRomanian = true) }
        assertTrue(card.commands.isEmpty())
        // A lost connection stays what it is: no other profile is tried.
        val lost = object : ApduTransport {
            var sent = 0
            override val readerName = "lost"
            override fun transmit(apdu: ByteArray): ByteArray { sent++; throw CardError.CardNotResponding() }
            override fun close() {}
        }
        assertThrows(CardError.CardNotResponding::class.java) { ContactlessEid.identify(lost) }
        assertEquals(1, lost.sent)
        // The Moldovan card answers its own question and is never asked for an access number.
        val simulated = SimulatedCard(SpecFiles.cardCrypto, TestCertificates.mdQSign)
        val eid = ContactlessEid.identify(object : ApduTransport by simulated {}, null)
        assertFalse(eid.certificate.isRomanianCEI)
        assertArrayEquals(TestCertificates.mdQSign, eid.certificate.der)
        assertNull(eid.session)
        assertFalse(simulated.plainLog.any { it.substring(2, 4) == "86" || it.contains("011C") || it.startsWith("0082") })
        // A recognised USB token is not an identity card, whatever was expected.
        val token = TestCeiCard(contactless = true).apply { atr = "3BD518008131FE7D8073C82110F4".decodeHex() }
        assertThrows(UnsupportedTokenException::class.java) { ContactlessEid.identify(token, "012345", expectingRomanian = true) }
        assertTrue(token.commands.isEmpty())
    }

    @Test fun oneNfcPresentationSignsSeveralDocumentsOverOneChannel() {
        for (mirrored in listOf(true, false)) {
            val tsa = Tsa()
            val card = TestCeiCard(contactless = true).apply { mirrorsStatus = mirrored }
            val tapped = ContactlessEid.identify(card, "012345")
            val session = tapped.session!!
            assertArrayEquals(certificate, session.certificate)
            assertFalse("The certificate is read inside the channel before any PIN", card.commands.any { it.u8(1) == 0x20 })
            val handshakes = card.commands.count { it.u8(1) == 0x86 }
            val service = service(tsa) { tapped.transport }
            val sha1 = tapped.certificate.sha1Hex
            val asked = Asked()
            val second = BatchConsent(asked, listOf("a.pdf", "b.pdf"), CardSigningService.FORMAT_PADES_B, sha1).use { batch ->
                val first = service.signPdf(Document("a.pdf", pdf), batch, null, null, sha1).output
                service.signPdf(Document("b.pdf", first), batch, null, null, sha1).output
            }
            assertEquals(1, asked.requests.size)
            assertEquals(2, OfflineValidator().verifyPdf(second).count { it.signatureOk && it.integrityOk && it.timestampTime == null && it.level == "PAdES-B-B" })
            assertEquals("One PACE run serves the batch", handshakes, card.commands.count { it.u8(1) == 0x86 })
            assertEquals(2, card.attempts)
            assertEquals(2, card.commands.count { it.u8(1) == 0x88 })
            assertEquals("The first form is accepted: no other is asked", 0, card.commands.count { it.u8(1) == 0x2A })
            assertEquals(List(2) { "002241A4" + "8004FF20080084018E" }, sent(card).filter { it.startsWith("0022") })
            assertTrue(card.commands.filter { it.u8(1) in setOf(0x20, 0x22, 0x88) && !(it.u8(1) == 0x22 && it.u8(2) == 0xC1) }.all { it.u8(0) == 0x0C })
            assertFalse("The connection belongs to whoever opened it", card.closed)
            // Another card's identity on this channel stops before the PIN.
            assertThrows(CardError.CardChanged::class.java) { service.signPdf(Document("c.pdf", pdf), Asked(), null, null, moldovan.sha1Hex) }
            assertEquals(2, card.attempts)
            // A wrong PIN is told with its counter, under the channel's protection. It is one attempt.
            card.pinStatus = 0x63C1
            assertEquals(1, assertThrows(CardError.WrongPin::class.java) { service.signPdf(Document("c.pdf", pdf), Asked(), null, null, sha1) }.remaining)
            assertEquals(3, card.attempts)
            assertEquals(2, card.signatures)
            session.end()
            assertThrows(CardError.Protocol::class.java) { service.signPdf(Document("c.pdf", pdf), Asked(), null, null, sha1) }
            assertEquals(3, card.attempts)
            assertEquals("Nothing about a Romanian signature goes to the timestamp service", 0, tsa.requests)
        }
    }

    @Test fun aChannelThatTheCardLeavesIsNotUsedAgain() {
        val card = TestCeiCard(contactless = true)
        val tapped = ContactlessEid.identify(card, "012345")
        val service = service(Tsa()) { tapped.transport }
        // The card answers outside the channel (it dropped it): the operation stops and nothing is sent again.
        card.bareStatus = 0x6988
        assertThrows(CardError.SmOutOfSync::class.java) { service.signPdf(Document("a.pdf", pdf), Asked(), null, null, tapped.certificate.sha1Hex) }
        val sent = card.transmits
        card.bareStatus = null
        assertThrows(CardError.Protocol::class.java) { service.signPdf(Document("a.pdf", pdf), Asked(), null, null, tapped.certificate.sha1Hex) }
        assertEquals(sent, card.transmits)
        assertEquals(0, card.attempts)
    }

    // ------------------------------------------------------------------ photo, handwritten signature, stamp

    @Test fun pairedReadSharesOnlyTheBoundChipFiles() {
        val card = TestCeiCard(contactless = true)
        val expected = CertificateSummary.eid(TestCeiCard.certificate)
        val images = RomanianCEI.readImages(card, "012345", expected, forPhone = true)
        val transfer = java.nio.ByteBuffer.wrap(requireNotNull(images.phonePayload))
        fun take(size: Int) = ByteArray(size).also { transfer.get(it) }
        assertArrayEquals("CEI1".toByteArray(), take(4))
        assertArrayEquals(java.security.MessageDigest.getInstance("SHA-256").digest(TestCeiCard.certificate), take(32))
        for (name in listOf("sod", "dg1", "dg2", "dg7")) {
            assertArrayEquals(bytes(name), take(transfer.int))
        }
        assertEquals(0, transfer.remaining())
        assertEquals(0, card.attempts)
    }

    @Test fun imagesAndTheHandwrittenSignatureOverBothTransports() {
        for (contact in listOf(true, false)) {
            val card = TestCeiCard(contactless = !contact)
            val transport: ApduTransport = if (contact) card.local() else card
            val expected = if (contact) service(Tsa()) { card.local() }.certificates("test").single() else null
            val images = RomanianCEI.readImages(transport, "012345", expected)
            assertNull(images.phonePayload)
            assertTrue(images.certificate.isRomanianCEI)
            val details = RomanianImages.restore(images.certificate, images.savedDetails(), null)
            assertNull(details.handwriting)
            assertArrayEquals(images.portrait, details.portrait)
            val custom = RomanianImages.restore(images.certificate, null, images.handwriting)
            assertNull(custom.document)
            assertArrayEquals(images.handwriting, custom.handwriting)
            assertThrows(IllegalArgumentException::class.java) { RomanianImages.restore(images.certificate, null, byteArrayOf(0)) }
            assertThrows(IllegalArgumentException::class.java) { RomanianImages.restore(moldovan, null, images.handwriting) }
            assertArrayEquals(bytes("jpeg"), images.portrait)
            assertArrayEquals(bytes("jpeg"), images.handwriting)
            assertEquals("Reading the pictures asks for no PIN", 0, card.attempts)

            // The handwritten signature is one more picture the stamp can show: for this card, on this document.
            val placement = images.placement(PdfStampEmblem.Raster(2, 1, intArrayOf(-1, 0xFF000000.toInt()))).boundTo(pdf)
            assertTrue(placement.isHandwritten && placement.isHandwritingOf(certificate))
            assertFalse(placement.isHandwritingOf(TestCertificates.mdQSign) || placement.isHandwritingOf(null))
            assertNull(StampPdf.reusable(placement, pdf))
            val tsa = Tsa()
            val tapped = if (contact) null else ContactlessEid.identify(card, "012345")
            val service = service(tsa) { tapped?.transport ?: card.local() }
            val reader = if (contact) "test" else null
            val sha1 = images.certificate.sha1Hex
            val signed = service.signPdfVisible(Document("a.pdf", pdf), Asked(), placement, null, reader, sha1).output
            assertEquals(1, card.attempts)
            val report = OfflineValidator().verifyPdf(signed).single()
            assertTrue(report.signatureOk && report.integrityOk)
            assertNull(report.timestampTime)
            assertEquals(0, tsa.requests)
            val text = signed.toString(Charsets.ISO_8859_1)
            assertTrue(text.contains("/SMask"))
            assertFalse(text.contains("/Location(Moldova)"))
            // The picture of another card's holder stops the signature before the PIN.
            val other = placement.copy(handwritingCertificate = "00")
            val unasked = Asked()
            assertThrows(CardError.Format::class.java) { service.signPdfVisible(Document("a.pdf", pdf), unasked, other, null, reader, sha1) }
            assertEquals(1, card.attempts)
        }
    }

    @Test fun alteredImagesAndAWrongAccessNumberNeverReachAPin() {
        val invalid = TestCeiCard(contactless = true).apply { files.getValue(0x107)[10] = 0 }
        assertThrows(IllegalArgumentException::class.java) { RomanianCEI.readImages(invalid, "012345", null) }
        assertEquals(0, invalid.attempts)
        val card = TestCeiCard(contactless = true)
        assertThrows(CardError.UnexpectedStatus::class.java) { RomanianCEI.readImages(card, "123456", null) }
        assertEquals(0, card.attempts)
        // In a reader the pictures are read for the card the person sees, never for an unnamed one.
        assertThrows(IllegalArgumentException::class.java) { RomanianCEI.readImages(TestCeiCard().local(), "012345", moldovan) }
    }

    /** Through a reader's contacts a card may say "61 xx" and keep a protected answer until it is fetched. */
    @Test fun aProtectedAnswerThatWaitsInTheCardIsFetchedThroughAReader() {
        val expected = service(Tsa()) { TestCeiCard().local() }.certificates("test").single()
        val card = TestCeiCard().apply { handsAnswersOverInParts = true }
        val images = RomanianCEI.readImages(card.local(), "012345", expected)
        assertArrayEquals(bytes("jpeg"), images.portrait)
        assertArrayEquals(bytes("jpeg"), images.handwriting)
        assertTrue("The waiting answers were fetched", card.commands.any { it[1] == 0xC0.toByte() })
        assertEquals("Reading the pictures asks for no PIN", 0, card.attempts)

        // Over NFC an answer comes whole: such a status is not followed there.
        val nfc = TestCeiCard(contactless = true).apply { handsAnswersOverInParts = true }
        assertThrows(Exception::class.java) { RomanianCEI.readImages(nfc, "012345", null) }
        assertFalse(nfc.commands.any { it[1] == 0xC0.toByte() })
    }

    @Test fun aCardThatDoesNotGiveItsPhotoThroughTheReaderSaysSoAndIsSentNoPin() {
        val expected = service(Tsa()) { TestCeiCard().local() }.certificates("test").single()
        fun hex(bytes: ByteArray) = bytes.toHex().uppercase()
        // What a card refuses when it keeps the travel application for its antenna: each step on its own.
        val steps: Map<String, (Int, ByteArray) -> Int?> = mapOf(
            "the master file" to { ins, data -> if (ins == 0xA4 && hex(data) == "3F00") 0x6A82 else null },
            "the public access file" to { ins, data -> if (ins == 0xA4 && hex(data) == "011C") 0x6A82 else null },
            "reading the public access file" to { ins, _ -> if (ins == 0xB0) 0x6982 else null },
            "the key agreement's parameters" to { ins, _ -> if (ins == 0x22) 0x6A88 else null },
            "the key agreement" to { ins, _ -> if (ins == 0x86) 0x6985 else null },
            "the key agreement, by another word" to { ins, _ -> if (ins == 0x86) 0x6982 else null },
            "the travel application" to { ins, data -> if (ins == 0xA4 && hex(data) == "A0000002471001") 0x6A82 else null },
        )
        for ((step, refuses) in steps) {
            val card = TestCeiCard()
            var refusedAt = -1
            card.refusal = { ins, data -> refuses(ins, data)?.also { if (refusedAt < 0) refusedAt = card.transmits } }
            assertThrows(step, RomanianCeiError.ContactlessOnly::class.java) { RomanianCEI.readImages(card.local(), "012345", expected) }
            assertTrue(step, refusedAt > 0)
            assertEquals("$step: one attempt, and nothing is sent after the card refused", refusedAt, card.transmits)
            assertEquals("$step: no PIN", 0, card.attempts)
            assertTrue(step, card.commands.none { (it[1].toInt() and 0xFF) == 0x20 })
            assertEquals(0, card.signatures)

            // Held to a phone the same answers stay what they were: this word is about the reader only.
            val held = TestCeiCard(contactless = true).apply { refusal = refuses }
            val error = assertThrows(step, CardError::class.java) { RomanianCEI.readImages(held, "012345", null) }
            assertNotNull(step, error.refusal)
            assertEquals(0, held.attempts)
        }
        // The card leaves the channel when the travel application is asked for: the same word.
        val dropped = TestCeiCard().apply { bareStatus = 0x6A82 }
        assertThrows(RomanianCeiError.ContactlessOnly::class.java) { RomanianCEI.readImages(dropped.local(), "012345", expected) }
        assertEquals(0, dropped.attempts)
    }

    @Test fun aWrongNumberALostCardAndAlteredPicturesThroughAReaderStayWhatTheyAre() {
        val expected = service(Tsa()) { TestCeiCard().local() }.certificates("test").single()
        // A wrong access number: the card says 63xx to the key agreement. That is about the number, as over NFC.
        val card = TestCeiCard()
        val wrong = assertThrows(CardError.UnexpectedStatus::class.java) { RomanianCEI.readImages(card.local(), "123456", expected) }
        assertEquals(0x6300, wrong.sw)
        assertEquals(0, card.attempts)
        // The same word with a count, to the parameters or to a later step.
        for (instruction in listOf(0x22, 0x86)) {
            val counted = TestCeiCard().apply { refusal = { ins, _ -> if (ins == instruction) 0x63C2 else null } }
            assertEquals(0x63C2, assertThrows(CardError.UnexpectedStatus::class.java) { RomanianCEI.readImages(counted.local(), "012345", expected) }.sw)
            assertEquals(0, counted.attempts)
        }
        // A lost connection is a lost connection at every step.
        for (instruction in listOf(0xA4, 0xB0, 0x22, 0x86)) {
            val lost = TestCeiCard().apply { refusal = { ins, _ -> if (ins == instruction) throw CardError.CardNotResponding() else null } }
            assertThrows(CardError.CardNotResponding::class.java) { RomanianCEI.readImages(lost.local(), "012345", expected) }
            assertEquals(0, lost.attempts)
        }
        // An access file that names nothing this app knows, and pictures that were altered: answers that are not valid.
        val unknown = TestCeiCard().apply { files[0x11C] = "3100".decodeHex() }
        assertThrows(Exception::class.java) { RomanianCEI.readImages(unknown.local(), "012345", expected) }.let {
            assertFalse("$it", it is RomanianCeiError)
        }
        val altered = TestCeiCard().apply { files.getValue(0x107)[10] = 0 }
        assertThrows(IllegalArgumentException::class.java) { RomanianCEI.readImages(altered.local(), "012345", expected) }
        assertEquals(0, altered.attempts)
        // A card with everything in place still gives them, and is sent no PIN.
        val card2 = TestCeiCard()
        assertNotNull(RomanianCEI.readImages(card2.local(), "012345", expected).handwriting)
        assertEquals(0, card2.attempts)
    }

    @Test fun theStampOfARomanianCardNamesNoMoldovanPlaceAndNeverShowsItsArms() {
        val date = java.time.ZonedDateTime.parse("2026-10-25T19:30:00+02:00")
        for (language in PdfStampLanguage.entries) {
            val plain = language.lines("Ion Test", date, "Avizat", true)
            val romanian = language.lines("Ion Test", date, "Avizat", true, romanian = true)
            assertEquals(6, plain.size)
            assertEquals(listOf(plain[0], plain[1], plain[2], plain[5]), romanian)
            assertEquals(romanian.dropLast(1), language.lines("Ion Test", date, "Avizat", false, romanian = true))
            assertNotEquals(PdfSignatureReason.STANDARD_TEXT, PdfSignatureReason.Standard.forRomania(language).text(language))
            assertEquals(PdfSignatureReason.Approved, PdfSignatureReason.Approved.forRomania(language))
            assertEquals(PdfSignatureReason.Custom("Acord"), PdfSignatureReason.Custom("Acord").forRomania(language))
        }
        val art = StampPdf.artwork(PdfStampPlacement(emblem = PdfStampEmblem.None, romanian = true), "Avizat", "Ion Test", date) { 9 }
        assertTrue(art.content.startsWith("q 0.08 0.21 0.44 rg 0 0 3 96 re f 0 g\n"))
        assertEquals(4, Regex(" Tj ET").findAll(art.content).count())
        assertTrue(PdfStampPlacement(emblem = PdfStampEmblem.None, romanian = true).preview("Ion Test", date).toString(Charsets.ISO_8859_1).startsWith("%PDF-"))

        // The standard editor's stamp, signed by a CEI: the text stamp without the Moldovan coat of arms.
        val card = TestCeiCard()
        val service = service(Tsa()) { card.local() }
        val sha1 = Sha.sha1(certificate).toHex()
        val stamped = service.signPdf(Document("a.pdf", pdf), Asked(), PdfSignatureReason.Standard,
            PdfStampPlacement(language = PdfStampLanguage.EN).boundTo(pdf), null, "test", sha1).output
        val text = stamped.toString(Charsets.ISO_8859_1)
        assertTrue(OfflineValidator().verifyPdf(stamped).single().let { it.signatureOk && it.integrityOk })
        assertTrue(text.contains("/Reason(Electronic signature)"))
        assertFalse("No picture: the coat of arms is the Moldovan card's", text.contains("/XObject << /E "))
        assertTrue(text.contains("/Subtype /Widget"))
        // The same placement signed by the Moldovan signer keeps everything it had.
        val keys = KeyPairGenerator.getInstance("RSA").run { initialize(2048); generateKeyPair() }
        val leaf = TestCertificates.selfSigned(keys, "Test Semnatar")
        val rsa = RawSigner { info -> Signature.getInstance("NONEwithRSA").run { initSign(keys.private); update(info); sign() } }
        val md = PadesCmsSigner(Tsa()).signVisible(pdf, leaf, emptyList(), rsa, PdfStampPlacement(language = PdfStampLanguage.EN).boundTo(pdf))
            .toString(Charsets.ISO_8859_1)
        assertTrue(md.contains("/Location(Moldova)") && md.contains("/Reason(MoldSign Signature)") && md.contains("/XObject << /E "))
        // A Moldovan signature never carries a Romanian card's handwritten signature.
        val handwriting = PdfStampPlacement(emblem = PdfStampEmblem.Raster(1, 1, intArrayOf(-1)), handwritingCertificate = Sha.sha256(leaf).toHex())
        assertThrows(CardError.Format::class.java) { PadesCmsSigner(Tsa()).signVisible(pdf, leaf, emptyList(), rsa, handwriting) }
        // The Romanian signer refuses a certificate that is not a CEI's, and a signer that knows none says so.
        assertThrows(CardError.Format::class.java) { PadesCmsSigner(Tsa()).signRomanian(pdf, leaf, rsa) }
        val unaware = object : PadesSigner {
            override fun sign(pdf: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner) = pdf
        }
        assertThrows(CardError.Format::class.java) { unaware.signRomanian(pdf, certificate, rsa) }
    }

    // ------------------------------------------------------------------ trust and mixed documents

    @Test fun onlyTheCeiAuthoritiesMakeARomanianSignerTrusted() {
        val top = RomanianTrust.root!!
        val sub = RomanianTrust.subordinate!!
        fun sha256(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).toHex().lowercase()
        assertEquals("b7a766f52218c8083e936f9ab085e97c67671ecd4fd3069b641c638072e44b1d", sha256(top))
        assertEquals("b512f92a6d156008d93ab5ff9690be874afc3401ce0306f477f187799593da80", sha256(sub))
        assertTrue(RomanianTrust.verifies(sub, top))
        assertTrue(RomanianTrust.verifies(top, top))
        assertFalse(RomanianTrust.verifies(top, sub))
        assertFalse("The authority is not its own leaf", RomanianTrust.isTrusted(sub))
        assertFalse(RomanianTrust.isTrusted(certificate))
        assertTrue(RomanianTrust.issuers(certificate).isEmpty())
        val changed = sub.copyOf().also { it[it.size - 20] = (it[it.size - 20].toInt() xor 1).toByte() }
        assertFalse(RomanianTrust.verifies(changed, top))
        assertFalse(RomanianTrust.isTrusted(TestCertificates.mdQSign))
        assertFalse(RomanianTrust.verifies(byteArrayOf(0x30, 0), top) || RomanianTrust.verifies(sub, byteArrayOf(1)))
        // The Moldovan chain says nothing about a Romanian signer, and the reverse.
        val signed = PadesCmsSigner(Tsa()).signRomanian(pdf, certificate, software())
        assertEquals(false, OfflineValidator(issuingCa = certificate, rootCa = certificate).verifyPdf(signed).single().chainOk)
    }

    @Test fun mixedMoldovanAndRomanianSignaturesKeepTheirOwnDigestsAndTheOriginalBytes() {
        val keys = KeyPairGenerator.getInstance("RSA").run { initialize(2048); generateKeyPair() }
        val leaf = TestCertificates.selfSigned(keys, "Test Semnatar")
        val tsa = Tsa()
        val first = PadesCmsSigner(tsa).sign(pdf, leaf, emptyList()) { info ->
            Signature.getInstance("NONEwithRSA").run { initSign(keys.private); update(info); sign() }
        }
        val second = PadesCmsSigner(tsa).signRomanian(first, certificate, software())
        assertArrayEquals(first, second.copyOf(first.size))
        val reports = OfflineValidator().verifyPdf(second)
        assertEquals(2, reports.size)
        assertTrue(reports.all { it.integrityOk && it.signatureOk })
        // The Moldovan signature keeps its timestamp; the Romanian one has none and asked for none.
        assertEquals(listOf("PAdES-B-T", "PAdES-B-B"), reports.map { it.level })
        assertEquals(listOf(true, false), reports.map { it.timestampTime != null })
        assertEquals(1, tsa.requests)
        assertTrue(OfflineValidator().verifyPdf(second + "\nunsigned extra bytes".toByteArray()).any { !it.integrityOk })
        // The signed attributes of a Romanian signature are a SET in DER order, and its digest is SHA-384.
        val parts = Cms.parse(cmsOf(second, 1))
        assertTrue(parts.ec384)
        assertEquals("2.16.840.1.101.3.4.2.2", parts.digestOid)
        val attributes = Der.read(parts.signedAttrsAsSet).children().map { it.encoded.toHex() }
        assertEquals(attributes.sorted(), attributes)
        assertFalse(Cms.parse(cmsOf(second, 0)).ec384)
        // A signature that does not verify with the certificate is never written into a document.
        assertThrows(CardError.Format::class.java) { PadesCmsSigner(tsa).signRomanian(pdf, certificate, { CeiSignature.der(ByteArray(96) { 1 }) }) }
    }

    @Test fun theSignatureCodecKeepsHighBitsAndRefusesOtherForms() {
        val raw = ByteArray(96) { if (it == 0 || it == 48) 0x80.toByte() else (it + 1).toByte() }
        val der = CeiSignature.der(raw)
        assertArrayEquals(raw, CeiSignature.raw(der))
        val small = ByteArray(96).also { it[47] = 5; it[95] = 0x7F }
        assertArrayEquals(small, CeiSignature.raw(CeiSignature.der(small)))
        assertEquals("3006020105" + "02017F", CeiSignature.der(small).toHex().uppercase())
        for (bad in listOf("3006020105" + "020100" + "00", "30070201050202007F", "3006020185" + "02017F", "3003020105", "3106020105" + "02017F", "30")) {
            assertThrows(bad, CardError.Protocol::class.java) { CeiSignature.raw(bad.decodeHex()) }
        }
        assertThrows(CardError.Protocol::class.java) { CeiSignature.der(ByteArray(95)) }
        assertThrows(CardError.Protocol::class.java) { CeiSignature.der(ByteArray(96)) }
        assertFalse(CeiSignature.verify(der, ByteArray(48), certificate) || CeiSignature.verify(der, ByteArray(32), certificate) ||
            CeiSignature.verify(der, ByteArray(48), TestCertificates.mdQSign))
    }

    // ------------------------------------------------------------------ fixtures

    /** The key of the synthetic certificate, used without a card. */
    private fun software() = RawSigner { digest -> CeiSignature.der(TestCeiCard.sign(digest)) }

    /** The CMS of the [index]-th signature of a signed PDF. */
    private fun cmsOf(signed: ByteArray, index: Int): ByteArray {
        val text = signed.toString(Charsets.ISO_8859_1)
        val match = Regex("""/Contents<([0-9a-f]+)>""").findAll(text).toList()[index]
        val bytes = match.groupValues[1].decodeHex()
        return bytes.copyOf(Der.read(bytes).end)
    }
}
