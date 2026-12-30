package md.moldsign.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.cert.X509Certificate
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager

/** The browser-facing routes of the bridge (docs/04): certificate list, async signing, long-poll, PIN sessions. */
class SigningBridgeRoutesTest {
    private val cert = CertificateSummary.parse(TestCertificates.mdQSign)
    private val card = BridgeCard("reader-1", cert)
    private val portal = "https://msign.gov.md"
    private val pdf = "%PDF-1.7 test".toByteArray()
    private val closeables = mutableListOf<AutoCloseable>()

    @After
    fun tearDown() = closeables.forEach { it.close() }

    /** Stand-in for [CardSigningService]: asks consent like the real one and "signs" by prefixing the input. */
    private class FakeService(private val summary: CertificateSummary) : SigningService {
        override val readerState: StateFlow<ReaderState> = MutableStateFlow(ReaderState.NoReader)
        override val progress: StateFlow<SigningStep> = MutableStateFlow(SigningStep.Idle)
        val requesters = mutableListOf<String?>()
        val pinsSeen = mutableListOf<String>()
        val xadesCalls = mutableListOf<String>()

        override fun certificate(reader: String?) = summary

        override fun signPdf(input: Document, consent: Consent, requester: String?, reader: String?, expectedCertificateSha1: String?): SignResult {
            requesters += requester
            val answer = consent.obtain(ConsentRequest(requester, listOf(input.name), "PAdES-T", summary))
            if (answer !is ConsentResult.Pin) throw CardError.Cancelled()
            pinsSeen += String(answer.pin)
            answer.pin.fill('\u0000')
            return SignResult("signed:".toByteArray() + input.bytes, summary, "PAdES-T")
        }

        override fun signXades(
            files: List<Document>, level: XadesLevel, packaging: XadesPackaging, consent: Consent,
            requester: String?, reader: String?, expectedCertificateSha1: String?, digest: XadesDigest,
        ): SignResult {
            requesters += requester
            xadesCalls += "$level/$packaging/$digest/${files.single().name}"
            val answer = consent.obtain(ConsentRequest(requester, files.map { it.name }, "XAdES-${level.name}", summary))
            if (answer !is ConsentResult.Pin) throw CardError.Cancelled()
            answer.pin.fill('\u0000')
            return SignResult("<xades/>".toByteArray(), summary, "XAdES-${level.name}")
        }

        override fun signIDPrimeMPass(input: Document, consent: Consent, requester: String?, reader: String,
            expectedCertificateSha1: String, enabled: () -> Boolean): SignResult {
            xadesCalls += "MPass/$requester/$reader/${String(input.bytes)}"
            val answer = consent.obtain(ConsentRequest(requester, listOf(input.name), "XAdES-T", summary))
            if (answer !is ConsentResult.Pin) throw CardError.Cancelled()
            answer.pin.fill('\u0000')
            if (!enabled()) throw UnsupportedTokenSignatureInput(TokenFamily.IDPRIME, XadesDigest.SHA1, mpass = true)
            return SignResult("<xades/>".toByteArray(), summary, "XAdES-T")
        }

        override fun signDigestInfo(
            digestInfo: ByteArray, documentName: String, consent: Consent,
            requester: String?, reader: String?, expectedCertificateSha1: String?, mpassLogin: Boolean,
        ): RawSignature = TODO("unused")

        override fun verify(file: Document, detachedDocuments: List<Document>): List<ValidationReport> = TODO("unused")
    }

    private fun routes(consent: Consent, cards: List<BridgeCard> = listOf(card), service: FakeService = FakeService(cert)) =
        SigningBridgeRoutes(service, { cards }, consent, pollTimeoutMs = 10_000).also { closeables += it }

    private fun askPin(pin: String = "1234", counter: IntArray = IntArray(1)) = Consent { _ ->
        counter[0]++
        ConsentResult.Pin(pin.toCharArray())
    }

    private fun request(method: String, path: String, query: String? = null, body: String = "", origin: String? = portal, host: String = "localhost.cts.md:18443") =
        BridgeRequest(
            method, path, query,
            listOfNotNull("host" to host, origin?.let { "origin" to it }).toMap(),
            body.toByteArray(),
        )

