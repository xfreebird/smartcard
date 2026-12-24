package md.moldsign.app.pin

import md.moldsign.core.CertificateSummary
import md.moldsign.core.IdentityDocument
import md.moldsign.core.TestEidCard
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec

/** Exercise the protected record format with an ephemeral test key, never the device Keystore. */
class IdentityRecordTest {
    @Test fun copyIsBoundToTheExactCardEvenForTwoCertificatesWithTheSameHolder() {
        val holder = "0000000000001"
        val first = CertificateSummary.parse(TestEidCard(subjectSerial = holder).certificate)
        val replacement = CertificateSummary.parse(TestEidCard(subjectSerial = holder).certificate)
        // Minimal JPEG headers, a single 1x1 component and a scan.
        val portrait = intArrayOf(255, 216, 255, 192, 0, 11, 8, 0, 1, 0, 1, 1, 1, 17, 0,
            255, 218, 0, 8, 1, 1, 0, 0, 63, 0, 0, 255, 217).map { it.toByte() }.toByteArray()
        val document = IdentityDocument("AA1111111", "TEST", "ANA", "MDA", "MDA", "F", "990301", "330901",
            portrait, personalNumber = holder, fullBirthDate = "19990301")
        val key = KeyGenerator.getInstance("AES").run { init(256); generateKey() }
        val encrypt = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key) }
        val record = IdentityRecord.encrypt(encrypt, first, document)
        fun open(card: CertificateSummary) = IdentityRecord.decrypt(Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, record, 0, 12))
        }, card, record)

        val result = open(first)
        assertArrayEquals(portrait, result.portrait)
        assertEquals(document.documentReference, result.documentReference)
        assertEquals(document.personalNumber, result.personalNumber)
        assertEquals(document.fullBirthDate, result.fullBirthDate)
        assertThrows(AEADBadTagException::class.java) { open(replacement) }
        // Correct encryption and exact certificate binding still cannot authorize another holder.
        val other = CertificateSummary.parse(TestEidCard(subjectSerial = "0000000000002").certificate)
        val wrongHolder = IdentityRecord.encrypt(Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.ENCRYPT_MODE, key)
        }, other, document)
        assertThrows(IdentityHolderMismatch::class.java) {
            IdentityRecord.decrypt(Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, wrongHolder, 0, 12))
            }, other, wrongHolder)
        }
        record[record.lastIndex] = (record.last().toInt() xor 1).toByte()
        assertThrows(AEADBadTagException::class.java) { open(first) }
    }
}
