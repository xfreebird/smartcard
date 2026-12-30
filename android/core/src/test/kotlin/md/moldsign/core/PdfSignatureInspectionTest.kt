package md.moldsign.core

import org.junit.Assert.*
import org.junit.Test

class PdfSignatureInspectionTest {
    @Test fun malformedPdfDoesNotProduceAnUnsignedVerdict() {
        assertThrows(CardError::class.java) { PdfSignatureInspection.inspect("not a PDF".toByteArray()) }
        assertThrows(CardError::class.java) { PdfSignatureInspection.inspect("%PDF-1.7\n%%EOF".toByteArray()) }
    }

    @Test fun signerIdentityDoesNotPromoteAnInvalidWholeFileVerdict() {
        val report = ValidationReport("TEST PERSON", null, null, null, false, true, true,
            certificateDetails = mapOf("Subject · Organization" to "EXEMPLU 1234567890123"))
        assertEquals("TEST PERSON · EXEMPLU", PdfSignatureInspection.signerLabel(report))
        assertEquals(Verdict.Invalid, Verdict.of(listOf(report)))
        assertEquals("EXEMPLU 1234567890123", report.certificateDetails["Subject · Organization"])
    }

    private fun report(sound: Boolean = true, name: String = "POPESCU ION", details: Map<String, String> = emptyMap()) =
        ValidationReport(name, null, null, null, true, sound, true, certificateDetails = details)

    @Test fun signaturesWithAProblemAreNeverHidden() {
        fun shown(vararg sound: Boolean, all: Boolean = false) = PdfSignatureInspection.visible(sound.map { report(it) }, all)
        assertEquals(emptyList<Int>(), shown())
        assertEquals(listOf(0, 1, 2), shown(true, false, true))
        assertEquals("the newest", listOf(2, 3, 4), shown(true, true, true, true, true))
        assertEquals("a problem and the newest two", listOf(0, 4, 5), shown(false, true, true, true, true, true))
        assertEquals("every problem", listOf(0, 1, 2, 3), shown(false, false, false, false, true))
        assertEquals(listOf(0, 1, 2, 3), shown(true, true, true, true, all = true))
    }

    @Test fun youIsThePersonalNumberOrTheCertificateNeverTheName() {
        val mine = CertificateSummary.parse(TestEidCard("POPESCU ION", "2000000000001").certificate)
        val unnumbered = CertificateSummary.parse(TestEidCard("POPESCU ION").certificate)
        fun number(value: String) = mapOf("Subject · Personal identifier" to value)
        val same = number("2000000000001")
        assertTrue(PdfSignatureInspection.includes(mine, listOf(report(name = "OTHER"), report(name = "OTHER", details = same))))
        assertFalse("not a valid signature", PdfSignatureInspection.includes(mine, listOf(report(sound = false, details = same))))
        assertFalse("only the name", PdfSignatureInspection.includes(mine, listOf(report(details = number("2000000000002")))))
        assertFalse(PdfSignatureInspection.includes(unnumbered, listOf(report(), report(details = same))))
        val print = mapOf("SHA-256 fingerprint" to Sha.sha256(requireNotNull(unnumbered.der)).toHex())
        assertTrue(PdfSignatureInspection.includes(unnumbered, listOf(report(name = "OTHER", details = print))))
        assertFalse(PdfSignatureInspection.includes(mine, listOf(report(details = print))))
        assertFalse(PdfSignatureInspection.includes(null, listOf(report(details = same))))
        assertFalse(PdfSignatureInspection.includes(mine, emptyList()))
    }
}