    private fun signBody(data: ByteArray = pdf, contentType: String = "pdf", sha1Cert: ByteArray? = cert.der) =
        """{"data":"${Base64.getEncoder().encodeToString(data)}","contentType":"$contentType","signFormat":"PAdES-T",""" +
            """"signatureType":"Embedded","algorithm":"SHA256","certificate":{"certificateBase64":"${sha1Cert?.let { Base64.getEncoder().encodeToString(it) }.orEmpty()}"},"pin":""}"""

    private fun pdfBodyWithSelectors(vararg selectors: String?): String =
        (listOf("\"data\":\"${Base64.getEncoder().encodeToString(pdf)}\"", "\"contentType\":\"pdf\"") +
            selectors.filterNotNull()).joinToString(prefix = "{", postfix = "}")

    private fun BridgeResponse.header(name: String) = headers.firstOrNull { it.first.equals(name, ignoreCase = true) }?.second

    private fun BridgeResponse.text() = String(body, Charsets.UTF_8)

    private fun BridgeResponse.signedBytes(): ByteArray {
        val json = MiniJson.parse(text()) as Map<*, *>
        return Base64.getDecoder().decode(json["base64File"] as String)
    }

    private fun sessionOf(created: BridgeResponse): String = created.header("sessionId")!!

    @Test
    fun hostErrorPresentationDoesNotExposeTechnicalFailure() {
        val r = SigningBridgeRoutes(FakeService(cert), { listOf(card) }, askPin(),
            errorMessage = { "Authentication could not be completed." },
            withSigningService = { _, _, _, _ -> throw IllegalStateException("APDU internal failure") })
            .also { closeables += it }
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        val response = r.handle(request("GET", "/sign/data/PKCS11/$id/Any"))
        assertEquals(400, response.status)
        assertTrue(response.text().contains("Authentication could not be completed."))
        assertFalse(response.text().contains("APDU"))
        assertFalse(response.header("error")!!.contains("APDU"))
    }

    @Test
    fun onDemandIdentityListsWithoutOpeningAndUsesSessionService() {
        val fallback = FakeService(cert)
        val contactless = FakeService(cert)
        var openings = 0
        val r = SigningBridgeRoutes(fallback, { listOf(BridgeCard("nfc:${cert.sha1Hex}", cert)) }, askPin(),
            withSigningService = { selected, request, consent, operation ->
                openings++
                assertEquals(cert.sha1Hex, selected.certificate.sha1Hex)
                val answer = consent.obtain(request) as ConsentResult.Pin
                try { operation(contactless, Consent { ConsentResult.Pin(answer.pin.copyOf()) }) }
                finally { answer.pin.fill('\u0000') }
            }).also { closeables += it }
        assertEquals(200, r.handle(request("GET", "/certificates")).status)
        assertEquals(0, openings)
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$id/Any")).status)
        assertEquals(1, openings)
        assertTrue(fallback.pinsSeen.isEmpty())
        assertEquals(listOf("1234"), contactless.pinsSeen)
    }

    @Test
    fun onDemandCancellationNeverFallsBackToReader() {
        val fallback = FakeService(cert)
        var openings = 0
        val r = SigningBridgeRoutes(fallback, { listOf(BridgeCard("nfc:${cert.sha1Hex}", cert)) }, askPin(),
            withSigningService = { _, _, _, _ -> openings++; throw CardError.Cancelled() })
            .also { closeables += it }
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        assertEquals(400, r.handle(request("GET", "/sign/data/PKCS11/$id/Any")).status)
        assertEquals(1, openings)
        assertTrue(fallback.pinsSeen.isEmpty())
    }

    @Test
    fun certificatesListsEveryReadyCardWithItsCertificate() {
        val r = routes(askPin()).handle(request("GET", "/certificates"))
        assertEquals(200, r.status)
        val models = ((MiniJson.parse(r.text()) as Map<*, *>)["certificateModel"] as List<*>)
        assertEquals(1, models.size)
        val m = models.single() as Map<*, *>
        assertEquals(cert.sha1Hex, m["certificateId"])
        assertEquals(cert.subjectDn, m["subjectDN"])
        assertEquals(true, m["privateKeyPresent"])
        assertArrayEquals(TestCertificates.mdQSign, Base64.getDecoder().decode(m["certificateBase64"] as String))
    }

