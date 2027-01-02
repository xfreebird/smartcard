package md.moldsign.app.ui

import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.application.PickedDocument
import md.moldsign.app.nfc.FakeIsoDep
import md.moldsign.app.nfc.FakeNfcRadio
import md.moldsign.app.nfc.FakeTag
import md.moldsign.app.nfc.NfcSigningController
import md.moldsign.app.phonesigner.TestSeal
import md.moldsign.app.pin.CardAccessNumbers
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.ShadowPdfRenderer
import md.moldsign.app.ui.components.PinPromptContent
import md.moldsign.app.ui.components.PinSheet
import md.moldsign.app.ui.features.DocumentRow
import md.moldsign.app.ui.screens.HubLoginDialog
import md.moldsign.app.ui.theme.MoldSignTheme
import md.moldsign.core.CertificateSummary
import md.moldsign.core.SignFormat
import md.moldsign.core.TestCeiCard
import md.moldsign.core.TrustServices
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.Robolectric
import org.robolectric.annotation.Config
import java.io.File

/**
 * A Romanian identity card in the screens a Moldovan card uses: the Sign screen, the PIN sheet, the saved cards.
 * A synthetic card behind an in-memory NFC radio, or in a reader that exists only in the test; no phone, no
 * public timestamp service.
 */
@Config(shadows = [ShadowPdfRenderer::class, ShadowPdfRenderer.ShadowPage::class])
class RomanianCardUiTest : AppUiTest() {
    private val cei = CertificateSummary.eid(TestCeiCard.certificate)

    private var remembered = false

    private fun sheet(request: PinPromptContent, initialPin: String = "", remember: Boolean = false,
                      check: (submitted: () -> Pair<String?, String?>) -> Unit) {
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        var pin: String? = null
        var number: String? = null
        activity.get().setContent { MoldSignTheme { PinSheet(request, rememberAvailable = true,
            onConfirm = { value, keep -> pin = String(value); remembered = keep; value.fill('\u0000') }, onDismiss = {},
            initialPin = initialPin, onAccessNumber = { number = it }, initialRemember = remember) } }
        try {
            compose.waitForIdle()
            check { pin to number }
        } finally { activity.pause().stop().destroy() }
    }

