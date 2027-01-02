package md.moldsign.app.nfc

import android.app.Activity
import android.app.Application
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.application.ConsentBroker
import md.moldsign.app.application.DocumentDataProvider
import md.moldsign.app.application.DocumentOutputStore
import md.moldsign.app.application.PickedDocument
import md.moldsign.app.application.SignDocuments
import md.moldsign.app.application.SignItem
import md.moldsign.core.CardError
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ChainCerts
import md.moldsign.core.ConsentResult
import md.moldsign.core.Document
import md.moldsign.core.OfflineValidator
import md.moldsign.core.PadesCmsSigner
import md.moldsign.core.RomanianCeiError
import md.moldsign.core.SignFormat
import md.moldsign.core.TestCeiCard
import md.moldsign.core.TestEidCard
import md.moldsign.core.TrustServices
import md.moldsign.core.XadesDocumentSigner
import md.moldsign.core.decodeHex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.atomic.AtomicReference

/**
 * Signing over NFC with a Romanian identity card, through the same use case as a Moldovan card: the card says
 * which card it is, nobody chooses a country. A synthetic card only ([TestCeiCard]); its access number and PIN
 * are the fixture's. Nothing reaches a timestamp authority: [tsa] stands in its place and counts what it is asked,
 * which for a Romanian card is nothing.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class RomanianCardNfcTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    private val radio = FakeNfcRadio()
    private val controller = NfcSigningController(radio, app, scanTimeoutMs = 2_000)
    private val broker = ConsentBroker()
    private val cei = CertificateSummary.eid(TestCeiCard.certificate)
    private val moldovan = CertificateSummary.parse(ChainCerts.chain.first())

    /** What the access numbers kept on a device would be asked and told. */
    private class Book(var kept: String? = null) : AccessNumberBook {
        val accepted = mutableListOf<Pair<String, String>>()
        val rejected = mutableListOf<ByteArray>()
        override fun number(certificate: ByteArray) = kept
        override fun accepted(number: String, certificate: CertificateSummary) { accepted += number to certificate.sha1Hex }
        override fun rejected(certificate: ByteArray) { rejected += certificate }
    }

    private var timestamps = 0
    private val tsa = object : TrustServices {
        override fun timestamp(messageImprint: ByteArray): ByteArray {
            timestamps++
            return byteArrayOf(0x30, 0x0B, 0x06, 0x09, 0x2A, 0x86.toByte(), 0x48, 0x86.toByte(), 0xF7.toByte(), 0x0D, 0x01, 0x07, 0x02)
        }
        override fun fetchCrl(url: String): ByteArray = error("not used")
        override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = error("not used")
    }

    /** A one-page PDF with a correct cross-reference table. */
    private fun pdf(): ByteArray {
        val out = StringBuilder("%PDF-1.4\n")
        val offsets = mutableListOf<Int>()
        listOf("<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>").forEachIndexed { index, body ->
            offsets += out.length
            out.append("${index + 1} 0 obj\n$body\nendobj\n")
        }
        val start = out.length
        out.append("xref\n0 4\n0000000000 65535 f \n")
        offsets.forEach { out.append("%010d 00000 n \n".format(it)) }
        out.append("trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n")
        return out.toString().toByteArray(Charsets.ISO_8859_1)
    }

    private val inputs = object : DocumentDataProvider {
        override fun document(item: PickedDocument) =
            Document(item.name, if (item.name.endsWith(".pdf")) pdf() else "text".toByteArray())
    }
    private val saved = mutableListOf<Pair<String, ByteArray>>()
    private val store = DocumentOutputStore { name, _, bytes -> saved += name to bytes; Uri.EMPTY }
    private val events = mutableListOf<SignDocuments.Event>()

    private fun item(name: String, format: SignFormat = SignFormat.PadesT) =
        SignItem(PickedDocument(Uri.parse("test://$name"), name, 10, if (name.endsWith(".pdf")) "application/pdf" else "text/plain"), format)

    private fun signer(book: Book?) =
        NfcSignDocuments(controller, broker, inputs, store, PadesCmsSigner(tsa), XadesDocumentSigner(tsa), numbers = book)

    /** The card at the antenna; held there, so a second scan finds it again. */
    private fun present(iso: FakeIsoDep): FakeTag = FakeTag("card", iso).also {
        radio.cardOnEnable = it
        radio.representOnIgnore = it
        controller.resumed(activity)
    }

    /** Answers each PIN sheet in turn from another thread, as the UI would. */
    private fun answer(vararg sheets: (ConsentBroker.PendingConsent) -> Unit): Thread = Thread {
        var last: ConsentBroker.PendingConsent? = null
        for (sheet in sheets) {
            val end = System.currentTimeMillis() + 30_000
            var prompt = broker.pending.value
            while ((prompt == null || prompt === last) && System.currentTimeMillis() < end) {
                Thread.sleep(5)
                prompt = broker.pending.value
            }
            if (prompt == null || prompt === last) return@Thread
            last = prompt
            sheet(prompt)
        }
    }.apply { start() }

    private fun names() = events.map { it.javaClass.simpleName }
    private fun instructions(card: TestCeiCard) = card.commands.map { it[1].toInt() and 0xFF }
    /** One PACE exchange starts with one MANAGE SECURITY ENVIRONMENT for it. */
    private fun channels(card: TestCeiCard) =
        card.commands.count { (it[1].toInt() and 0xFF) == 0x22 && (it[2].toInt() and 0xFF) == 0xC1 && (it[3].toInt() and 0xFF) == 0xA4 }

    @Test fun aCardNobodyNamedSaysItIsRomanianBeforeAnyPinAndSignsTheBatchOnTheSecondTap() {
        val card = TestCeiCard(contactless = true)
        val tag = present(FakeIsoDep { card.transmit(it) })
        val asked = mutableListOf<String>()
        val formats = mutableListOf<String>()
        val firstTap = mutableListOf<Int>()
        var carried = ""
        var remember = false
        val sheets = answer(
            { sheet ->
                asked += "${sheet.request.isRomanian}/${sheet.request.asksAccessNumber}"
                formats += sheet.request.format
                sheet.answer(ConsentResult.Pin(TestCeiCard.PIN.toCharArray()), rememberPin = true)
            },
            { sheet ->
                asked += "${sheet.request.isRomanian}/${sheet.request.asksAccessNumber}"
                formats += sheet.request.format
                firstTap += instructions(card)
                carried = sheet.carriedPin()
                remember = sheet.carriedRemember
                // The sheet is not answered without the number.
                sheet.answer(ConsentResult.Pin(TestCeiCard.PIN.toCharArray()))
                sheet.answer(ConsentResult.Pin(carried.toCharArray()), rememberPin = remember, number = TestCeiCard.ACCESS_NUMBER)
            })
        val book = Book()
        val identified = AtomicReference<CertificateSummary?>()

        signer(book).execute(listOf(item("a.pdf"), item("b.pdf"), item("c.txt", SignFormat.XadesC)), null, identified::set, events::add)
        sheets.join()

        assertEquals("first the ordinary sheet, then the same sheet with the access number", listOf("false/false", "true/true"), asked)
        assertEquals("once the card said what it is, the sheet names what that card makes",
            listOf("PAdES-T · XAdES-C", "PAdES-B-B · XAdES-BES"), formats)
        // The first presentation read public files only: no PIN, no access number, no authentication of any kind.
        assertTrue(firstTap.toString(), firstTap.isNotEmpty() && firstTap.all { it == 0xA4 || it == 0xB0 })
        assertEquals("the PIN typed on the first sheet is not asked for again", TestCeiCard.PIN, carried)
        assertTrue("and neither is the wish to remember it", remember)
        // What is offered for saving is the PIN the card accepted, for this card's account.
        val toSave = broker.afterSuccess(identified.get()!!)
        assertEquals(TestCeiCard.PIN, toSave?.pin?.let { String(it) })
        assertEquals(cei.sha1Hex, toSave?.certificate?.sha1Hex)
        assertEquals(listOf("Started", "Started", "Saved", "Started", "Saved", "Started", "Saved"), names())
        assertEquals("one connection per presentation", 2, tag.opened)
        assertEquals("one protected channel serves the whole batch", 1, channels(card))
        assertEquals(3, card.signatures)
        assertEquals("the PIN is verified once per document, never repeated", 3, card.attempts)
        // Never a Moldovan authentication: no GET CHALLENGE, no EXTERNAL AUTHENTICATE.
        assertTrue(instructions(card).none { it == 0x84 || it == 0x82 })
        assertTrue(identified.get()?.isRomanianCEI == true)
        assertEquals("kept once, after the card signed", listOf(TestCeiCard.ACCESS_NUMBER to cei.sha1Hex), book.accepted)
        assertTrue(book.rejected.isEmpty())
        // The plain forms: PDFs signed without a timestamp, and plain XAdES where "with validation data" was
        // chosen, because the timestamp service and those data are the Moldovan authorities'.
        assertEquals(listOf("a-semnat.pdf", "b-semnat.pdf", "c-semnat.xml"), saved.map { it.first })
        assertTrue(String(saved[0].second, Charsets.ISO_8859_1).contains("/SubFilter/ETSI.CAdES.detached"))
        for ((_, bytes) in saved.take(2)) {
            val report = OfflineValidator().verifyPdf(bytes).last()
            assertTrue(report.signatureOk && report.integrityOk)
            assertNull(report.timestampTime)
            assertEquals("PAdES-B-B", report.level)
        }
        val xml = String(saved[2].second, Charsets.UTF_8)
        assertTrue(xml.contains("ecdsa-sha384") && !xml.contains("SignatureTimeStamp") && !xml.contains("CompleteCertificateRefs"))
        assertEquals(SignFormat.XadesBes, (events.last() as SignDocuments.Event.Saved).item.format)
        assertEquals("nothing about a Romanian signature goes to the timestamp service", 0, timestamps)
        // Every document was signed with the first form: the key is chosen and the card signs, with no second PIN.
        assertEquals(3, instructions(card).count { it == 0x88 })
        assertEquals(0, instructions(card).count { it == 0x2A })
        assertNull(controller.phase.value)
        assertNull(broker.pending.value)
    }

    @Test fun aSavedCardWhoseNumberIsKeptAsksOnlyForThePinAndOneTap() {
        val card = TestCeiCard(contactless = true)
        val tag = present(FakeIsoDep { card.transmit(it) })
        val asked = mutableListOf<String>()
        val sheets = answer({ sheet ->
            asked += "${sheet.request.isRomanian}/${sheet.request.asksAccessNumber}"
            sheet.answer(ConsentResult.Pin(TestCeiCard.PIN.toCharArray()))
        })
        val book = Book(kept = TestCeiCard.ACCESS_NUMBER)

        signer(book).execute(listOf(item("a.pdf"), item("b.pdf")), cei, {}, events::add)
        sheets.join()

        assertEquals(listOf("true/false"), asked)
        assertEquals(listOf("Started", "Saved", "Started", "Saved"), names())
        assertEquals(1, tag.opened)
        assertEquals(1, channels(card))
        assertEquals(2, card.signatures)
        assertTrue("a number that was not typed is not saved again", book.accepted.isEmpty())
        assertEquals(0, timestamps)
    }

    @Test fun aBatchOverNfcAsksNoTimestampServiceAndSignsThePlainForms() {
        val card = TestCeiCard(contactless = true)
        val tag = present(FakeIsoDep { card.transmit(it) })
        val formats = mutableListOf<String>()
        val sheets = answer({ sheet ->
            formats += sheet.request.format
            sheet.answer(ConsentResult.Pin(TestCeiCard.PIN.toCharArray()))
        })
        val book = Book(kept = TestCeiCard.ACCESS_NUMBER)

        // The queue as it was left for another card: the forms with time and with validation data included.
        signer(book).execute(listOf(item("a.pdf"), item("b.txt", SignFormat.XadesT), item("c.txt", SignFormat.XadesC), item("d.txt", SignFormat.XadesBes)),
            cei, {}, events::add)
        sheets.join()

        assertEquals("the sheet names what the card makes, before the card is held to the phone", listOf("PAdES-B-B · XAdES-BES"), formats)
        assertEquals(listOf("Started", "Saved", "Started", "Saved", "Started", "Saved", "Started", "Saved"), names())
        assertEquals(listOf(SignFormat.PadesT, SignFormat.XadesBes, SignFormat.XadesBes, SignFormat.XadesBes),
            events.filterIsInstance<SignDocuments.Event.Saved>().map { it.item.format })
        assertEquals(listOf("a-semnat.pdf", "b-semnat.xml", "c-semnat.xml", "d-semnat.xml"), saved.map { it.first })
        val report = OfflineValidator().verifyPdf(saved[0].second).single()
        assertTrue(report.signatureOk && report.integrityOk)
        assertNull("no timestamp in a Romanian card's PDF signature", report.timestampTime)
        assertEquals("PAdES-B-B", report.level)
        for ((_, bytes) in saved.drop(1)) {
            val xml = String(bytes, Charsets.UTF_8)
            assertTrue(xml.contains("ecdsa-sha384"))
            assertFalse(xml.contains("SignatureTimeStamp") || xml.contains("CompleteCertificateRefs"))
        }
        assertEquals("the timestamp service saw nothing", 0, timestamps)
        assertEquals("one presentation, one channel", 1, tag.opened)
        assertEquals(1, channels(card))
        assertEquals(4, card.signatures)
        assertEquals(4, card.attempts)
    }

    @Test fun aLongPinWithLettersSignsOverNfcAndAShortOneIsNotCarriedToTheSheetThatAsksTheNumber() {
        val pin = "Ab3\$efgh90"
        val card = TestCeiCard(contactless = true).apply { this.pin = pin }
        present(FakeIsoDep { card.transmit(it) })
        val carried = mutableListOf<String>()
        val sheets = answer(
            // Nobody knows yet which card it is: four digits are a PIN for a Moldovan card, never for this one.
            { sheet -> sheet.answer(ConsentResult.Pin("1234".toCharArray())) },
            { sheet ->
                carried += sheet.carriedPin()
                sheet.answer(ConsentResult.Pin(pin.toCharArray()), number = TestCeiCard.ACCESS_NUMBER)
            })
        val book = Book()

        signer(book).execute(listOf(item("a.pdf")), null, {}, events::add)
        sheets.join()

        assertEquals("what cannot be this card's PIN is not shown again, and never reaches the card", listOf(""), carried)
        assertEquals(listOf("Started", "Started", "Saved"), names())
        assertEquals("the PIN the person typed for this card went to it once", 1, card.attempts)
        assertEquals(1, card.signatures)
        // VERIFY as the card saw it, inside the channel: the PIN as ASCII, filled to twelve bytes with FF.
        val verify = card.commands.single { (it[1].toInt() and 0xFF) == 0x20 }
        assertEquals("41623324656667683930FFFF", verify.drop(4).joinToString("") { "%02X".format(it) })
        assertEquals(0x0C, verify[0].toInt() and 0xFF)
        assertEquals(0, timestamps)

        // A long PIN typed on the first sheet can be this card's: it is carried to the sheet that asks the number.
        events.clear()
        val second = TestCeiCard(contactless = true).apply { this.pin = pin }
        present(FakeIsoDep { second.transmit(it) })
        val again = answer(
            { sheet -> sheet.answer(ConsentResult.Pin(pin.toCharArray())) },
            { sheet ->
                carried += sheet.carriedPin()
                sheet.answer(ConsentResult.Pin(sheet.carriedPin().toCharArray()), number = TestCeiCard.ACCESS_NUMBER)
            })
        signer(Book()).execute(listOf(item("b.pdf")), null, {}, events::add)
        again.join()
        assertEquals(listOf("", pin), carried)
        assertEquals(1, second.attempts)
        assertEquals(1, second.signatures)
    }

    @Test fun aNumberTheCardRefusesIsForgottenAndNoPinReachesTheCard() {
        val card = TestCeiCard(contactless = true)
        val tag = present(FakeIsoDep { card.transmit(it) })
        val sheets = answer({ it.answer(ConsentResult.Pin(TestCeiCard.PIN.toCharArray())) })
        val book = Book(kept = "999999")
        try {
            signer(book).execute(listOf(item("a.pdf"), item("b.pdf")), cei, {}, events::add)
            fail("the card refuses this number")
        } catch (_: RomanianCeiError.AccessNumberRejected) {}
        sheets.join()

        assertEquals("the number is asked for again with the next signature", 1, book.rejected.size)
        assertTrue(book.rejected.single().contentEquals(cei.der))
        assertEquals(0, card.attempts)
        assertEquals(0, card.signatures)
        assertEquals("nothing is tried again, and the second document never starts", listOf("Started", "Failed"), names())
        assertEquals(1, tag.opened)
        assertTrue(saved.isEmpty())
    }

    @Test fun aWrongPinIsOneAttemptAndTheBatchStops() {
        val card = TestCeiCard(contactless = true)
        present(FakeIsoDep { card.transmit(it) })
        val sheets = answer({ it.answer(ConsentResult.Pin("654321".toCharArray())) })
        val book = Book(kept = TestCeiCard.ACCESS_NUMBER)
        try {
            signer(book).execute(listOf(item("a.pdf"), item("b.pdf")), cei, {}, events::add)
            fail("the card refuses this PIN")
        } catch (error: CardError.WrongPin) {
            assertEquals(2, error.remaining)
        }
        sheets.join()

        assertEquals(1, card.attempts)
        assertEquals(0, card.signatures)
        assertEquals(listOf("Started", "Failed"), names())
        assertTrue("a wrong PIN says nothing about the access number", book.rejected.isEmpty())
    }

    @Test fun aRomanianCardIsNeverUsedForAChosenMoldovanIdentity() {
        val card = TestCeiCard(contactless = true)
        present(FakeIsoDep { card.transmit(it) })
        val asked = mutableListOf<String>()
        val sheets = answer({ sheet ->
            asked += "${sheet.request.isRomanian}/${sheet.request.asksAccessNumber}"
            sheet.answer(ConsentResult.Pin("1234".toCharArray()))
        })
        val book = Book()
        try {
            signer(book).execute(listOf(item("a.pdf")), moldovan, {}, events::add)
            fail("another card")
        } catch (_: CardError.CardChanged) {}
        sheets.join()

        assertEquals("a Moldovan identity is asked its own PIN and nothing else, once", listOf("false/false"), asked)
        assertTrue(instructions(card).all { it == 0xA4 || it == 0xB0 })
        assertEquals(0, card.attempts)
        assertTrue(book.accepted.isEmpty() && book.rejected.isEmpty())
    }

    @Test fun aCardThatNamesItsCountryIsRefusedForTheOtherCountrysIdentityBeforeAnyCommand() {
        // The historical bytes of each card, as Android hands them over.
        val romanianCard = TestCeiCard(contactless = true)
        present(object : FakeIsoDep({ romanianCard.transmit(it) }) {
            override val historicalBytes = "80738421E055697800008083079000".decodeHex()
        })
        var sheets = answer({ it.answer(ConsentResult.Pin("1234".toCharArray())) })
        try {
            signer(Book()).execute(listOf(item("a.pdf")), moldovan, {}, events::add)
            fail("a Romanian card is not the chosen Moldovan identity")
        } catch (_: CardError.CardChanged) {}
        sheets.join()
        assertEquals(0, romanianCard.transmits)

        val moldovanCard = TestEidCard()
        val link = moldovanCard.transport()
        val iso = object : FakeIsoDep({ link.transmit(it) }) {
            override val historicalBytes = "80738421E0574D44415F415350810F".decodeHex()
        }
        present(iso)
        val book = Book(kept = TestCeiCard.ACCESS_NUMBER)
        sheets = answer({ it.answer(ConsentResult.Pin(TestCeiCard.PIN.toCharArray())) })
        try {
            signer(book).execute(listOf(item("a.pdf")), cei, {}, events::add)
            fail("a Moldovan card is not the chosen Romanian identity")
        } catch (_: CardError.CardChanged) {}
        sheets.join()
        assertTrue("the card is asked nothing", iso.commands.isEmpty())
        assertEquals(0, moldovanCard.pinAttempts)
        assertTrue("the kept number is not blamed for another card", book.rejected.isEmpty())
    }

    @Test fun aMoldovanCardStillSignsAsBeforeWhenTheAccessNumbersAreThere() {
        val eid = TestEidCard()
        val link = eid.transport()
        val tag = present(FakeIsoDep { link.transmit(it) })
        val asked = mutableListOf<String>()
        val sheets = answer({ sheet ->
            asked += "${sheet.request.isRomanian}/${sheet.request.asksAccessNumber}"
            sheet.answer(ConsentResult.Pin(eid.pin.toCharArray()))
        })
        val book = Book(kept = TestCeiCard.ACCESS_NUMBER)

        signer(book).execute(listOf(item("a.pdf"), item("b.pdf")), null, {}, events::add)
        sheets.join()

        assertEquals(listOf("false/false"), asked)
        assertEquals(listOf("Started", "Saved", "Started", "Saved"), names())
        assertEquals(1, tag.opened)
        assertEquals(2, eid.signatures)
        assertTrue(book.accepted.isEmpty() && book.rejected.isEmpty())
    }

    @Test fun websitesAndComputersAreNeverOfferedARomanianCard() {
        val browser = NfcBrowserCoordinator(controller, app)
        browser.seed(cei)
        assertNull(browser.certificate.value)
        browser.select(cei)
        assertNull(browser.certificate.value)
        assertTrue(browser.cards().isEmpty())
        // A Romanian card chosen for documents leaves the Moldovan card of the browser where it was.
        browser.select(moldovan)
        browser.choose(cei)
        assertEquals(moldovan.sha1Hex, browser.certificate.value?.sha1Hex)
        assertFalse(browser.cards().any { it.certificate.isRomanianCEI })
    }
}