    @Test
    fun certificatesIsEmptyJsonWithoutCards() {
        val r = routes(askPin(), cards = emptyList()).handle(request("GET", "/certificates"))
        assertEquals("""{"certificateModel":[]}""", r.text())
    }

    @Test
    fun signDataAnswers201WithAbsoluteLocationAndEmptyBodyThenLongPollsTheResult() {
        val service = FakeService(cert)
        val r = routes(askPin(), service = service)

        val created = r.handle(request("POST", "/sign/data", body = signBody()))

        assertEquals(201, created.status)
        assertEquals(0, created.body.size)
        val id = sessionOf(created)
        assertEquals("https://localhost.cts.md:18443/sign/data/PKCS11/$id/Any", created.header("Location"))

        // A second allowed origin cannot consume the result, even knowing its identifier.
        assertEquals(404, r.handle(request("GET", "/sign/data/PKCS11/$id/Any", origin = "https://mpass.gov.md")).status)
        assertEquals(404, r.handle(request("GET", "/sign/data/PKCS11/$id/Any", origin = null)).status)
        val done = r.handle(request("GET", "/sign/data/PKCS11/$id/Any"))
        assertEquals(200, done.status)
        assertArrayEquals("signed:".toByteArray() + pdf, done.signedBytes())
        assertEquals(listOf<String?>(portal), service.requesters)
        // answered once: the session is gone
        assertEquals(404, r.handle(request("GET", "/sign/data/PKCS11/$id/Any")).status)
    }

    @Test
    fun pollWaitsForTheUserInsteadOfRedirecting() {
        val asked = CountDownLatch(1)
        val answer = CountDownLatch(1)
        val r = routes(Consent { _ ->
            asked.countDown()
            // Only the test releases the PIN sheet; the limit just keeps a broken run from hanging.
            answer.await(60, TimeUnit.SECONDS)
            ConsentResult.Pin("1234".toCharArray())
        })
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        var response: BridgeResponse? = null
        val poller = Thread { response = r.handle(request("GET", "/sign/data/PKCS11/$id/Any")) }.apply { start() }

        assertTrue(asked.await(60, TimeUnit.SECONDS))
        poller.join(300)
        assertTrue("the poll is held while the PIN sheet is open", poller.isAlive)
        answer.countDown()
        poller.join(60_000)

        assertEquals(200, response?.status)
    }

