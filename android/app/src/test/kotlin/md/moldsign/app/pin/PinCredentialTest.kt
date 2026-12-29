package md.moldsign.app.pin

import md.moldsign.core.CardError
import md.moldsign.core.ChainCerts
import md.moldsign.core.Sha
import md.moldsign.core.toHex
import org.junit.Assert.*
import org.junit.Test
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class PinCredentialTest {
    private val certificate = md.moldsign.core.CertificateSummary.parse(md.moldsign.core.ChainCerts.chain.first())

    @Test fun eidKeepsItsSharedReaderAndNfcAccount() {
        assertEquals(certificate.sha1Hex, certificate.pinAccountId)
    }

    @Test fun nativeAccountsBindFullDerFamilyAndPinRole() {
        val hash = Sha.sha256(requireNotNull(certificate.der)).toHex().lowercase()
        val epass = certificate.copy(isEPass2003 = true)
        val safeNet = certificate.copy(isIDPrime = true)
        assertEquals("token-v1:epass2003:user:$hash", epass.pinAccountId)
        assertEquals("token-v1:idprime:user:$hash", safeNet.pinAccountId)
        assertEquals("token-v1:idprime:signature:$hash", safeNet.copy(usesSignaturePin = true).pinAccountId)
        assertNotEquals(safeNet.pinAccountId, safeNet.copy(der = ChainCerts.chain.last()).pinAccountId)
        assertNull(safeNet.copy(der = null).pinAccountId)
        assertNull(safeNet.copy(isEPass2003 = true).pinAccountId)
        assertNull(epass.copy(usesSignaturePin = true).pinAccountId)
    }

    @Test fun movingCiphertextToAnotherTokenCredentialFailsAuthentication() {
        val safeNet = certificate.copy(isIDPrime = true)
        val original = requireNotNull(safeNet.pinAccountId)
        val key = SecretKeySpec(ByteArray(32) { it.toByte() }, "AES")
        val encrypt = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.ENCRYPT_MODE, key)
            updateAAD(pinRecordBinding(original))
        }
        val plaintext = ByteArray(6) { '7'.code.toByte() }
        val ciphertext = encrypt.doFinal(plaintext)
        try {
            for (other in listOf(certificate, safeNet.copy(usesSignaturePin = true),
                certificate.copy(isEPass2003 = true), safeNet.copy(der = ChainCerts.chain.last()))) {
                val decrypt = Cipher.getInstance("AES/GCM/NoPadding").apply {
                    init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, encrypt.iv))
                    updateAAD(pinRecordBinding(requireNotNull(other.pinAccountId)))
                }
                assertThrows(AEADBadTagException::class.java) { decrypt.doFinal(ciphertext) }
            }
        } finally { plaintext.fill(0) }
    }

    @Test fun rejectedBlockedAndUncertainPinOutcomesInvalidateSavedCredentials() {
        assertTrue(CardError.WrongPin(2).invalidatesSavedPin)
        assertTrue(CardError.PinBlocked().invalidatesSavedPin)
        assertTrue(CardError.TokenPinOutcomeUnknown("SafeNet").invalidatesSavedPin)
        assertFalse(CardError.CardChanged("before", "after").invalidatesSavedPin)
        assertFalse(CardError.NoCard().invalidatesSavedPin)
        assertFalse(CardError.Cancelled().invalidatesSavedPin)
    }

    @Test fun onlyCanonicalNativeAccountsAreExposedAsTokenMetadata() {
        val user = requireNotNull(certificate.copy(isIDPrime = true).pinAccountId)
        val fields = requireNotNull(TokenPinIdentity.parse(user))
        assertEquals("idprime", fields.family)
        assertEquals("user", fields.role)
        assertEquals(64, fields.certificateSha256.length)
        assertNotNull(TokenPinIdentity.parse(requireNotNull(certificate.copy(isIDPrime = true, usesSignaturePin = true).pinAccountId)))
        assertNotNull(TokenPinIdentity.parse(requireNotNull(certificate.copy(isEPass2003 = true).pinAccountId)))
        for (invalid in listOf(certificate.sha1Hex, user.uppercase(), user.replace(":user:", ":admin:"),
            user.replace(":idprime:user:", ":epass2003:signature:"), user + ":extra", user.dropLast(1))) {
            assertNull(invalid, TokenPinIdentity.parse(invalid))
        }
    }
}
