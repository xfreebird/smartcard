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
}