    @Test
    fun cancelledConsentIsA400WithTheErrorHeader() {
        val r = routes(Consent { ConsentResult.Cancelled })
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))

        val done = r.handle(request("GET", "/sign/data/PKCS11/$id/Any"))

        assertEquals(400, done.status)
        assertEquals("user denied the signing request", done.header("error"))
        assertTrue(done.text().contains("user denied the signing request"))
    }

    @Test
    fun aBatchReusesThePinOfItsFirstDocumentForTheSameOriginAndCard() {
        val asked = IntArray(1)
        val service = FakeService(cert)
        val r = routes(askPin(counter = asked), service = service)

        val first = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$first/Any", query = "keep_pin_session=1")).status)
        val second = sessionOf(r.handle(request("POST", "/sign/data", query = "use_pin_session=$first", body = signBody())))
        assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$second/Any")).status)

        assertEquals("one consent + PIN covers the batch", 1, asked[0])
        assertEquals(listOf("1234", "1234"), service.pinsSeen)

        // another origin never gets the PIN of the batch
        val foreign = sessionOf(r.handle(request("POST", "/sign/data", query = "use_pin_session=$first", body = signBody(), origin = "https://mpass.gov.md")))
        r.handle(request("GET", "/sign/data/PKCS11/$foreign/Any", origin = "https://mpass.gov.md"))
        assertEquals(2, asked[0])
    }

    @Test
    fun changingAPinForgetsOnlyTheMatchingCardsPortalBatch() {
        val asked = IntArray(1)
        val r = routes(askPin(counter = asked))
        val first = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$first/Any", query = "keep_pin_session=1")).status)
        fun next() {
            val id = sessionOf(r.handle(request("POST", "/sign/data", query = "use_pin_session=$first", body = signBody())))
            assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$id/Any")).status)
        }
        r.forgetPinSessions("0".repeat(40))
        next()
        assertEquals(1, asked[0])
        r.forgetPinSessions(cert.sha1Hex.lowercase())
        next()
        assertEquals(2, asked[0])
    }

    @Test
    fun renewedCredentialsOnOneTokenAreDistinctAndRequireAnExactUniqueSelection() {
        val choices = listOf(SimulatedEPass2003.first, SimulatedEPass2003.second).map {
            BridgeCard("token", CertificateSummary.parse(it.certificate).copy(isEPass2003 = true))
        }
        val selected = choices.last()
        val asked = IntArray(1)
        val accepting = FakeService(selected.certificate)
        val r = routes(askPin(counter = asked), choices, accepting)
        val listed = MiniJson.parse(r.handle(request("GET", "/certificates")).text()).list("certificateModel")
        assertEquals(2, listed.map { it.str("label") }.distinct().size)
        assertEquals(choices.map { it.certificate.sha1Hex }, listed.map { it.str("certificateId") })
        fun sign(bridge: SigningBridgeRoutes, der: ByteArray?): Int {
            val id = sessionOf(bridge.handle(request("POST", "/sign/data", body = signBody(sha1Cert = der))))
            return bridge.handle(request("GET", "/sign/data/PKCS11/$id/Any")).status
        }
        assertEquals(400, sign(r, null))
        assertEquals(400, sign(r, cert.der))
        val duplicate = routes(askPin(counter = asked),
            choices + BridgeCard("other-reader", selected.certificate), accepting)
        assertEquals(400, sign(duplicate, selected.der))
        assertEquals(0, asked[0])
        assertEquals(200, sign(r, selected.der))
        assertEquals(1, asked[0])
    }

    @Test
    fun flatCertificateSelectsOnlyTheMatchingCredentialAndMustAgreeWithTheModel() {
        val cards = listOf(SimulatedEPass2003.first, SimulatedEPass2003.second).map {
            BridgeCard("token", CertificateSummary.parse(it.certificate).copy(isEPass2003 = true))
        }
        val selected = cards.last()
        val asked = IntArray(1)
        val r = routes(askPin(counter = asked), cards, FakeService(selected.certificate))
        fun encoded(der: ByteArray) = MiniJson.quote(Base64.getEncoder().encodeToString(der))
        val target = encoded(selected.der)
        val other = encoded(cards.first().der)
        fun submit(flat: String, nested: String? = null, id: String? = null): BridgeResponse {
            val body = pdfBodyWithSelectors(
                "\"certificateBase64\":$flat",
                nested?.let { "\"certificate\":{\"certificateBase64\":$it}" },
                id?.let { "\"certificateId\":${MiniJson.quote(it)}" },
            )
            return r.handle(request("POST", "/sign/data", body = body))
        }
        fun rejected(response: BridgeResponse) {
            assertEquals(400, response.status)
            assertNull(response.header("sessionId"))
        }
        for (bad in listOf("7", "null", "{}", MiniJson.quote(""), MiniJson.quote("  "), MiniJson.quote("!"),
            encoded(byteArrayOf(1, 2, 3)), encoded(selected.der + byteArrayOf(0)))) {
            rejected(submit(bad))
            rejected(submit(bad, target))
        }
        rejected(submit(target, other))
        rejected(submit(other, target))
        rejected(submit(target, MiniJson.quote("")))
        rejected(submit(target, id = cards.first().certificate.sha1Hex))
        assertEquals(0, asked[0])
        for (created in listOf(submit(target), submit(target, target, selected.certificate.sha1Hex))) {
            assertEquals(201, created.status)
            assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/${sessionOf(created)}/Any")).status)
        }
        assertEquals(2, asked[0])
    }

    @Test
    fun certificateIdMustMatchTheProvidedDerBeforeCreatingASession() {
        val cards = listOf(SimulatedEPass2003.first, SimulatedEPass2003.second).map {
            BridgeCard("token", CertificateSummary.parse(it.certificate).copy(isEPass2003 = true))
        }
        val target = cards.last()
        val asked = IntArray(1)
        val r = routes(askPin(counter = asked), cards, FakeService(target.certificate))
        fun submit(nested: String?, topLevel: String? = null, der: ByteArray? = target.der): BridgeResponse {
            var body = signBody(sha1Cert = der)
            if (nested != null) body = body.replace(
                "\"certificateBase64\":", "\"certificateId\":$nested,\"certificateBase64\":")
            if (topLevel != null) body = "{\"certificateId\":$topLevel," + body.drop(1)
            return r.handle(request("POST", "/sign/data", body = body))
        }
        fun rejected(response: BridgeResponse) {
            assertEquals(400, response.status)
            assertNull(response.header("sessionId"))
        }
        val correct = MiniJson.quote(target.certificate.sha1Hex.uppercase())
        val lowercase = MiniJson.quote(target.certificate.sha1Hex.lowercase())
        val conflicting = MiniJson.quote(cards.first().certificate.sha1Hex)
        for (invalid in listOf("7", "null", MiniJson.quote(""), MiniJson.quote("   "), conflicting)) {
            rejected(submit(invalid))
            rejected(submit(correct, invalid))
        }
        rejected(submit(conflicting, correct))
        rejected(submit(null, correct, der = null))
        assertEquals(0, asked[0])
        for ((nested, topLevel) in listOf(lowercase to null, null to correct, correct to lowercase)) {
            val created = submit(nested, topLevel)
            assertEquals(201, created.status)
            assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/${sessionOf(created)}/Any")).status)
        }
        assertEquals(3, asked[0])
    }

    @Test
    fun tokenPinAndStampApprovalAreNeverReusedByThePortal() {
        checkTokenConsent(cert.copy(isEPass2003 = true))
        checkTokenConsent(cert.copy(isIDPrime = true))
        checkTokenConsent(cert.copy(isIDPrime = true, usesSignaturePin = true))
    }

    private fun checkTokenConsent(token: CertificateSummary) {
        val asked = IntArray(1)
        var previews = 0
        val r = SigningBridgeRoutes(FakeService(token), { listOf(BridgeCard("token", token)) },
            askPin(counter = asked), pollTimeoutMs = 10_000,
            previewPdf = { _, _, _ -> previews++; PdfStampDecision.Proceed(null) }).also { closeables += it }
        val first = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$first/Any", query = "keep_pin_session=1")).status)
        val second = sessionOf(r.handle(request("POST", "/sign/data", query = "use_pin_session=$first", body = signBody())))
        assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$second/Any")).status)
        assertEquals(2, asked[0])
        assertEquals(2, previews)
    }

    @Test
    fun malformedCertificateCannotFallBackToTheOnlyConnectedToken() {
        val token = cert.copy(isEPass2003 = true)
        val asked = IntArray(1)
        val r = routes(askPin(counter = asked), listOf(BridgeCard("token", token)), FakeService(token))
        for (invalid in listOf(
            "false", """{"certificateBase64":"!"}""", """{"certificateBase64":7}""",
            """{"certificateId":"${token.sha1Hex}"}""",
            """{"certificateId":"${token.sha1Hex}","certificateBase64":""}""",
        )) {
            val body = signBody(sha1Cert = null).replace("""{"certificateBase64":""}""", invalid)
            assertEquals(400, r.handle(request("POST", "/sign/data", body = body)).status)
        }
        assertEquals(0, asked[0])
    }

    @Test
    fun tokenSwapBeforeConsentFailsEvenWithTheSameSummaryFingerprint() {
        val token = cert.copy(isEPass2003 = true)
        val signature = cert.copy(isIDPrime = true, usesSignaturePin = true)
        for ((selected, live) in listOf(token to cert, token to token.copy(der = TestCertificates.mdTrustCa),
            signature to token, signature to signature.copy(usesSignaturePin = false))) {
            val asked = IntArray(1)
            val r = routes(askPin(counter = asked), listOf(BridgeCard("token", selected)), FakeService(live))
            val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
            assertEquals(400, r.handle(request("GET", "/sign/data/PKCS11/$id/Any")).status)
            assertEquals(0, asked[0])
        }
    }

    @Test
    fun aPollWithoutKeepEndsThePinSession() {
        val asked = IntArray(1)
        val r = routes(askPin(counter = asked))

        val first = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        r.handle(request("GET", "/sign/data/PKCS11/$first/Any")) // no keep_pin_session
        val second = sessionOf(r.handle(request("POST", "/sign/data", query = "use_pin_session=$first", body = signBody())))
        r.handle(request("GET", "/sign/data/PKCS11/$second/Any"))

        assertEquals(2, asked[0])
    }

    @Test
    fun noCertificateMeansTheOnlyConnectedCard() {
        val r = routes(askPin())
        for (model in listOf(null, "null", "\"\"", "{}", """{"certificateBase64":""}""")) {
            val body = pdfBodyWithSelectors(model?.let { "\"certificate\":$it" })
            val id = sessionOf(r.handle(request("POST", "/sign/data", body = body)))
            assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$id/Any")).status)
        }

        val two = routes(askPin(), cards = listOf(card, BridgeCard("reader-2", CertificateSummary.parse(TestCertificates.mdTrustCa))))
        val ambiguous = sessionOf(two.handle(request("POST", "/sign/data", body = signBody(sha1Cert = null))))
        assertEquals(400, two.handle(request("GET", "/sign/data/PKCS11/$ambiguous/Any")).status)
    }

    @Test
    fun aCertificateOfAnotherCardFailsWithoutAskingForAPin() {
        val asked = IntArray(1)
        val r = routes(askPin(counter = asked))
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody(sha1Cert = TestCertificates.mdTrustCa))))

        val done = r.handle(request("GET", "/sign/data/PKCS11/$id/Any"))

        assertEquals(400, done.status)
        assertEquals(0, asked[0])
    }

    @Test
    fun xmlContentGoesToXadesWithTheRequestedDigestAndPackaging() {
        val service = FakeService(cert)
        val r = routes(askPin(), service = service)
        val xml = "<a/>".toByteArray()
        val body = signBody(data = xml, contentType = "xml").replace("\"PAdES-T\"", "\"XAdES-C\"").replace("\"SHA256\"", "\"SHA-1\"")
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = body)))

        val done = r.handle(request("GET", "/sign/data/PKCS11/$id/Any"))

        assertEquals(200, done.status)
        assertArrayEquals("<xades/>".toByteArray(), done.signedBytes())
        assertEquals(listOf("C/Enveloping/SHA1/document.xml"), service.xadesCalls) // "Embedded" = enveloping
    }

    @Test
    fun mpassSafeNetSha1IsTypedBeforeConsentOrAnySigningSession() {
        for (signaturePin in listOf(false, true)) {
            val token = cert.copy(isIDPrime = true, usesSignaturePin = signaturePin)
            val service = FakeService(token)
            val asked = IntArray(1)
            var opened = 0
            var failure: Throwable? = null
            val r = SigningBridgeRoutes(service, { listOf(BridgeCard("token", token)) }, askPin(counter = asked),
                pollTimeoutMs = 10_000, errorMessage = { error ->
                    failure = error
                    "mobile signing unavailable; choose another MPass login method"
                }, withSigningService = { _, _, _, _ -> opened++; error("No signing session may open") })
                .also { closeables += it }
            val origin = "https://mpass.gov.md"
            val body = signBody(data = "fictional login challenge".toByteArray(), contentType = "Text")
                .replace("PAdES-T", "XAdES-T").replace("SHA256", "SHA-1")
            val id = sessionOf(r.handle(request("POST", "/sign/data", body = body, origin = origin)))
            val done = r.handle(request("GET", "/sign/data/PKCS11/$id/Any", origin = origin))
            assertEquals(400, done.status)
            val typed = failure as UnsupportedTokenSignatureInput
            assertEquals(TokenFamily.IDPRIME, typed.family)
            assertEquals(XadesDigest.SHA1, typed.digest)
            assertTrue(typed.mpass)
            assertTrue(done.text().contains("choose another MPass login method"))
            assertEquals(0, asked[0])
            assertEquals(0, opened)
            assertTrue(service.requesters.isEmpty())
            assertTrue(service.xadesCalls.isEmpty())
            assertTrue(service.pinsSeen.isEmpty())
        }
    }

    private fun mpassBody() = signBody(data = "challenge".toByteArray(), contentType = "Text")
        .replace("PAdES-T", "XAdES-T").replace("SHA256", "SHA-1").replace(",\"pin\":\"\"", "")

    /** The answer to one MPass request, what the signer was asked for and how often consent was. */
    private fun mpassLogin(body: String = mpassBody(), origin: String = "https://mpass.gov.md", query: String? = null,
                           signaturePin: Boolean = false, enabled: () -> Boolean = { true }): Triple<Int, List<String>, Int> {
        val token = cert.copy(isIDPrime = true, usesSignaturePin = signaturePin)
        val service = FakeService(token)
        val asked = IntArray(1)
        val r = SigningBridgeRoutes(service, { listOf(BridgeCard("token", token)) }, askPin(counter = asked),
            pollTimeoutMs = 10_000, safeNetMPassEnabled = enabled).also { closeables += it }
        val id = sessionOf(r.handle(request("POST", "/sign/data", query, body, origin)))
        val done = r.handle(request("GET", "/sign/data/PKCS11/$id/Any", origin = origin))
        return Triple(done.status, service.xadesCalls, asked[0])
    }

    @Test
    fun theExactMpassLoginReachesTheNativeSafeNetSigner() {
        assertEquals(Triple(200, listOf("MPass/https://mpass.gov.md/token/challenge"), 1), mpassLogin())
        // Turned off while the person was asked: consent was given, nothing is signed.
        var checks = 0
        assertEquals(400, mpassLogin(enabled = { checks++ == 0 }).first)
        assertEquals(2, checks)
    }

    @Test
    fun anyOtherSha1RequestForSafeNetIsRefusedBeforeConsent() {
        val refused = Triple(400, emptyList<String>(), 0)
        assertEquals(refused, mpassLogin(enabled = { false }))
        assertEquals(refused, mpassLogin(signaturePin = true))
        assertEquals(refused, mpassLogin(origin = portal))
        assertEquals(refused, mpassLogin(origin = "https://mpass.gov.md:443"))
        for (query in listOf("use_pin_session=1", "keep_pin_session=1")) assertEquals(refused, mpassLogin(query = query))
        val exact = mpassBody()
        for (body in listOf(
            exact.replace("\"Text\"", "\"Xml\""), exact.replace("XAdES-T", "XAdES-BES"), exact.replace("Embedded", "Detached"),
            exact.replace("SHA-1", "SHA1"), exact.dropLast(1) + ",\"pin\":\"\"}",
            mpassBody().replace(Base64.getEncoder().encodeToString("challenge".toByteArray()), ""),
        )) assertEquals(body.take(80), refused, mpassLogin(body))
    }

    @Test
    fun mpassLimitationRequiresTheExactHttpsOrigin() {
        val token = cert.copy(isIDPrime = true)
        val origins = mapOf(
            "https://mpass.gov.md" to true, "https://MPASS.GOV.MD:443" to true,
            "http://mpass.gov.md" to false, "https://mpass.gov.md:444" to false,
            "https://mpass.gov.md.evil.example" to false, "https://mpass.gov.md@evil.example" to false,
            "https://user@mpass.gov.md" to false, "https://mpass.gov.md/login" to false,
            "https://mpass.gov.md?login" to false, "https://mpass.gov.md#login" to false,
            "https://msign.gov.md" to false, "not an origin" to false,
        )
        for ((origin, expected) in origins) {
            var failure: Throwable? = null
            val r = SigningBridgeRoutes(FakeService(token), { listOf(BridgeCard("token", token)) },
                Consent { error("No PIN prompt for an unsupported digest") }, pollTimeoutMs = 10_000,
                errorMessage = { failure = it; "unavailable" }).also { closeables += it }
            val body = signBody(contentType = "Text").replace("SHA256", "SHA-1")
            val id = sessionOf(r.handle(request("POST", "/sign/data", body = body, origin = origin)))
            assertEquals(400, r.handle(request("GET", "/sign/data/PKCS11/$id/Any", origin = origin)).status)
            assertEquals(origin, expected, (failure as UnsupportedTokenSignatureInput).mpass)
        }
    }

    @Test
    fun mpassEidEpassAndSupportedSafeNetRequestsKeepTheirNormalConsentAndDigest() {
        val origin = "https://mpass.gov.md"
        val identities = listOf(cert, cert.copy(isEPass2003 = true), cert.copy(isIDPrime = true),
            cert.copy(isIDPrime = true, usesSignaturePin = true))
        for (identity in identities) for (pdf in listOf(false, true)) for (sha1 in listOf(false, true)) {
            if (identity.isIDPrime && !pdf && sha1) continue // The exact refused case is tested above.
            val service = FakeService(identity)
            val asked = IntArray(1)
            val r = routes(askPin(counter = asked), listOf(BridgeCard("reader", identity)), service)
            var body = signBody(contentType = if (pdf) "pdf" else "Text")
            if (sha1) body = body.replace("SHA256", "SHA-1")
            val id = sessionOf(r.handle(request("POST", "/sign/data", body = body, origin = origin)))
            assertEquals(200, r.handle(request("GET", "/sign/data/PKCS11/$id/Any", origin = origin)).status)
            assertEquals(1, asked[0])
            if (pdf) assertEquals(listOf(origin), service.requesters)
            else assertEquals(listOf("T/Enveloping/${if (sha1) "SHA1" else "SHA256"}/document.xml"), service.xadesCalls)
        }
    }

    @Test
    fun badBodiesAndFilePathRoutes() {
        val r = routes(askPin())
        assertEquals(400, r.handle(request("POST", "/sign/data", body = "not json")).status)
        assertEquals(400, r.handle(request("POST", "/sign/data", body = """{"contentType":"pdf"}""")).status)
        assertEquals(501, r.handle(request("POST", "/sign/file", body = "{}")).status)
        assertEquals(404, r.handle(request("GET", "/nope")).status)
        assertEquals(404, r.handle(request("GET", "/sign/data/PKCS11/missing/Any")).status)
    }

    @Test
    fun observerSeesStartAndOutcome() {
        val events = mutableListOf<String>()
        val observer = object : BridgeObserver {
            override fun signStarted(origin: String?) {
                events += "start $origin"
            }

            override fun signFinished(origin: String?, format: String, error: Throwable?) {
                events += "end $format ${error?.javaClass?.simpleName}"
            }
        }
        val r = SigningBridgeRoutes(FakeService(cert), { listOf(card) }, Consent { ConsentResult.Cancelled }, observer, pollTimeoutMs = 10_000)
            .also { closeables += it }
        val id = sessionOf(r.handle(request("POST", "/sign/data", body = signBody())))
        r.handle(request("GET", "/sign/data/PKCS11/$id/Any"))

        assertEquals(listOf("start $portal", "end PAdES-T Cancelled"), events)
    }
}

