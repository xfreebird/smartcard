package md.moldsign.app.application

import android.app.Application
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.R
import md.moldsign.app.pin.SavedCardIdentities
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.presentation.appString
import md.moldsign.app.presentation.errorText
import md.moldsign.app.presentation.toPinPromptContent
import md.moldsign.app.ui.components.PinPromptContent
import kotlinx.coroutines.flow.MutableStateFlow
import md.moldsign.core.CardError
import md.moldsign.core.CardSigningService
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ChainCerts
import md.moldsign.core.Consent
import md.moldsign.core.ConsentRequest
import md.moldsign.core.ConsentResult
import md.moldsign.core.Document
import md.moldsign.core.OfflineValidator
import md.moldsign.core.PadesCmsSigner
import md.moldsign.core.ReaderState
import md.moldsign.core.TransportProvider
import md.moldsign.core.TrustServices
import md.moldsign.core.XadesDocumentSigner
import md.moldsign.core.PdfStampEmblem
import md.moldsign.core.PdfStampPlacement
import md.moldsign.core.RomanianCEI
import md.moldsign.core.RomanianCeiError
import md.moldsign.core.SignFormat
import md.moldsign.core.TestCeiCard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * A Romanian identity card in the ordinary flow: the same PIN sheet with its own rule, the same saved cards and
 * PIN account, the same queue with what the card cannot make changed before anything is asked. Synthetic card only.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class RomanianCardFlowTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val cei = CertificateSummary.eid(TestCeiCard.certificate)
    private val moldovan = CertificateSummary.eid(ChainCerts.chain.first())

    @Test fun theCardsOwnKeySaysWhichCardItIsAndTheSavedCardKeepsThat() {
        assertTrue(cei.isRomanianCEI)
        assertFalse(moldovan.isRomanianCEI)
        // One list of saved cards and one PIN account rule for both countries.
        assertEquals(cei.sha1Hex, cei.pinAccountId)
        val directory = SavedCardIdentities(app)
        assertTrue(directory.save(moldovan))
        assertTrue(directory.save(cei))
        val restored = SavedCardIdentities(app).read()
        assertEquals(listOf(false, true), restored.sortedBy { it.isRomanianCEI }.map { it.isRomanianCEI })
        assertTrue(restored.first { it.isRomanianCEI }.der.contentEquals(cei.der))
    }

    @Test fun thePinSheetTakesSixToTwelveCharactersAndAsksTheAccessNumberOnlyWhenItIsNeeded() {
        val reader = ConsentRequest(null, listOf("a.pdf"), "PAdES-B-B", cei).toPinPromptContent()
        assertTrue(reader.romanian)
        assertFalse("a card in a reader needs no access number", reader.asksAccessNumber)
        assertEquals(R.string.ro_pin_title, reader.pinLabel)
        assertEquals(R.string.ro_pin_format, reader.pinHelp)
        assertEquals(R.string.ro_pin_format, reader.invalidInputHelp)
        // Six digits as the card is handed over; as many as twelve characters, letters and signs, once changed.
        for (pin in listOf("123456", "1234567", "12345678", "246810246810", "Ab3\$efgh90", "abc def", "Semnez-2026!"))
            assertTrue(pin, reader.accepts(pin) && !reader.hasInvalidCharactersOrLength(pin))
        for (pin in listOf("", "1234", "12345", "1234567890123", "12345\u00E9", "12345\uFF16", "12345\n")) assertFalse(pin, reader.accepts(pin))
        assertTrue("the keyboard offers letters", reader.takesLetters)
        // Too long or not ASCII is said at once; too short is said when the person confirms.
        assertTrue(reader.hasInvalidCharactersOrLength("1234567890123"))
        assertTrue(reader.hasInvalidCharactersOrLength("12345\u00E9"))
        assertFalse(reader.hasInvalidCharactersOrLength("12345"))
        assertFalse(reader.hasInvalidCharactersOrLength("abc"))
        assertTrue(reader.acceptsAccessNumber(""))
        // The sheet and the core agree on what a signing PIN is.
        for (pin in listOf("123456", "Ab3\$efgh90", "246810246810", "12345", "1234567890123", "12345\u00E9"))
            assertEquals(pin, RomanianCEI.acceptsPin(pin.toCharArray()), reader.accepts(pin))
        assertEquals(12, RomanianCEI.PIN_MAXIMUM)

        val first = PinRequest(null, listOf("a.pdf"), "PAdES-B-B", cei, asksAccessNumber = true).toPinPromptContent("?")
        assertTrue(first.romanian && first.asksAccessNumber && !first.announcesRomanianCard)
        assertTrue(first.acceptsAccessNumber("012345"))
        // The access number keeps its own rule: exactly six digits, whatever a PIN may be.
        for (number in listOf("", "01234", "0123456", "01234a", "Ab3\$ef", "246810246810")) assertFalse(number, first.acceptsAccessNumber(number))

        val announced = PinRequest(null, listOf("a.pdf"), "PAdES-T", null, expectsRomanianCard = true, asksAccessNumber = true)
            .toPinPromptContent(app.appString(R.string.ro_card_name))
        assertTrue(announced.romanian && announced.asksAccessNumber && announced.announcesRomanianCard)
        assertEquals(app.appString(R.string.ro_card_name), announced.holder)

        // A Moldovan card's sheet is what it was.
        val unchanged = ConsentRequest(null, listOf("a.pdf"), "PAdES-T", moldovan).toPinPromptContent()
        assertEquals(PinPromptContent(moldovan.commonName, null, listOf("a.pdf"), "PAdES-T", null), unchanged)
        assertNull(unchanged.pinLabel)
        assertTrue(unchanged.accepts("1234") && unchanged.accepts("12345678") && !unchanged.accepts("123"))
        assertFalse(unchanged.accepts("123456789") || unchanged.accepts("12345a") || unchanged.accepts("Ab3\$efgh90"))
        assertTrue(unchanged.hasInvalidCharactersOrLength("123456789") && unchanged.hasInvalidCharactersOrLength("12345a"))
        assertFalse("a Moldovan card's PIN is digits: the keyboard stays the digits", unchanged.takesLetters)
        assertEquals(R.string.pin_hint, unchanged.pinHelp)
        assertFalse(PinRequest(null, listOf("a.pdf"), "PAdES-T", moldovan, asksAccessNumber = true).toPinPromptContent("?").asksAccessNumber)
    }

    /** Answers the sheet from another thread, as the UI would. */
    private fun answering(broker: ConsentBroker, reply: (ConsentBroker.PendingConsent) -> Unit) = Thread {
        val end = System.currentTimeMillis() + 30_000
        while (broker.pending.value == null && System.currentTimeMillis() < end) Thread.sleep(5)
        broker.pending.value?.let(reply)
    }.apply { start() }

    @Test fun aSheetThatAsksTheAccessNumberIsAnsweredWithOneOrNotAtAll() {
        val broker = ConsentBroker()
        val request = PinRequest(null, listOf("a.pdf"), "PAdES-T", null, expectsRomanianCard = true, asksAccessNumber = true)
        val refused = mutableListOf<CharArray>()
        val carried = "123456".toCharArray()
        var shown = ""
        val ui = answering(broker) { sheet ->
            shown = sheet.carriedPin()
            for (number in listOf(null, "", "12345", "12345a")) {
                val pin = "123456".toCharArray().also { refused += it }
                sheet.answer(ConsentResult.Pin(pin), number = number)
            }
            sheet.answer(ConsentResult.Pin("123456".toCharArray()), number = "012345")
        }
        val entry = broker.obtainEntry(request, carried)
        ui.join()
        assertEquals("the PIN typed a moment ago is shown again", "123456", shown)
        assertNotNull(entry)
        assertEquals("012345", entry!!.accessNumber)
        assertEquals("123456", String(entry.pin))
        assertTrue("a PIN that was not taken is wiped", refused.all { pin -> pin.all { it == '\u0000' } })
        assertNull(broker.pending.value)

        // Declined: nothing is returned, neither a PIN nor a number.
        val cancel = answering(broker) { it.answer(ConsentResult.Cancelled) }
        assertNull(broker.obtainEntry(request))
        cancel.join()

        // A sheet that does not ask for a number gives none, whatever the caller passes.
        val plain = answering(broker) { it.answer(ConsentResult.Pin("1234".toCharArray()), number = "012345") }
        val ordinary = broker.obtainEntry(PinRequest(null, listOf("a.pdf"), "PAdES-T", moldovan))
        plain.join()
        assertNull(ordinary!!.accessNumber)
        assertEquals("the carried PIN is for the returning sheet only", "", ConsentBroker.PendingConsent(
            PinRequest(null, emptyList(), "", moldovan), kotlinx.coroutines.CompletableDeferred(), carried = carried).carriedPin())
    }

    private fun item(name: String, format: SignFormat, stamp: PdfStampPlacement? = null) =
        SignItem(PickedDocument(Uri.parse("test://$name"), name, 10, "application/octet-stream"), format, stamp = stamp)

    @Test fun theQueueIsFittedToTheCardBeforeAnythingIsAsked() {
        val handwriting = RomanianCEI.readImages(TestCeiCard(contactless = true), TestCeiCard.ACCESS_NUMBER, cei)
            .placement(PdfStampEmblem.Raster(1, 1, intArrayOf(0)))
        assertTrue(handwriting.isHandwritten && handwriting.isHandwritingOf(cei.der))
        val ordinary = PdfStampPlacement()
        val queue = listOf(item("a.pdf", SignFormat.PadesT, handwriting), item("b.pdf", SignFormat.PadesT, ordinary),
            item("c.txt", SignFormat.XadesC), item("d.txt", SignFormat.XadesT), item("e.txt", SignFormat.XadesBes))

        val romanian = queue.fittedTo(cei)
        assertEquals("the timestamp service and the validation data are the Moldovan authorities': plain XAdES instead",
            listOf(SignFormat.PadesT, SignFormat.PadesT, SignFormat.XadesBes, SignFormat.XadesBes, SignFormat.XadesBes), romanian.map { it.format })
        assertSame("the card's own handwritten signature stays", handwriting, romanian[0].stamp)
        assertSame(ordinary, romanian[1].stamp)
        assertSame("what fits is not copied", queue[4], romanian[4])
        assertSame(queue[1], romanian[1])
        // What the sheet and the activity list call it: a PDF signature without a timestamp, and plain XAdES.
        assertEquals(listOf("PAdES-B-B", "PAdES-B-B", "XAdES-BES", "XAdES-BES", "XAdES-BES"), queue.map { it.format.label(romanian = true) })
        assertEquals(listOf("PAdES-T", "PAdES-T", "XAdES-C", "XAdES-T", "XAdES-BES"), queue.map { it.format.label(romanian = false) })

        val md = queue.fittedTo(moldovan)
        assertEquals("a Moldovan card signs what it always signed", queue.map { it.format }, md.map { it.format })
        assertNull("a handwritten signature never goes on another card's signature", md[0].stamp)
        assertSame(ordinary, md[1].stamp)

        // Another Romanian card is another holder.
        val other = cei.copy(der = cei.der!!.copyOf().also { it[it.lastIndex] = (it.last() + 1).toByte() })
        assertNull(queue.fittedTo(other)[0].stamp)
        // While a card is only expected to be Romanian, its certificate is not read yet: the stamp waits.
        assertSame(handwriting, queue[0].fitted(romanian = true, certificate = null).stamp)
        assertEquals(SignFormat.XadesBes, queue[2].fitted(romanian = true, certificate = null).format)
        assertEquals(SignFormat.XadesBes, queue[3].fitted(romanian = true, certificate = null).format)
        assertEquals("no card is known: nothing changes", queue, queue.fittedTo(null))
    }

    /** Stands where the timestamp service would be. A Romanian signature sends nothing there. */
    private class Tsa : TrustServices {
        var timestamps = 0
        override fun timestamp(messageImprint: ByteArray): ByteArray { timestamps++; error("A Romanian signature asks for no timestamp") }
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

    @Test fun aBatchInAReaderAsksNoTimestampServiceAndSignsThePlainForms() {
        val tsa = Tsa()
        val pin = "Semnez-2026!"
        val sessions = mutableListOf<TestCeiCard>()
        // Every document is its own reader session on the same synthetic card.
        val signing = CardSigningService(TransportProvider { TestCeiCard().apply { this.pin = pin }.also(sessions::add).local() },
            MutableStateFlow(ReaderState.NoReader), pades = PadesCmsSigner(tsa), xades = XadesDocumentSigner(tsa))
        val data = object : DocumentDataProvider {
            override fun document(item: PickedDocument) = Document(item.name, if (item.isPdf) pdf() else "text".toByteArray())
        }
        val saved = mutableListOf<Pair<String, ByteArray>>()
        val events = mutableListOf<SignDocuments.Event>()
        val asked = mutableListOf<ConsentRequest>()
        val consent = Consent { request -> asked += request; ConsentResult.Pin(pin.toCharArray()) }
        // The queue as the person left it, fitted to the card before anything is asked.
        val queue = listOf(item("a.pdf", SignFormat.PadesT), item("b.txt", SignFormat.XadesT), item("c.txt", SignFormat.XadesC)).fittedTo(cei)
        SignDocuments(signing, data, DocumentOutputStore { name, _, bytes -> saved += name to bytes; Uri.EMPTY })
            .execute(queue, "test", cei, consent, events::add)

        assertEquals("one PIN entry for the batch", 1, asked.size)
        assertEquals("the sheet names what the card makes", "PAdES-B-B · XAdES-BES", asked.single().format)
        assertEquals(listOf("a.pdf", "b.txt", "c.txt"), asked.single().documentNames)
        assertEquals(listOf("Started", "Saved", "Started", "Saved", "Started", "Saved"), events.map { it.javaClass.simpleName })
        assertEquals(listOf("a-semnat.pdf", "b-semnat.xml", "c-semnat.xml"), saved.map { it.first })
        val report = OfflineValidator().verifyPdf(saved[0].second).single()
        assertTrue(report.signatureOk && report.integrityOk)
        assertNull("a Romanian card's PDF signature has no timestamp", report.timestampTime)
        assertEquals("PAdES-B-B", report.level)
        for ((name, bytes) in listOf("b.txt", "c.txt").zip(saved.drop(1).map { it.second })) {
            val xml = String(bytes, Charsets.UTF_8)
            assertTrue(xml.contains("ecdsa-sha384"))
            assertFalse(xml.contains("SignatureTimeStamp") || xml.contains("CompleteCertificateRefs"))
            val signature = OfflineValidator().verifyXades(bytes, listOf(Document(name, "text".toByteArray()))).single()
            assertTrue(name, signature.signatureOk && signature.integrityOk)
            assertNull(signature.timestampTime)
            assertEquals("XAdES-BES", signature.level)
        }
        assertEquals("nothing about these signatures went to the timestamp service", 0, tsa.timestamps)
        // The card: the long PIN as it was typed, once per document, and the first signing form each time.
        val signed = sessions.filter { it.attempts > 0 }
        assertEquals(3, signed.size)
        assertTrue(signed.all { it.attempts == 1 && it.signatures == 1 })
        assertTrue(signed.all { card -> card.commands.count { (it[1].toInt() and 0xFF) == 0x88 } == 1 && card.commands.none { (it[1].toInt() and 0xFF) == 0x2A } })

        // A queue that was not fitted: the core refuses what the card cannot make, before anybody is asked for a PIN.
        asked.clear(); events.clear(); saved.clear()
        val before = sessions.size
        try {
            SignDocuments(signing, data, DocumentOutputStore { name, _, bytes -> saved += name to bytes; Uri.EMPTY })
                .execute(listOf(item("d.txt", SignFormat.XadesT)), "test", cei, consent, events::add)
            org.junit.Assert.fail("XAdES with time is not made with a Romanian card")
        } catch (_: RomanianCeiError.Unavailable) {}
        assertTrue(asked.isEmpty() && saved.isEmpty())
        assertTrue(sessions.drop(before).all { it.attempts == 0 })
        assertEquals(0, tsa.timestamps)
        // A wrong PIN is one attempt and ends the batch.
        val wrong = Consent { ConsentResult.Pin("Semnez-2026?".toCharArray()) }
        try {
            SignDocuments(signing, data, DocumentOutputStore { _, _, _ -> Uri.EMPTY })
                .execute(listOf(item("e.pdf", SignFormat.PadesT), item("f.pdf", SignFormat.PadesT)), "test", cei, wrong, events::add)
            org.junit.Assert.fail("the card refuses this PIN")
        } catch (error: CardError.WrongPin) { assertEquals(2, error.remaining) }
        assertEquals(1, sessions.last().attempts)
        assertEquals(0, sessions.last().signatures)
    }

    @Test fun whatACardRefusesIsSaidInPlainWordsWithWhereTheDigitsAre() {
        val where = app.appString(R.string.ro_access_number_where)
        assertEquals(app.appString(R.string.ro_access_number_needed) + " " + where, errorText(app, RomanianCeiError.AccessNumberRequired()))
        assertEquals(app.appString(R.string.ro_access_number_wrong) + " " + where, errorText(app, RomanianCeiError.AccessNumberRejected()))
        assertEquals(app.appString(R.string.ro_operation_failed) + " " + app.appString(R.string.ro_check_card),
            errorText(app, RomanianCeiError.Unavailable()))
        // A card that does not give its photo through the reader: where to read it, and no word against the number.
        val throughReader = errorText(app, RomanianCeiError.ContactlessOnly())
        assertEquals(app.appString(R.string.ro_images_nfc_only), throughReader)
        assertFalse(throughReader.contains(app.appString(R.string.ro_access_number_wrong)) || throughReader.contains(where))
        // Never the core's English, and never a status word or a number of the card.
        for (error in listOf(RomanianCeiError.AccessNumberRequired(), RomanianCeiError.AccessNumberRejected(), RomanianCeiError.Unavailable(),
            RomanianCeiError.ContactlessOnly()))
            assertFalse(errorText(app, error).contains(error.message.orEmpty()))
        // The diagnostic log gets a code word, nothing else.
        assertTrue(AppDiagnostics.code(RomanianCeiError.AccessNumberRejected()).matches(Regex("[A-Za-z0-9._-]+")))
        assertTrue(AppDiagnostics.code(RomanianCeiError.ContactlessOnly()).matches(Regex("[A-Za-z0-9._-]+")))
    }
}
