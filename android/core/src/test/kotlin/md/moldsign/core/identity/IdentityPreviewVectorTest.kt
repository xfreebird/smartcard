package md.moldsign.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.util.Base64

class IdentityPreviewVectorTest {
    @Test fun idpV1StorageAndPhoneTransfer() {
        val vectors = MiniJson.parse(SpecFiles.read("spec/vectors/identity-preview.json"))
        val certificate = Base64.getDecoder().decode(vectors.str("certificate"))
        for (format in listOf("jpeg", "jp2")) {
            val sample = vectors.obj(format)
            fun bytes(key: String) = Base64.getDecoder().decode(sample.str(key))
            val chip = IdentityDocument.parse(bytes("dg1"), bytes("dg2"), bytes("dg11"))
            val reference = sample.str("reference")
            val mobile = bytes("mobilePreview")
            val saved = bytes("savedPreview")
            assertEquals(reference, chip.documentReference)
            assertArrayEquals(mobile, chip.mobilePreview())
            assertArrayEquals(saved, chip.savedPreview(certificate))

            // The phone sends a certificate-bound copy of its document-bound vault entry.
            val phone = IdentityDocument.fromMobilePreview(mobile, reference)
            assertArrayEquals(saved, phone.savedPreview(certificate))
            assertThrows(IllegalArgumentException::class.java) { IdentityDocument.fromMobilePreview(saved, reference) }
        }
    }
}