/** HTTPS listener with the vendor `localhost.cts.md` identity (docs/04, docs/06). */
class BridgeTlsTest {
    private val policy = BridgeOriginPolicy.fromProperties(SpecFiles.read("spec/bridge/allowed-origins.properties"))

    @Test
    fun httpsListenerPresentsTheVendorIdentityAndAnswers() {
        val tls = requireNotNull(BridgeTls.vendorContext()) { "localhost.p12 is not packaged into the core jar" }
        BridgeServer(policy, port = 0, tls = tls).use { server ->
            val port = server.start()
            val trustAll = object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) = Unit
                override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) = Unit
                override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            }
            val client = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trustAll), null) }
            (client.socketFactory.createSocket("127.0.0.1", port) as SSLSocket).use { socket ->
                socket.soTimeout = 5_000
                socket.startHandshake()
                val chain = socket.session.peerCertificates.map { it as X509Certificate }
                assertEquals("CN=localhost.cts.md", chain.first().subjectX500Principal.name)
                assertTrue("the intermediates are sent too", chain.size >= 2)
                socket.outputStream.write("GET /certificates HTTP/1.1\r\nHost: localhost.cts.md\r\nOrigin: https://msign.gov.md\r\n\r\n".toByteArray())
                socket.outputStream.flush()
                val text = socket.inputStream.readBytes().toString(Charsets.ISO_8859_1)
                assertTrue(text, text.startsWith("HTTP/1.1 200 OK"))
                assertFalse(text.contains("Access-Control-Allow-Origin: *"))
            }
        }
    }
}
