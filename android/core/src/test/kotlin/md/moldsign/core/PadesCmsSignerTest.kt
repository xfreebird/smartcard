package md.moldsign.core

import java.io.File
import java.nio.charset.StandardCharsets.ISO_8859_1
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.PublicKey
import java.security.Signature
import java.security.cert.CertificateFactory
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class PadesCmsSignerTest {
    private val keys: KeyPair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
    private val certificate = TestCertificates.selfSigned(keys)
    private val clock = Clock.fixed(Instant.parse("2026-10-25T19:30:00Z"), ZoneOffset.ofHours(3))
    private val tsa = RecordingTsa()
    private val signer = PadesCmsSigner(tsa, clock)

    /** What the card does: raw RSA over a ready DigestInfo. */
    private val card = RawSigner { digestInfo ->
        Signature.getInstance("NONEwithRSA").run {
            initSign(keys.private)
            update(digestInfo)
            sign()
        }
    }

    private class RecordingTsa : TrustServices {
        val imprints = mutableListOf<ByteArray>()

        override fun timestamp(messageImprint: ByteArray): ByteArray {
            imprints += messageImprint
            return Der.seq(Der.oid(hexBytes("2A864886F70D010702")), Der.tlv(0xA0, Der.seq(Der.integer(3))))
        }

        override fun fetchCrl(url: String): ByteArray = TODO()

        override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = TODO()
    }

    @Test
    fun signsAPdfWithAValidDetachedCms() {
        val pdf = TestDocuments.samplePdf()
        val signed = signer.sign(pdf, certificate, ChainCerts.chain, card)

        assertArrayEquals("the original bytes stay untouched (incremental update)", pdf, signed.copyOf(pdf.size))
        val signatures = signatures(signed)
        assertEquals(1, signatures.size)
        verify(signatures[0], keys.public, signed.size)
        assertEquals(1, tsa.imprints.size)
        assertArrayEquals("the RFC 3161 token covers sha256(signature)", Sha.sha256(signatures[0].signatureValue), tsa.imprints[0])
        writeForExternalTools("sample-signed.pdf", signed)
    }

    @Test
    fun visibleStampIsCoveredAndEarlierSignatureRemainsValid() {
        val first = signer.sign(TestDocuments.samplePdf(), certificate, ChainCerts.chain, card)
        val second = signer.signVisible(first, certificate, ChainCerts.chain, card, PdfStampPlacement())
        assertArrayEquals(first, second.copyOf(first.size))
        val signatures = signatures(second)
        assertEquals(2, signatures.size)
        verify(signatures[0], keys.public, first.size)
        verify(signatures[1], keys.public, second.size)
        assertTrue(String(second, ISO_8859_1).contains("/AP << /N "))
    }

    @Test
    fun embedsTheSignerAndTheCaChain() {
        val signed = signer.sign(TestDocuments.samplePdf(), certificate, ChainCerts.chain, card)
        val certs = signatures(signed)[0].signedData.children()[3].children().map { it.encoded }
        assertEquals(3, certs.size)
        assertArrayEquals(certificate, certs[0])
        assertArrayEquals(ChainCerts.mdQSign, certs[1])
        assertArrayEquals(ChainCerts.mdTrustCA, certs[2])
    }

    @Test
    fun counterSignsIndirectFieldsWithoutChangingEarlierSignature() {
        val first = signer.sign(TestDocuments.samplePdf(), certificate, ChainCerts.chain, card)
        val text = String(first, ISO_8859_1)
        fun last(pattern: String) = Regex(pattern).findAll(text).last().groupValues[1].toInt()
        val root = last("""/Root\s+(\d+)\s+0\s+R""")
        val acro = last("""/AcroForm\s+(\d+)\s+0\s+R""")
        val array = last("""/Size\s+(\d+)""")
        val previous = last("""startxref\s+(\d+)""")
        val oldFields = Regex("""/Fields\s*(\[[^\]]*\])""").findAll(text).last().groupValues[1]
        val form = "$acro 0 obj\n<< /Fields $array 0 R /SigFlags 3 >>\nendobj\n"
        val arrayObject = "$array 0 obj\n$oldFields\nendobj\n"
        val xref = first.size + form.length + arrayObject.length
        fun offset(n: Int) = n.toString().padStart(10, '0') + " 00000 n \n"
        val revision = form + arrayObject + "xref\n$acro 1\n" + offset(first.size) +
            "$array 1\n" + offset(first.size + form.length) +
            "trailer\n<< /Root $root 0 R /Size ${array + 1} /Prev $previous >>\nstartxref\n$xref\n%%EOF\n"
        val indirect = first + revision.toByteArray(ISO_8859_1)
        val second = signer.sign(indirect, certificate, ChainCerts.chain, card)
        assertArrayEquals(indirect, second.copyOf(indirect.size))
        val signatures = signatures(second)
        assertEquals(2, signatures.size)
        verify(signatures[0], keys.public, first.size)
        verify(signatures[1], keys.public, second.size)
        val updatedFields = Regex("""/Fields\s*\[([^\]]*)\]""").findAll(String(second, ISO_8859_1)).last().groupValues[1]
        assertTrue(updatedFields.startsWith(oldFields.removePrefix("[").removeSuffix("]").trim()))
        // Read the way a viewer would: the form keeps the earlier field and gains the new one.
        val after = PdfStructure(second)
        val retained = after.resolve(after.obj(acro.toLong()).dictValue!!["/Fields"])!!.arrayValue!!
        assertEquals(listOf(oldFields.removePrefix("[").removeSuffix("]").trim(), "${after.nextObjectNumber - 1} 0 R"), retained.map { it.serialized })
        assertFalse(after.rebuilt)
    }

    @Test
    fun unresolvableFieldArrayFailsBeforeSigning() {
        for (fields in listOf("12 0 R", "(text)", "5")) {
            val pdf = TestPdf.build(listOf(1 to "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>",
                3 to "<< /Type /Page /Parent 1 0 R >>", 12 to "<< /Other [] >>",
                2 to "<< /Type /Catalog /Pages 1 0 R /AcroForm << /Fields $fields >> >>"), root = 2)
            var asked = false
            org.junit.Assert.assertThrows(fields, CardError.Format::class.java) {
                signer.sign(pdf, certificate, ChainCerts.chain, RawSigner { asked = true; card.sign(it) })
            }
            org.junit.Assert.assertFalse("the card must not be asked to sign", asked)
        }
    }

    @Test
    fun reasonIsWrittenToTheSignatureAndTheStamp() {
        val pdf = TestDocuments.samplePdf()
        fun signed(reason: PdfSignatureReason, placement: PdfStampPlacement?): String {
            val out = signer.sign(pdf, certificate, ChainCerts.chain, card, reason, placement)
            verify(signatures(out).single(), keys.public, out.size)
            return TestPdf.update(out, pdf)
        }
        assertTrue(signed(PdfSignatureReason.Standard, null).contains("/Reason(MoldSign Signature)"))
        assertTrue(signed(PdfSignatureReason.Custom("Verificat (juridic)"), null).contains("/Reason(Verificat \\(juridic\\))"))
        // Text outside ASCII is written as UTF-16 with a byte order mark, which every reader understands.
        assertTrue(signed(PdfSignatureReason.Endorsed, PdfStampPlacement(language = PdfStampLanguage.RU)).contains("/Reason<FEFF0421043E0433043B0430"))
        // A stamp that names its own reason wins over the call's.
        assertTrue(signed(PdfSignatureReason.Standard, PdfStampPlacement(language = PdfStampLanguage.RO, reason = PdfSignatureReason.Approved)).contains("/Reason(Aprobat)"))
        // The reason is on the stamp too.
        val stamped = signed(PdfSignatureReason.Approved, PdfStampPlacement(language = PdfStampLanguage.EN, emblem = PdfStampEmblem.None))
        assertTrue(stamped.contains("/Reason(Approved)"))
        assertEquals(6, TestPdf.hexStreams(stamped).first { it.startsWith("q 0.65 G") }.split(" Tj ET").size - 1)
    }

    @Test
    fun aSignerWithoutReasonsStillSignsThroughTheReasonCall() {
        // Other implementations of the interface keep working: the reason call falls back to the two older ones.
        val calls = ArrayList<String>()
        val plain = object : PadesSigner {
            override fun sign(pdf: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner): ByteArray {
                calls += "sign"
                return pdf
            }

            override fun signVisible(pdf: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner, placement: PdfStampPlacement): ByteArray {
                calls += "visible"
                return pdf
            }
        }
        plain.sign(ByteArray(0), certificate, ChainCerts.chain, card, PdfSignatureReason.Approved)
        plain.sign(ByteArray(0), certificate, ChainCerts.chain, card, PdfSignatureReason.Approved, PdfStampPlacement())
        assertEquals(listOf("sign", "visible"), calls)
    }

    @Test
    fun protectedAndDamagedFilesFailWithMessagesTheAppCanTellApart() {
        val pages = listOf(1 to "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>", 3 to "<< /Type /Page /Parent 1 0 R >>",
            2 to "<< /Type /Catalog /Pages 1 0 R >>")
        val protectedPdf = TestPdf.build(pages + (4 to "<< /Filter /Standard /V 1 /R 2 >>"), root = 2, trailerExtra = "/Encrypt 4 0 R")
        val noCatalog = TestPdf.build(pages, root = 3)
        fun failure(pdf: ByteArray): String? = org.junit.Assert.assertThrows(CardError.Format::class.java) {
            signer.sign(pdf, certificate, ChainCerts.chain, RawSigner { throw AssertionError("the card must not be asked to sign") })
        }.message
        assertEquals(PdfSigningFailure.ENCRYPTED, failure(protectedPdf))
        assertEquals(PdfSigningFailure.DAMAGED, failure(noCatalog))
        assertEquals(PdfSigningFailure.DAMAGED, failure("just text".toByteArray()))
        assertEquals("The PDF is protected with a password or restrictions and cannot be signed", PdfSigningFailure.ENCRYPTED)
        assertEquals("The PDF is damaged or has a structure that is not supported", PdfSigningFailure.DAMAGED)
        assertEquals("The stamp picture is not a supported SVG file", PdfSigningFailure.EMBLEM)
    }

    @Test
    fun writesTheMetadataTheMoldSignAppWrites() {
        val text = String(signer.sign(TestDocuments.samplePdf(), certificate, ChainCerts.chain, card), ISO_8859_1)
        assertTrue(text.contains("/SubFilter/ETSI.CAdES.detached"))
        assertTrue(text.contains("/M(D:20261025223000+03'00')"))
        assertTrue(text.contains("/Reason(MoldSign Signature) /Location(Moldova) /ContactInfo()"))
        assertTrue(text.contains("/T(Signature1)"))
        assertTrue(text.contains("/Extensions<</ESIC<</BaseVersion/1.7/ExtensionLevel 2>>>>"))
        assertTrue("widget points at the first page", text.contains("/P 3 0 R"))
        assertTrue(text.contains("/Prev "))
    }

    @Test
    fun xrefOffsetsPointAtTheAppendedObjects() {
        val pdf = TestDocuments.samplePdf()
        val signed = signer.sign(pdf, certificate, ChainCerts.chain, card)
        val text = String(signed, ISO_8859_1)
        val xref = text.lastIndexOf("\nxref\n") + 1
        assertEquals("startxref points at the new table", xref, text.substringAfterLast("startxref\n").substringBefore("\n").toInt())
        val entries = Regex("""(\d+) 1\n(\d{10}) 00000 n """).findAll(text.substring(xref)).toList()
        assertEquals(4, entries.size) // signature, AcroForm, field, catalog
        for (e in entries) {
            val num = e.groupValues[1]
            assertTrue("object $num", text.startsWith("$num 0 obj", e.groupValues[2].toInt()))
            assertTrue("offset past the original file", e.groupValues[2].toInt() >= pdf.size)
        }
    }

    @Test
    fun counterSigningKeepsTheFirstSignatureValid() {
        val first = signer.sign(TestDocuments.samplePdf(), certificate, ChainCerts.chain, card)
        val second = signer.sign(first, certificate, ChainCerts.chain, card)

        val signatures = signatures(second)
        assertEquals(2, signatures.size)
        verify(signatures[0], keys.public, first.size) // first signature covers its own revision only
        verify(signatures[1], keys.public, second.size)
        val text = String(second, ISO_8859_1)
        assertTrue(text.contains("/T(Signature2)"))
        assertArrayEquals(first, second.copyOf(first.size))
        assertEquals("one AcroForm, extended", 1,
            Regex("""/Fields\s*\[\s*6\s+0\s+R\s+9\s+0\s+R\s*]""").findAll(text).count())
        writeForExternalTools("sample-countersigned.pdf", second)
    }

    @Test
    fun aTimestampFailureProducesNoDocument() {
        val failing = PadesCmsSigner(object : TrustServices by tsa {
            override fun timestamp(messageImprint: ByteArray): ByteArray = throw CardError.Network("MDQTSA")
        }, clock)
        try {
            failing.sign(TestDocuments.samplePdf(), certificate, ChainCerts.chain, card)
            throw AssertionError("expected CardError.Network")
        } catch (e: CardError.Network) {
            assertEquals("MDQTSA", e.service)
        }
    }

    @Test(expected = CardError.Format::class)
    fun rejectsAFileThatIsNotAPdf() {
        signer.sign("just text".toByteArray(), certificate, ChainCerts.chain, card)
    }

    @Test
    fun theBundledChainIsTheMoldovanPki() {
        val factory = CertificateFactory.getInstance("X.509")
        val subjects = ChainCerts.chain.map { (factory.generateCertificate(it.inputStream()) as java.security.cert.X509Certificate).subjectX500Principal.name }
        assertTrue(subjects[0], subjects[0].contains("CN=MDQSign"))
        assertTrue(subjects[1], subjects[1].contains("CN=mdtrustca"))
        assertArrayEquals(TestCertificates.mdQSign, ChainCerts.mdQSign)
    }

    @Test
    fun timestampRequestMatchesTheSwiftEncoding() {
        val request = TimestampRequest.build(ByteArray(32) { 0x11 })
        assertEquals("3039020101" + "3031" + "300D" + "0609608648016503040201" + "0500" + "0420" + "11".repeat(32) + "0101FF", request.toHex())
    }

    @Test
    fun timestampResponseYieldsTheToken() {
        val token = Der.seq(Der.oid(hexBytes("2A864886F70D010702")), Der.tlv(0xA0, Der.seq(Der.integer(3))))
        assertArrayEquals(token, TimestampRequest.token(Der.seq(Der.seq(Der.integer(0)), token)))
        assertArrayEquals(token, TimestampRequest.token(Der.seq(Der.seq(Der.integer(1)), token))) // grantedWithMods
    }

    @Test(expected = CardError.Network::class)
    fun timestampResponseThatIsNotGrantedIsRejected() {
        TimestampRequest.token(Der.seq(Der.seq(Der.integer(2))))
    }

    /** Live MDQTSA, like the Swift suite: `MSIGN_NETWORK_TESTS=1 ./gradlew :core:test`. Also writes a PDF with a real token. */
    @Test
    fun liveTimestampAuthorityAnswers() {
        assumeTrue(System.getenv("MSIGN_NETWORK_TESTS") == "1")
        val token = MdTrustServices().timestamp(Sha.sha256("signature".toByteArray()))
        val content = Der.read(token)
        assertEquals(0x30, content.tag)
        assertEquals("id-signedData", "2A864886F70D010702", content.children()[0].content.toHex())

        val signed = PadesCmsSigner(MdTrustServices(), clock).sign(TestDocuments.samplePdf(), certificate, ChainCerts.chain, card)
        verify(signatures(signed)[0], keys.public, signed.size)
        writeForExternalTools("live-tsa.pdf", signed)
    }

    // ---------------------------------------------------------------- independent verification

    private class Parsed(val range: List<Int>, val signedBytes: ByteArray, val cms: Der.Node) {
        val signedData: Der.Node get() = cms.children()[1].children()[0]
        private val signerInfo: List<Der.Node> get() = signedData.children()[4].children()[0].children()
        val signedAttributes: Der.Node get() = signerInfo[3]
        val signatureValue: ByteArray get() = signerInfo[5].content
        val unsignedAttributes: Der.Node get() = signerInfo[6]
    }

    private fun signatures(pdf: ByteArray): List<Parsed> {
        val text = String(pdf, ISO_8859_1)
        return Regex("""/ByteRange \[(\d+) (\d+) (\d+) (\d+) ]""").findAll(text).map { m ->
            val (a, b, c, d) = m.groupValues.drop(1).map { it.toInt() }
            assertEquals(0, a)
            assertEquals("the excluded range starts at '<'", '<'.code, pdf[b].toInt())
            assertEquals("and ends after '>'", '>'.code, pdf[c - 1].toInt())
            val hex = String(pdf, b + 1, c - b - 2, ISO_8859_1)
            assertEquals(37960, hex.length)
            val raw = hexBytes(hex)
            val cms = Der.read(raw)
            Parsed(listOf(a, b, c, d), pdf.copyOfRange(0, b) + pdf.copyOfRange(c, c + d), cms)
        }.toList()
    }

    private fun verify(sig: Parsed, publicKey: PublicKey, documentSize: Int) {
        assertTrue(sig.range[2] + sig.range[3] <= documentSize)
        val attrs = sig.signedAttributes.children().associate { attr ->
            val parts = attr.children()
            parts[0].content.toHex() to parts[1].children()[0]
        }
        assertEquals(
            "messageDigest = SHA-256 of the signed byte ranges",
            Sha.sha256(sig.signedBytes).toHex(),
            attrs.getValue("2A864886F70D010904").content.toHex(),
        )
        assertEquals("contentType = id-data", "2A864886F70D010701", attrs.getValue("2A864886F70D010903").content.toHex())
        // signingCertificateV2 (…9.16.2.47), nested SET{SEQ{SEQ{SEQ{OCTET}}}}: the v1 OID + missing nesting broke the portal for weeks
        val essCertId = attrs.getValue("2A864886F70D010910022F").children()[0].children()[0]
        assertEquals(Sha.sha256(certificate).toHex(), essCertId.children()[0].content.toHex())
        // the card signed SET(signedAttrs), not the [0]-tagged form
        val verifier = Signature.getInstance("SHA256withRSA").apply {
            initVerify(publicKey)
            update(Der.tlv(0x31, sig.signedAttributes.content))
        }
        assertTrue("RSA signature over the signed attributes", verifier.verify(sig.signatureValue))
        // unsigned [1]: id-aa-timeStampToken
        assertEquals("2A864886F70D010910020E", sig.unsignedAttributes.children()[0].children()[0].content.toHex())
    }

    // ---------------------------------------------------------------- fixtures

    /** For manual cross-checks with openssl / the Swift validator / iText (docs/02). */
    private fun writeForExternalTools(name: String, bytes: ByteArray) {
        val dir = File("build/pades-test").apply { mkdirs() }
        File(dir, name).writeBytes(bytes)
        File(dir, "signer.der").writeBytes(certificate)
    }

    private companion object {
        fun hexBytes(hex: String): ByteArray = hex.decodeHex()
    }
}