    @Test fun theSheetThatReturnsForTheAccessNumberKeepsThePinAndSaysWhatTheCardIs() {
        val request = PinPromptContent(string(R.string.ro_card_name), null, listOf("contract.pdf"), "PAdES-T", null,
            romanian = true, asksAccessNumber = true, announcesRomanianCard = true)
        sheet(request, initialPin = "123456", remember = true) { submitted ->
            val confirm = compose.onNodeWithTag("pin.confirm")
            val number = compose.onNodeWithTag("pin.accessNumber")
            compose.onNodeWithTag("pin.romanianCard", useUnmergedTree = true)
                .assertTextEquals(string(R.string.ro_access_number_needed) + " " + string(R.string.ro_access_number_where))
            // The PIN typed before the card was known is there, hidden; only the number is missing.
            assertEquals("•".repeat(6), compose.onNodeWithTag("pin.field").fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
            confirm.assertIsNotEnabled()
            compose.onNodeWithTag("pin.accessNumber.help", useUnmergedTree = true).assertTextEquals(string(R.string.ro_access_number_kept))
            for (value in listOf("01234", "01234a", "0123456")) {
                number.performTextReplacement(value)
                confirm.assertIsNotEnabled()
            }
            compose.onNodeWithTag("pin.accessNumber.help", useUnmergedTree = true).assertTextEquals(string(R.string.ro_access_number_format))
            // Printed on the card, not a secret: the digits stay readable, with their leading zero.
            number.performTextReplacement("012345")
            assertEquals("012345", number.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
            compose.onNodeWithContentDescription(string(R.string.ro_can_scan)).assertIsEnabled()
            confirm.assertIsEnabled()
            confirm.performClick()
            assertEquals("123456" to "012345", submitted())
            assertTrue("\"Remember\" stays as it was chosen on the first sheet", remembered)
        }
    }

    @Test fun aRomanianCardInAReaderIsAskedItsSigningPinOfSixToTwelveCharactersInTheSameSheet() {
        val request = PinPromptContent(cei.commonName, null, listOf("contract.pdf"), "PAdES-B-B", null, romanian = true)
        sheet(request) { submitted ->
            val field = compose.onNodeWithTag("pin.field")
            val confirm = compose.onNodeWithTag("pin.confirm")
            assertTrue(compose.onAllNodes(androidx.compose.ui.test.hasTestTag("pin.accessNumber")).fetchSemanticsNodes().isEmpty())
            assertTrue(compose.onAllNodes(androidx.compose.ui.test.hasTestTag("pin.romanianCard")).fetchSemanticsNodes().isEmpty())
            assertTrue(shows(string(R.string.ro_pin_title)))
            // What is asked for: a PDF signature. A Romanian card's signature has no timestamp, and none is named.
            assertTrue(shows(string(R.string.format_pdf)))
            assertFalse(shows(string(R.string.format_pdf_time)))
            compose.onNodeWithTag("pin.help", useUnmergedTree = true).assertTextEquals(string(R.string.ro_pin_format))
            assertTrue("the format line says how long the PIN may be", string(R.string.ro_pin_format).startsWith("6–12 "))
            // Too short: not yet a PIN, and nothing is called wrong while the person is still typing.
            for (value in listOf("1234", "12345", "Ab3\$e")) {
                field.performTextReplacement(value)
                confirm.assertIsNotEnabled()
            }
            // Six digits as the card was handed over, and up to twelve characters with letters and signs.
            for (value in listOf("123456", "12345678", "Ab3\$efgh90", "246810246810", "abc def")) {
                field.performTextReplacement(value)
                confirm.assertIsEnabled()
                assertEquals("never shown to accessibility services", "•".repeat(value.length),
                    field.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
                assertTrue(compose.onAllNodes(androidx.compose.ui.test.hasTestTag("pin.validation"), useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
            }
            // Thirteen characters, or a character the card cannot be sent: said at once, in the format line's words.
            for (value in listOf("1234567890123", "12345\u00E9")) {
                field.performTextReplacement(value)
                confirm.assertIsNotEnabled()
                compose.onNodeWithTag("pin.validation", useUnmergedTree = true).assertTextEquals(string(R.string.ro_pin_format))
            }
            field.performTextReplacement("Ab3\$efgh90")
            confirm.assertIsEnabled()
            confirm.performClick()
            assertEquals("Ab3\$efgh90" to null, submitted())
            assertFalse(remembered)
        }
        // A Moldovan card's sheet is what it was: digits only, eight at most.
        sheet(PinPromptContent("Test", null, listOf("contract.pdf"), "PAdES-T", null)) { _ ->
            val field = compose.onNodeWithTag("pin.field")
            val confirm = compose.onNodeWithTag("pin.confirm")
            assertTrue(shows(string(R.string.format_pdf_time)))
            for (value in listOf("123456789", "12345a", "Ab3\$efgh90")) {
                field.performTextReplacement(value)
                confirm.assertIsNotEnabled()
            }
            field.performTextReplacement("12345678")
            confirm.assertIsEnabled()
        }
    }

    @Test fun aDocumentRowOffersWhatTheCardCanMake() {
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val text = PickedDocument(Uri.parse("test://note.txt"), "note.txt", 10, "text/plain")
        // A real file: a PDF row looks for the signatures the document already has.
        val pdf = PickedDocument(Uri.fromFile(File(app.filesDir, "contract.pdf").apply { writeBytes(pdf()) }), "contract.pdf", 10, "application/pdf")
        val romanian = androidx.compose.runtime.mutableStateOf(true)
        var handwriting = 0
        var chosen: SignFormat? = null
        activity.get().setContent { MoldSignTheme { androidx.compose.foundation.layout.Column {
            DocumentRow(text, SignFormat.XadesT, onFormat = { chosen = it }, onRemove = {}, romanian = romanian.value)
            DocumentRow(pdf, SignFormat.PadesT, onFormat = {}, onRemove = {}, onStamp = {}, romanian = romanian.value,
                onHandwriting = if (romanian.value) ({ handwriting++ }) else null)
        } } }
        try {
            compose.waitForIdle()
            val options = compose.onAllNodes(androidx.compose.ui.test.hasContentDescription(string(R.string.file_options)))
            val validationData = string(R.string.format_xml_data)
            val withTime = string(R.string.format_xml_time)
            fun count(text: String) = compose.onAllNodes(androidx.compose.ui.test.hasText(text, substring = false)).fetchSemanticsNodes().size
            // A Romanian card signs the plain forms. The file that was left as "XML with timestamp" is shown as
            // what the card will make of it: a plain XML signature.
            assertEquals(0, count(withTime))
            assertEquals(1, count(string(R.string.format_xml)))
            assertEquals(1, count(string(R.string.format_pdf)))
            // Another file: plain XAdES is the one choice. Nothing with time, nothing with validation data.
            options[0].performClick()
            compose.waitForIdle()
            assertEquals(0, count(validationData))
            assertEquals(0, count(withTime))
            assertEquals("the row, and its one choice in the menu", 2, count(string(R.string.format_xml)))
            assertEquals("no PDF signature for a file that is not a PDF", 1, count(string(R.string.format_pdf)))
            assertFalse(showsTag("sign.handwriting"))
            // Choosing closes the menu.
            compose.onAllNodes(androidx.compose.ui.test.hasText(string(R.string.format_xml), substring = false)).onLast().performClick()
            compose.waitForIdle()
            assertEquals(SignFormat.XadesBes, chosen)
            // A PDF: the PDF signature or plain XAdES, and the card's handwritten signature for the stamp.
            options[1].performClick()
            compose.waitForIdle()
            assertEquals(0, count(validationData))
            assertEquals(0, count(withTime))
            assertEquals(2, count(string(R.string.format_pdf)))
            assertEquals(2, count(string(R.string.format_xml)))
            compose.onNodeWithTag("sign.handwriting").performClick()
            compose.waitForIdle()
            assertEquals(1, handwriting)

            // A Moldovan card: everything it always offered, the row as it was chosen, and no handwritten signature.
            romanian.value = false
            compose.waitForIdle()
            assertEquals(1, count(withTime))
            options[0].performClick()
            compose.waitForIdle()
            compose.onAllNodes(androidx.compose.ui.test.hasText(validationData, substring = true)).onFirst().performClick()
            compose.waitForIdle()
            assertEquals(SignFormat.XadesC, chosen)
            options[1].performClick()
            compose.waitForIdle()
            assertFalse(showsTag("sign.handwriting"))
        } finally { activity.pause().stop().destroy() }
    }

    @Test fun theStampOfARomanianCardOffersNoCoatOfArms() {
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val arms = androidx.compose.runtime.mutableStateOf(false)
        val chosen = mutableListOf<md.moldsign.core.PdfStampEmblem>()
        val preferences = md.moldsign.app.application.StampPreferences(app)
        activity.get().setContent { MoldSignTheme { androidx.compose.foundation.layout.Column {
            md.moldsign.app.ui.features.StampPicturePicker(md.moldsign.core.PdfStampEmblem.CoatOfArms, preferences, arms = arms.value) { chosen += it }
        } } }
        try {
            compose.waitForIdle()
            val picture = string(R.string.stamp_picture_arms)
            fun offered() = compose.onAllNodes(androidx.compose.ui.test.hasText(picture, substring = false)).fetchSemanticsNodes().size
            // A Romanian card: the stamp that says "coat of arms" is shown as it will be drawn, without a picture.
            assertEquals(0, offered())
            assertTrue(shows(string(R.string.stamp_picture_none), substring = false))
            compose.onNodeWithTag("stamp.picture").performClick()
            compose.waitForIdle()
            assertEquals(0, offered())
            assertTrue(shows(string(R.string.stamp_picture_choose), substring = false))
            // A Moldovan card: the coat of arms is the choice it always was.
            arms.value = true
            compose.waitForIdle()
            assertTrue(offered() > 0)
            assertTrue(chosen.isEmpty())
        } finally { activity.pause().stop().destroy() }
    }

    // ---------------------------------------------------------------- the whole flow, through the activity

    private val card = TestCeiCard(contactless = true)
    private val radio = FakeNfcRadio()
    private val seal = TestSeal()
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

    private fun vm(scenario: androidx.test.core.app.ActivityScenario<md.moldsign.app.MainActivity>): MainViewModel {
        var vm: MainViewModel? = null
        scenario.onActivity { vm = androidx.lifecycle.ViewModelProvider(it)[MainViewModel::class.java] }
        return vm!!
    }

    private fun state(model: MainViewModel) = "phase=${app.container.nfc.phase.value} busy=${app.container.busy.value} " +
        "pending=${app.container.consentBroker.pending.value?.request} message=${model.message.value} " +
        "items=${model.signItems.value.map { it.doc.name to it.error?.javaClass?.simpleName }} signed=${model.signedResults.value.map { it.first }} " +
        "commands=${card.commands.size} attempts=${card.attempts}"

    private fun queue(scenario: androidx.test.core.app.ActivityScenario<md.moldsign.app.MainActivity>, name: String,
                      beforeSigning: () -> Unit = {}) {
        clickTag("sign.pickFiles")
        answerPicker(scenario, Uri.fromFile(File(app.filesDir, name).apply { writeBytes(pdf()) }))
        until("the queued document") { showsTag("sign.submit") }
        beforeSigning()
        clickTag("sign.submit")
        until("the PIN sheet", { state(vm(scenario)) }) { app.container.consentBroker.pending.value != null && showsTag("pin.field") }
        settle()
    }

    private fun confirmPin() {
        until("an enabled PIN confirmation") { runCatching { tag("pin.confirm").assertIsEnabled() }.isSuccess }
        clickTag("pin.confirm")
    }

    @Test fun pairedHubNamesTheComputerAndWaitsForACardBeforeAskingForAPin() {
        installContainer(AppContainer(app, signingFactory = { FakeSigningService() }, readerFactory = { _, _ -> FakeReaderGateway() },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 20_000) }, trustServices = { tsa }))
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val model = androidx.lifecycle.ViewModelProvider(activity.get())[MainViewModel::class.java]
        model.selectSigningMethod(MainViewModel.SigningMethod.NFC)
        var dismissed = false
        activity.get().setContent {
            MoldSignTheme {
                HubLoginDialog(model, computer = "Birou", onDismiss = { dismissed = true }) {
                    error("No login was approved")
                }
            }
        }
        try {
            compose.waitForIdle()
            assertTrue(shows("Birou"))
            assertTrue(shows(string(R.string.hub_computer_approval)))
            assertTrue(shows(md.moldsign.core.RomanianHub.HOST))
            assertFalse(shows(string(R.string.hub_pin)))
            val identify = compose.onNodeWithText(string(R.string.hub_identify))
            identify.assertIsNotEnabled()
            tag("pin.accessNumber").performTextReplacement("012345")
            compose.waitForIdle()
            identify.assertIsEnabled()
            compose.onNodeWithText(string(R.string.action_cancel)).performClick()
            compose.waitForIdle()
            assertTrue(dismissed)
            assertTrue(card.commands.isEmpty())
        } finally { activity.pause().stop().destroy() }
    }

    @Test fun registerRomanianCardFromTheEmptyWalletWithoutSigningOrSavingImages() {
        val tagOnPhone = FakeTag("card", FakeIsoDep { card.transmit(it) })
        radio.cardOnEnable = tagOnPhone
        installContainer(AppContainer(app, signingFactory = { FakeSigningService() }, readerFactory = { _, _ -> FakeReaderGateway() },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 20_000) }, trustServices = { tsa },
            accessNumberStore = { CardAccessNumbers(File(it.noBackupFilesDir, "test-access-numbers"), seal) }))
        compose.mainClock.autoAdvance = false
        launch(capture = false).use { scenario ->
            val model = vm(scenario)
            scenario.onActivity { model.selectSigningMethod(MainViewModel.SigningMethod.NFC) }
            settle()
            awaitTag("sign.readCard")
            clickTag("sign.readCard")
            awaitTag("identity.can")
            clickTag("identity.can")
            awaitTag("pin.accessNumber")
            tag("pin.accessNumber").performTextReplacement(TestCeiCard.ACCESS_NUMBER)
            settle()
            assertTrue(card.commands.isEmpty())
            clickTag("card.readRomanian")
            until("first read without signing", { state(model) }) {
                model.ceiImages.value?.handwriting != null && model.signCards.value.selected.certificate?.isRomanianCEI == true
            }
            val saved = model.knownCards.value.single()
            assertTrue(saved.der.contentEquals(cei.der))
            assertEquals(TestCeiCard.ACCESS_NUMBER, model.keptAccessNumber(saved))
            assertTrue(model.savedDetailIds.value.isEmpty() && model.savedInkIds.value.isEmpty())
            assertEquals(0, card.attempts)
            assertEquals(0, card.signatures)
            assertTrue(model.unlockedDetails.value.containsKey(saved.sha1Hex))
        }
    }

    @Test fun aCardNobodyAnnouncedSignsInTheOrdinaryFlowAndIsAskedLessTheNextTime() {
        // The card lies on the phone: every scan finds it.
        val nfcTag = FakeTag("card", FakeIsoDep { card.transmit(it) })
        radio.cardOnEnable = nfcTag
        radio.representOnIgnore = nfcTag
        FakeMediaStore.install()
        ShadowPdfRenderer.pages = 1
        installContainer(AppContainer(app, signingFactory = { FakeSigningService() }, readerFactory = { _, _ -> FakeReaderGateway() },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 20_000) }, trustServices = { tsa },
            accessNumberStore = { CardAccessNumbers(File(it.noBackupFilesDir, "test-access-numbers"), seal) }))
        compose.mainClock.autoAdvance = false
        launch(capture = false).use { scenario ->
            val model = vm(scenario)
            scenario.onActivity { model.selectSigningMethod(MainViewModel.SigningMethod.NFC) }
            settle()
            assertEquals(MainViewModel.SigningMethod.NFC, model.signingMethod.value)
            assertTrue("no setting, no country to choose", model.knownCards.value.isEmpty())

            // The ordinary sheet: nobody knows yet which card will be held to the phone.
            queue(scenario, "first.pdf")
            assertFalse(showsTag("pin.accessNumber"))
            assertFalse(app.container.consentBroker.pending.value!!.request.isRomanian)
            tag("pin.field").performTextReplacement(TestCeiCard.PIN)
            settle()
            confirmPin()

            // The card says what it is; the scan ends and the same sheet returns for the number printed on it.
            until("the sheet that asks the access number", { state(model) }) {
                app.container.consentBroker.pending.value?.request?.asksAccessNumber == true && showsTag("pin.accessNumber")
            }
            settle()
            drawAll()
            assertNull(app.container.nfc.phase.value)
            assertEquals("no PIN reached the card in the first scan", 0, card.attempts)
            assertTrue(card.commands.all { (it[1].toInt() and 0xFF) in listOf(0xA4, 0xB0) })
            assertTrue(showsTag("pin.romanianCard"))
            assertTrue(shows(string(R.string.ro_pin_title)))
            assertEquals("•".repeat(6), tag("pin.field").fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
            tag("pin.accessNumber").performTextReplacement(TestCeiCard.ACCESS_NUMBER)
            settle()
            confirmPin()

            until("the signed document", { state(model) }) {
                model.signedResults.value.size == 1 && !app.container.busy.value && !model.working.value
            }
            settle()
            drawAll()
            assertEquals(listOf("first-semnat.pdf"), model.signedResults.value.map { it.first })
            assertEquals(1, card.signatures)
            assertEquals(1, card.attempts)
            assertEquals("a Romanian card's signature is not sent to the timestamp service", 0, timestamps)
            // The card is a saved card like any other, and the number stays with it on this device.
            val saved = model.knownCards.value.single()
            assertTrue(saved.isRomanianCEI && saved.der.contentEquals(cei.der))
            assertEquals(TestCeiCard.ACCESS_NUMBER, model.keptAccessNumber(saved))
            assertEquals(cei.sha1Hex, model.signCards.value.selected.certificate?.sha1Hex)
            // Websites and paired computers are not offered it.
            assertNull(app.container.browserNfc.certificate.value)
            assertTrue(app.container.bridgeCards().none { it.certificate.isRomanianCEI })

            // Its photo and handwritten signature are read where a Moldovan card's details are: the number is
            // already there, and no PIN is asked for or sent.
            clickTag("sign.addCardDetails")
            awaitTag("card.readRomanian")
            until("the number kept for the card") {
                tag("pin.accessNumber").fetchSemanticsNode().config[SemanticsProperties.EditableText].text == TestCeiCard.ACCESS_NUMBER
            }
            drawAll()
            clickTag("card.readRomanian")
            until("the card's photo and signature", { state(model) }) {
                model.ceiImages.value != null && !app.container.busy.value && app.container.nfc.phase.value == null
            }
            settle()
            drawAll()
            assertTrue(model.handwritingOf(saved) != null)
            assertEquals("reading the photo sends no PIN", 1, card.attempts)
            assertNull(app.container.consentBroker.pending.value)
            assertTrue(shows(string(R.string.ro_handwriting)))
            clickText(string(R.string.ro_done))
            settle()
            clickText(string(R.string.eidui_close))
            settle()

            // The next document: the signing PIN and one scan, nothing else.
            queue(scenario, "second.pdf") {
                // The handwritten signature is one more picture for the stamp, placed in the standard editor.
                clickDescription(string(R.string.file_options))
                awaitTag("sign.handwriting")
                clickTag("sign.handwriting")
                until("the stamp editor with the handwritten signature", { state(model) + " " + dump() }) { showsTag("stamp.apply") }
                settle()
                drawAll()
                assertTrue(shows(string(R.string.ro_position_handwriting)))
                until("the drawn signature") { runCatching { tag("stamp.apply").assertIsEnabled() }.isSuccess }
                clickTag("stamp.apply")
                until("the stamp on the document") { model.signItems.value.single().stamp?.isHandwritingOf(saved.der) == true }
                settle()
                assertTrue(shows(string(R.string.ro_handwriting)))
            }
            val request = app.container.consentBroker.pending.value!!.request
            assertTrue(request.isRomanian)
            assertEquals("a PDF signature without a timestamp, and the sheet says so", "PAdES-B-B", request.format)
            assertTrue(shows(string(R.string.format_pdf)))
            assertFalse(shows(string(R.string.format_pdf_time)))
            assertFalse(request.asksAccessNumber)
            assertFalse(showsTag("pin.accessNumber"))
            assertFalse(showsTag("pin.romanianCard"))
            assertTrue(shows(string(R.string.ro_pin_title)))
            tag("pin.field").performTextReplacement(TestCeiCard.PIN)
            settle()
            confirmPin()
            until("the second signed document", { state(model) }) {
                model.signedResults.value.map { it.first } == listOf("second-semnat.pdf") && !app.container.busy.value && !model.working.value
            }
            assertEquals(2, card.signatures)
            assertEquals(2, card.attempts)
            assertEquals(0, timestamps)
            assertNull(app.container.consentBroker.pending.value)

            // Removing the saved card removes the number kept with it.
            scenario.onActivity { model.forgetCard(saved.sha1Hex) }
            until("the forgotten card") { model.knownCards.value.isEmpty() }
            assertNull(model.keptAccessNumber(saved))
        }
    }

