package md.moldsign.app.pin

import android.content.Context
import android.util.Base64
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import md.moldsign.app.R
import md.moldsign.core.CertificateSummary
import md.moldsign.core.IdentityDocument
import java.io.IOException
import java.nio.ByteBuffer
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec

internal val Context.identityStore by preferencesDataStore(name = "identity_vault")

/** A separate per-use authentication key and store. Clearing saved PINs cannot destroy card photos. */
class IdentityVault(context: Context) {
    private val key = AuthenticatedKey(context, ALIAS, allowDeviceLock = true)
    fun isAvailable() = key.isAvailable()
    private val store = context.applicationContext.identityStore
    private val keys = store.data.map { prefs -> prefs.asMap().keys.map { it.name }.toSet() }
        .catch { error ->
            // A damaged or unavailable optional photo store must never block signing.
            if (error is IOException) emit(emptySet()) else throw error
        }

    suspend fun save(activity: FragmentActivity, card: CertificateSummary, document: IdentityDocument): Boolean {
        if (card.der == null || !document.matchesSigningCertificate(card)) return false
        return seal(activity, card, card.sha1Hex) { IdentityRecord.encrypt(it, card, document) }
    }

    /**
     * What a Romanian identity card showed (its data and photo), under the same
     * account and key as a Moldovan card's details. The record is bound to the exact certificate.
     */
    suspend fun saveCei(activity: FragmentActivity, card: CertificateSummary, value: ByteArray): Boolean {
        if (!card.isRomanianCEI || card.der == null) return false
        return seal(activity, card, card.sha1Hex) { cipher ->
            cipher.updateAAD(ceiBinding(card))
            cipher.iv + cipher.doFinal(value)
        }
    }

    // Distinct records and AAD prevent a signature from becoming a photo or being used by another card.
    private val inkPrefix = "cei.ink."
    val accounts = keys.map { ids -> ids.filterNot { it.startsWith(inkPrefix) }.toSet() }
    val inkAccounts = keys.map { ids -> ids.mapNotNull { if (it.startsWith(inkPrefix)) it.removePrefix(inkPrefix) else null }.toSet() }

    private fun inkBinding(card: CertificateSummary) = "moldsign.cei.ink.v1:".toByteArray() + requireNotNull(card.der)

    suspend fun saveInk(activity: FragmentActivity, card: CertificateSummary, value: ByteArray): Boolean {
        require(card.isRomanianCEI && value.isNotEmpty())
        return seal(activity, card, inkPrefix + card.sha1Hex) { cipher ->
            cipher.updateAAD(inkBinding(card))
            cipher.iv + cipher.doFinal(value)
        }
    }

    suspend fun loadInk(activity: FragmentActivity, card: CertificateSummary): ByteArray? {
        require(card.isRomanianCEI)
        return open(activity, card, inkPrefix + card.sha1Hex) { cipher, blob ->
            cipher.updateAAD(inkBinding(card))
            cipher.doFinal(blob, IV_BYTES, blob.size - IV_BYTES)
        }
    }

    suspend fun deleteInk(id: String) = delete(inkPrefix + id)

    private fun ceiBinding(card: CertificateSummary) = "moldsign.cei.v1:".toByteArray() + requireNotNull(card.der)

    private suspend fun seal(activity: FragmentActivity, card: CertificateSummary, account: String,
                             encrypt: (Cipher) -> ByteArray): Boolean {
        val cipher = withContext(Dispatchers.IO) {
            Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key.getOrCreate()) }
        }
        val authorized = key.authenticate(activity, cipher, activity.getString(R.string.identity_save_prompt),
            card.commonName) ?: return false
        return withContext(Dispatchers.IO) {
            val blob = encrypt(authorized)
            store.edit { it[stringPreferencesKey(account)] = Base64.encodeToString(blob, Base64.NO_WRAP) }
            true
        }
    }

    suspend fun load(activity: FragmentActivity, card: CertificateSummary): IdentityDocument? {
        return open(activity, card, card.sha1Hex) { cipher, blob -> IdentityRecord.decrypt(cipher, card, blob) }
    }

    suspend fun loadCei(activity: FragmentActivity, card: CertificateSummary): ByteArray? {
        if (!card.isRomanianCEI || card.der == null) return null
        return open(activity, card, card.sha1Hex) { cipher, blob ->
            cipher.updateAAD(ceiBinding(card))
            cipher.doFinal(blob, IV_BYTES, blob.size - IV_BYTES)
        }
    }

    private suspend fun <T> open(activity: FragmentActivity, card: CertificateSummary, account: String,
                                 decrypt: (Cipher, ByteArray) -> T): T? {
        val record = store.data.first()[stringPreferencesKey(account)] ?: return null
        val (blob, cipher) = withContext(Dispatchers.IO) {
            val blob = Base64.decode(record, Base64.NO_WRAP)
            require(blob.size > IV_BYTES + 16)
            blob to Cipher.getInstance(TRANSFORMATION).apply {
                init(Cipher.DECRYPT_MODE, key.getOrCreate(), GCMParameterSpec(128, blob, 0, IV_BYTES))
            }
        }
        val authorized = key.authenticate(activity, cipher, activity.getString(R.string.identity_unlock_prompt),
            card.commonName) ?: return null
        return withContext(Dispatchers.IO) { decrypt(authorized, blob) }
    }

    suspend fun delete(id: String) { store.edit { it.remove(stringPreferencesKey(id)) } }

    private companion object {
        const val ALIAS = "moldsign.identity.v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
    }
}

private const val IV_BYTES = 12

/** A valid record for a different holder must never be shared with the current certificate. */
internal class IdentityHolderMismatch : IllegalArgumentException()

/** Even the document reference stays inside the sealed record. The exact public certificate is AAD. */
internal object IdentityRecord {
    private fun binding(card: CertificateSummary) =
        "moldsign.identity.v1:".toByteArray() + MessageDigest.getInstance("SHA-256").digest(requireNotNull(card.der))

    fun encrypt(cipher: Cipher, card: CertificateSummary, document: IdentityDocument): ByteArray {
        require(cipher.iv.size == IV_BYTES)
        val reference = document.documentReference.toByteArray()
        val preview = document.mobilePreview()
        val plain = ByteBuffer.allocate(4 + reference.size + preview.size)
            .putInt(reference.size).put(reference).put(preview).array()
        preview.fill(0)
        reference.fill(0)
        return try {
            cipher.updateAAD(binding(card))
            cipher.iv + cipher.doFinal(plain)
        } finally { plain.fill(0) }
    }

    fun decrypt(cipher: Cipher, card: CertificateSummary, blob: ByteArray): IdentityDocument {
        cipher.updateAAD(binding(card))
        val plain = cipher.doFinal(blob, IV_BYTES, blob.size - IV_BYTES)
        try {
            val buffer = ByteBuffer.wrap(plain)
            val size = buffer.int
            require(size in 1 until buffer.remaining())
            val reference = String(plain, 4, size, Charsets.UTF_8)
            val preview = plain.copyOfRange(4 + size, plain.size)
            try {
                return IdentityDocument.fromMobilePreview(preview, reference).also {
                    if (!it.matchesSigningCertificate(card)) throw IdentityHolderMismatch()
                }
            } finally { preview.fill(0) }
        } finally { plain.fill(0) }
    }
}