    /** The app with a Romanian card among its saved cards and no card in any reader. Nothing is on the antenna. */
    private fun withSavedCard(check: (MainViewModel) -> Unit) {
        FakeMediaStore.install()
        org.robolectric.shadow.api.Shadow.extract<org.robolectric.shadows.ShadowBiometricManager>(
            app.getSystemService(android.hardware.biometrics.BiometricManager::class.java)!!).setCanAuthenticate(true)
        installContainer(AppContainer(app, signingFactory = { FakeSigningService() }, readerFactory = { _, _ -> FakeReaderGateway(emptyList()) },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 20_000) }, trustServices = { tsa },
            accessNumberStore = { CardAccessNumbers(File(it.noBackupFilesDir, "test-access-numbers"), seal) }))
        assertTrue(app.container.savedCardIdentities.save(cei))
        try {
            launch(capture = false).use { scenario ->
                val model = vm(scenario)
                navigate("settings")
                clickTag("card.savedPins")
                awaitTag("saved_card_${cei.sha1Hex}")
                clickTag("saved_card_${cei.sha1Hex}")
                awaitTag("saved_card_remove")
                check(model)
            }
        } finally { app.container.savedCardIdentities.delete(cei.sha1Hex) }
    }

    /** A reader of this device that holds [inserted]: every session reaches the same synthetic card. */
    private class ReaderWith(inserted: TestCeiCard) : md.moldsign.app.application.ReaderGateway {
        override val readers = kotlinx.coroutines.flow.MutableStateFlow(
            listOf(md.moldsign.core.ReaderSlot("usb-1", "Test reader", md.moldsign.core.ReaderSlot.State.Card, 1)))
        override val state = kotlinx.coroutines.flow.MutableStateFlow<md.moldsign.core.ReaderState>(md.moldsign.core.ReaderState.CardPresent("Test reader"))
        override val transportProvider = md.moldsign.core.TransportProvider { inserted.local("usb-1") }
        override fun start() {}
        override fun stop() {}
        override fun rescan() {}
        override fun requestPermission(readerId: String?) {}
    }

    /**
     * The app with [inserted] in a reader of this device and among its saved cards, signing through the reader.
     * The signing service is the real one over the synthetic card; nothing is on the antenna.
     */
    private fun inAReader(inserted: TestCeiCard,
                          check: (androidx.test.core.app.ActivityScenario<md.moldsign.app.MainActivity>, MainViewModel) -> Unit) {
        FakeMediaStore.install()
        ShadowPdfRenderer.pages = 1
        org.robolectric.shadow.api.Shadow.extract<org.robolectric.shadows.ShadowBiometricManager>(
            app.getSystemService(android.hardware.biometrics.BiometricManager::class.java)!!).setCanAuthenticate(true)
        installContainer(AppContainer(app,
            signingFactory = { reader -> md.moldsign.core.CardSigningService(reader.transportProvider, reader.state,
                pades = md.moldsign.core.PadesCmsSigner(tsa), xades = md.moldsign.core.XadesDocumentSigner(tsa)) },
            readerFactory = { _, _ -> ReaderWith(inserted) },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 20_000) }, trustServices = { tsa },
            accessNumberStore = { CardAccessNumbers(File(it.noBackupFilesDir, "test-access-numbers"), seal) }))
        assertTrue(app.container.savedCardIdentities.save(cei))
        md.moldsign.app.testing.awaitMain {
            app.container.wallet.value.cards.any { it.isReady && it.certificate?.der.contentEquals(cei.der) == true }
        }
        assertEquals("finding out which card it is asks for no PIN", 0, inserted.attempts)
        // A field that waits for typing keeps the screen busy: frames are produced by hand.
        compose.mainClock.autoAdvance = false
        try {
            launch(capture = false).use { scenario ->
                val model = vm(scenario)
                scenario.onActivity { model.selectSigningMethod(MainViewModel.SigningMethod.Reader) }
                settle()
                assertEquals(MainViewModel.SigningMethod.Reader, model.signingMethod.value)
                check(scenario, model)
            }
        } finally {
            compose.mainClock.autoAdvance = true
            app.container.savedCardIdentities.delete(cei.sha1Hex)
        }
    }

    /** From the saved card's page to the form that reads its photo and handwritten signature. */
    private fun openReadForm(fromSettings: Boolean = true) {
        if (fromSettings) {
            navigate("settings")
            clickTag("card.savedPins")
            until("the saved card") { showsTag("saved_card_${cei.sha1Hex}") }
            clickTag("saved_card_${cei.sha1Hex}")
        }
        until("the card's page") { showsTag("saved_card_remove") }
        clickText(string(R.string.eidui_signed_card_add))
        until("the form that reads the card", { dump() }) { showsTag("card.readRomanian") }
        settle()
    }

    private fun typedNumber() = tag("pin.accessNumber").fetchSemanticsNode().config[SemanticsProperties.EditableText].text
    private fun verifies(card: TestCeiCard) = card.commands.count { (it[1].toInt() and 0xFF) == 0x20 }

    @Test fun aCardInAReaderGivesItsPhotoAndSignatureWithoutAPinAndTheSignatureSignsAPdf() {
        val inserted = TestCeiCard()
        inAReader(inserted) { scenario, model ->
            // The same form as for a card held to the phone: the number printed on the card, and one press.
            openReadForm()
            assertTrue(showsTag("pin.accessNumber"))
            assertTrue(shows(string(R.string.ro_images_hint)))
            assertFalse(showsTag("card.romanianNfcOnly"))
            tag("card.readRomanian").assertIsNotEnabled()
            tag("pin.accessNumber").performTextReplacement(TestCeiCard.ACCESS_NUMBER)
            settle()
            clickTag("card.readRomanian")
            until("the card's photo and signature", { state(model) + " " + dump() }) {
                model.ceiImages.value != null && !app.container.busy.value
            }
            settle()
            drawAll()
            assertTrue(model.handwritingOf(cei) != null)
            assertEquals("reading the photo through the reader sends no PIN", 0, inserted.attempts)
            assertEquals(0, verifies(inserted))
            assertNull(app.container.consentBroker.pending.value)
            assertTrue(shows(string(R.string.ro_handwriting)))
            assertFalse(showsTag("card.romanianNfcOnly"))
            assertFalse(shows(string(R.string.ro_images_failed)))
            assertEquals("nothing went over the antenna", 0, card.transmits)
            // Keeping the photo and the signature with the saved card is offered wherever the device can keep them.
            assertEquals(model.identityVaultAvailable, showsTag("card.saveRomanian"))
            clickText(string(R.string.ro_done))
            settle()
            clickText(string(R.string.eidui_close))
            settle()

            // The handwritten signature is the other stamp: placed on a PDF and signed by the card in the reader.
            navigate("sign")
            queue(scenario, "contract.pdf") {
                clickDescription(string(R.string.file_options))
                awaitTag("sign.handwriting")
                clickTag("sign.handwriting")
                until("the stamp editor with the handwritten signature", { state(model) + " " + dump() }) { showsTag("stamp.apply") }
                settle()
                drawAll()
                assertTrue(shows(string(R.string.ro_position_handwriting)))
                until("the drawn signature") { runCatching { tag("stamp.apply").assertIsEnabled() }.isSuccess }
                clickTag("stamp.apply")
                until("the stamp on the document") { model.signItems.value.single().stamp?.isHandwritingOf(cei.der) == true }
                settle()
                assertTrue(shows(string(R.string.ro_handwriting)))
            }
            val request = app.container.consentBroker.pending.value!!.request
            assertTrue(request.isRomanian)
            assertEquals("PAdES-B-B", request.format)
            assertFalse("a card in a reader needs no access number to sign", request.asksAccessNumber)
            assertEquals("still no PIN before the person typed one", 0, inserted.attempts)
            tag("pin.field").performTextReplacement(TestCeiCard.PIN)
            settle()
            confirmPin()
            until("the signed document", { state(model) + " attempts=${inserted.attempts}" }) {
                model.signedResults.value.map { it.first } == listOf("contract-semnat.pdf") && !app.container.busy.value && !model.working.value
            }
            assertEquals(1, inserted.signatures)
            assertEquals("one PIN for the one signature", 1, inserted.attempts)
            assertEquals(0, timestamps)
            assertEquals(0, card.transmits)
        }
    }

    @Test fun aCardThatDoesNotGiveItsPhotoThroughTheReaderGetsOneSentenceAndKeepsItsNumber() {
        val inserted = TestCeiCard()
        val accessFile = byteArrayOf(0x01, 0x1C)
        val travel = byteArrayOf(0xA0.toByte(), 0, 0, 2, 0x47, 0x10, 0x01)
        inAReader(inserted) { _, model ->
            // The number this device keeps for the card since it signed over NFC.
            app.container.accessNumbers.accepted(TestCeiCard.ACCESS_NUMBER, cei)
            assertEquals(TestCeiCard.ACCESS_NUMBER, model.keptAccessNumber(cei))
            // The card keeps its public access file, or its travel application, for the antenna.
            for ((index, refused) in listOf(accessFile, travel).withIndex()) {
                inserted.refusal = { ins, data -> if (ins == 0xA4 && data.contentEquals(refused)) 0x6A82 else null }
                openReadForm(fromSettings = index == 0)
                until("the kept number") { typedNumber() == TestCeiCard.ACCESS_NUMBER }
                val before = inserted.transmits
                clickTag("card.readRomanian")
                until("the sentence about the reader", { state(model) + " " + dump() }) {
                    showsTag("card.romanianNfcOnly") && !app.container.busy.value
                }
                settle()
                tag("card.romanianNfcOnly").assertTextEquals(string(R.string.ro_images_nfc_only))
                // The form gave way to the sentence: nothing is called wrong, and nothing is offered again.
                assertFalse(showsTag("pin.accessNumber"))
                assertFalse(showsTag("card.readRomanian"))
                assertFalse(shows(string(R.string.ro_images_failed)))
                assertFalse(shows(string(R.string.ro_access_number_wrong)))
                assertNull(model.ceiImages.value)
                assertTrue("the card was asked once", inserted.transmits > before)
                val sent = inserted.transmits
                settle(2_000)
                assertEquals("nothing is tried again by itself", sent, inserted.transmits)
                assertEquals("no PIN", 0, inserted.attempts)
                assertEquals(0, verifies(inserted))
                assertEquals("the number is not called refused", TestCeiCard.ACCESS_NUMBER, model.keptAccessNumber(cei))
                assertEquals(0, card.transmits)
                clickText(string(R.string.ro_done))
                until("the card's page") { showsTag("saved_card_remove") }
            }
        }
    }

    @Test fun aWrongAccessNumberThroughAReaderIsStillAWrongNumber() {
        val inserted = TestCeiCard()
        inAReader(inserted) { _, model ->
            openReadForm()
            tag("pin.accessNumber").performTextReplacement("654321")
            settle()
            clickTag("card.readRomanian")
            until("what a read that failed says", { state(model) + " " + dump() }) {
                shows(string(R.string.ro_images_failed)) && !app.container.busy.value
            }
            settle()
            // What it always showed: the form stays, with the hint to check the number. Not the reader's sentence.
            assertTrue(showsTag("pin.accessNumber") && showsTag("card.readRomanian"))
            assertFalse(showsTag("card.romanianNfcOnly"))
            assertNull(model.ceiImages.value)
            assertEquals(0, inserted.attempts)
            val sent = inserted.transmits
            settle(2_000)
            assertEquals("nothing is tried again by itself", sent, inserted.transmits)
            // The right number, typed by the person, reads the card.
            tag("pin.accessNumber").performTextReplacement(TestCeiCard.ACCESS_NUMBER)
            settle()
            clickTag("card.readRomanian")
            until("the card's photo and signature", { state(model) + " " + dump() }) {
                model.ceiImages.value != null && !app.container.busy.value
            }
            assertEquals(0, inserted.attempts)
            assertEquals(0, verifies(inserted))
        }
    }

    @Test fun theSavedPinOfARomanianCardMayHoldTwelveCharactersWithLetters() = withSavedCard { model ->
        clickText(string(R.string.eidui_pin_set))
        awaitTag("saved_card_pin")
        assertTrue("the field says what this card's PIN may be", shows(string(R.string.ro_pin_format)))
        val save = tag("saved_card_pin_save")
        save.assertIsNotEnabled()
        fun typed() = tag("saved_card_pin").fetchSemanticsNode().config[SemanticsProperties.EditableText].text
        for (value in listOf("12345", "Ab3\$e")) {
            tag("saved_card_pin").performTextReplacement(value)
            settle()
            save.assertIsNotEnabled()
        }
        for (value in listOf("123456", "Ab3\$efgh90", "246810246810")) {
            tag("saved_card_pin").performTextReplacement(value)
            settle()
            save.assertIsEnabled()
            assertEquals(value, typed())
        }
        assertTrue("a password field to the screen and to accessibility services",
            SemanticsProperties.Password in tag("saved_card_pin").fetchSemanticsNode().config)
        // A thirteenth character, or one the card cannot be sent, is not taken: the field keeps what it had.
        for (value in listOf("2468102468101", "24681\u00E9")) {
            tag("saved_card_pin").performTextReplacement(value)
            settle()
            assertEquals("246810246810", typed())
            save.assertIsEnabled()
        }
        // Saving only stores the PIN on this device (here there is no key store to store it in): no card is asked.
        clickTag("saved_card_pin_save")
        awaitText(string(R.string.eidui_failed_save))
        assertFalse(showsTag("saved_card_pin"))
        assertTrue("nothing is kept", model.savedPinIds.value.isEmpty())
        assertEquals("nothing was sent to any card", 0, card.transmits)
    }

    @Test fun aWrongAccessNumberSendsNoPinAndSaysWhereTheDigitsAre() {
        val nfcTag = FakeTag("card", FakeIsoDep { card.transmit(it) })
        radio.cardOnEnable = nfcTag
        radio.representOnIgnore = nfcTag
        FakeMediaStore.install()
        ShadowPdfRenderer.pages = 1
        installContainer(AppContainer(app, signingFactory = { FakeSigningService() }, readerFactory = { _, _ -> FakeReaderGateway() },
            nfcFactory = { NfcSigningController(radio, it, scanTimeoutMs = 20_000) }, trustServices = { tsa },
            accessNumberStore = { CardAccessNumbers(File(it.noBackupFilesDir, "test-access-numbers"), seal) }))
        compose.mainClock.autoAdvance = false
        launch(capture = false).use { scenario ->
            val model = vm(scenario)
            scenario.onActivity { model.selectSigningMethod(MainViewModel.SigningMethod.NFC) }
            settle()
            queue(scenario, "first.pdf")
            tag("pin.field").performTextReplacement(TestCeiCard.PIN)
            settle()
            confirmPin()
            until("the sheet that asks the access number", { state(model) }) {
                app.container.consentBroker.pending.value?.request?.asksAccessNumber == true && showsTag("pin.accessNumber")
            }
            settle()
            tag("pin.accessNumber").performTextReplacement("999999")
            settle()
            confirmPin()
            until("the refusal", { state(model) }) {
                !app.container.busy.value && !model.working.value && model.signItems.value.singleOrNull()?.error != null
            }
            settle()
            drawAll()
            assertTrue(model.signItems.value.single().error is md.moldsign.core.RomanianCeiError.AccessNumberRejected)
            assertTrue(dump(), shows(string(R.string.ro_access_number_wrong)))
            assertEquals("the card refused the number: the PIN was never sent", 0, card.attempts)
            assertEquals(0, card.signatures)
            assertEquals(0, timestamps)
            assertTrue("nothing is kept of a card that did not sign", model.knownCards.value.isEmpty())
            assertNull(app.container.consentBroker.pending.value)
            // The document waits for an explicit new attempt; nothing was retried.
            assertTrue(showsTag("sign.submit"))
        }
    }
}
