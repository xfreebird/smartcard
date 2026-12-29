package md.moldsign.app.pin

import android.content.Context
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.util.Base64
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import md.moldsign.core.CertificateSummary
import java.nio.ByteBuffer
import java.nio.CharBuffer
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec

/** One DataStore per process for the vault file (internal for the record-handling tests). */
internal val Context.pinStore by preferencesDataStore(name = "pin_vault")

/**
 * PinVault (docs/09 §3.5, AND-06): the selected credential’s PIN encrypted with an AES-256-GCM key that lives in the
 * Android Keystore and needs user authentication for EVERY use (BiometricPrompt + CryptoObject).
 * Only the ciphertext (IV ‖ ct, Base64) is stored in DataStore. eID accounts keep the certificate SHA-1;
 * native USB accounts bind the full certificate SHA-256, family and PIN role. The PIN is never logged.
 *
 * Local reader/NFC signing uses [save] after a successful document signature, [load] from the shared
 * consent dialog and [delete] after a rejected, blocked or uncertain PIN outcome. Device-credential fallback remains future work.
 */
class PinVault(context: Context) {
    private val appContext = context.applicationContext

    private val key = AuthenticatedKey(appContext, KEY_ALIAS)
    private val tokenIdentities = SavedTokenIdentities(appContext)
    internal val tokens = tokenIdentities.cards

    fun isAvailable(): Boolean = key.isAvailable()

    /** Capture before presenting a PIN/biometric prompt or awaiting any credential operation. */
    internal fun authorizeSave(): (String) -> Boolean = saves.authorize()
    internal fun revokeSave(account: String) = saves.revoke(account)

    /** Account keys are available even if the reader is unplugged or older certificate metadata is missing. */
    val accounts = appContext.pinStore.data.map { records ->
        records.asMap().keys.mapNotNull { key ->
            key.name.takeIf { it.startsWith(PIN_PREFIX) }?.removePrefix(PIN_PREFIX)
        }.toSet()
    }

    /** Store USB public metadata separately from the eID/NFC directory, only after authenticated saving. */
    internal suspend fun save(activity: FragmentActivity, certificate: CertificateSummary, pin: CharArray,
                              title: String, subtitle: String, approval: (String) -> Boolean = { true }): Boolean {
        val account = certificate.pinAccountId ?: return false
        return saveRecord(activity, account, pin, title, subtitle, approval, certificate)
    }

    internal suspend fun load(activity: FragmentActivity, certificate: CertificateSummary,
                              title: String, subtitle: String, approval: (String) -> Boolean = { true }): CharArray? =
        certificate.pinAccountId?.let { loadRecord(activity, it, title, subtitle, approval) }

    /** Encrypts and stores [pin] after a biometric confirmation. Returns false if cancelled or revoked. */
    suspend fun save(activity: FragmentActivity, certId: String, pin: CharArray, title: String, subtitle: String,
                     approval: (String) -> Boolean = { true }): Boolean =
        saveRecord(activity, certId, pin, title, subtitle, approval)

    private suspend fun saveRecord(activity: FragmentActivity, account: String, pin: CharArray, title: String,
                                   subtitle: String, approval: (String) -> Boolean = { true },
                                   certificate: CertificateSummary? = null): Boolean {
        val started = authorizeSave()
        if (!started(account) || !approval(account)) return false
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key.getOrCreate()) }
        if (!started(account) || !approval(account)) return false
        val authed = key.authenticate(activity, cipher, title, subtitle) ?: return false
        if (!started(account) || !approval(account)) return false
        authed.updateAAD(pinRecordBinding(account))
        val plain = encodeUtf8(pin)
        try {
            val ct = authed.doFinal(plain)
            val blob = authed.iv + ct
            return mutations.withLock {
                if (!started(account) || !approval(account)) return@withLock false
                appContext.pinStore.edit {
                    it[prefKey(account)] = Base64.encodeToString(blob, Base64.NO_WRAP)
                    it.remove(stringPreferencesKey("pin_$account"))
                }
                // Deletion can be requested while DataStore suspends. It takes effect before any late metadata save.
                if (!started(account) || !approval(account)) {
                    appContext.pinStore.edit { it.remove(prefKey(account)) }
                    return@withLock false
                }
                certificate?.let(tokenIdentities::save)
                true
            }
        } finally {
            plain.fill(0)
        }
    }

    /** Decrypts the stored PIN after a biometric confirmation; null if none, cancelled, or the key was invalidated. */
    suspend fun load(activity: FragmentActivity, certId: String, title: String, subtitle: String): CharArray? =
        loadRecord(activity, certId, title, subtitle)

    private suspend fun loadRecord(activity: FragmentActivity, certId: String, title: String, subtitle: String,
                                   approval: (String) -> Boolean = { true }): CharArray? {
        val started = authorizeSave()
        val current = { account: String -> started(account) && approval(account) }
        if (!current(certId)) return null
        val stored = appContext.pinStore.data.first()[prefKey(certId)] ?: return null
        if (!current(certId)) return null
        val blob = try { Base64.decode(stored, Base64.NO_WRAP) } catch (_: IllegalArgumentException) {
            discardInvalidRecord(certId, stored, current)
            return null
        }
        if (blob.size < IV_SIZE + 16) {
            discardInvalidRecord(certId, stored, current)
            return null
        }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        try {
            cipher.init(Cipher.DECRYPT_MODE, key.getOrCreate(), GCMParameterSpec(128, blob, 0, IV_SIZE))
        } catch (e: KeyPermanentlyInvalidatedException) {
            // New biometric enrolled: clear only if this lookup still owns authority over the current key.
            mutations.withLock { if (current(certId)) clearAllRecordsAndKey() }
            return null
        }
        if (!current(certId)) return null
        val authed = key.authenticate(activity, cipher, title, subtitle) ?: return null
        if (!current(certId)) return null
        authed.updateAAD(pinRecordBinding(certId))
        val plain = try {
            authed.doFinal(blob, IV_SIZE, blob.size - IV_SIZE)
        } catch (_: javax.crypto.AEADBadTagException) {
            // Corrupted or moved records must never become a PIN attempt on another card.
            discardInvalidRecord(certId, stored, current)
            return null
        }
        return try {
            if (current(certId)) decodeUtf8(plain) else null
        } finally {
            plain.fill(0)
        }
    }

    /** A stale failed lookup must not erase a newer encrypted record or its public token metadata. */
    internal suspend fun discardInvalidRecord(account: String, expected: String,
                                             approval: (String) -> Boolean): Boolean = mutations.withLock {
        if (!approval(account)) return@withLock false
        var removed = false
        appContext.pinStore.edit { records ->
            if (approval(account) && records[prefKey(account)] == expected) {
                records.remove(prefKey(account))
                records.remove(stringPreferencesKey("pin_$account"))
                removed = true
            }
        }
        if (removed) {
            tokenIdentities.delete(account)
            revokeSave(account)
        }
        removed
    }

    suspend fun delete(certId: String) {
        revokeSave(certId)
        mutations.withLock {
            tokenIdentities.delete(certId)
            appContext.pinStore.edit {
                it.remove(prefKey(certId))
                it.remove(stringPreferencesKey("pin_$certId"))
            }
            // Also reject approvals issued while deletion was waiting for the store.
            revokeSave(certId)
        }
    }

    suspend fun deleteAll() {
        saves.revokeAll()
        mutations.withLock { clearAllRecordsAndKey() }
    }

    /** Caller holds [mutations]; key invalidation and explicit DeleteAll use the same serialized cleanup. */
    private suspend fun clearAllRecordsAndKey() {
        saves.revokeAll()
        tokenIdentities.deleteAll()
        try {
            appContext.pinStore.edit { it.clear() }
            key.delete()
        } finally {
            // A save waiting on biometrics may have acquired the former key during deletion.
            saves.revokeAll()
        }
    }

    // V1 records are unbound. Only replace them after signing or explicit PIN setup.
    private fun prefKey(certId: String) = stringPreferencesKey("$PIN_PREFIX$certId")

    private fun encodeUtf8(chars: CharArray): ByteArray {
        val bb = Charsets.UTF_8.encode(CharBuffer.wrap(chars))
        return ByteArray(bb.remaining()).also { bb.get(it); bb.array().fill(0) }
    }

    private fun decodeUtf8(bytes: ByteArray): CharArray {
        val cb = Charsets.UTF_8.decode(ByteBuffer.wrap(bytes))
        return CharArray(cb.remaining()).also { cb.get(it); cb.array().fill('\u0000') }
    }

    private companion object {
        // Multiple app compositions still share the one DataStore and its revocation boundary in this process.
        val saves = PinSaveRevocations()
        val mutations = Mutex()
        const val PIN_PREFIX = "pin_v2_"
        const val KEY_ALIAS = "moldsign.pinvault.v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_SIZE = 12
    }
}

/** Authenticated context binds the ciphertext to both its format and target card. */
internal fun pinRecordBinding(certId: String) = "moldsign.pinvault.v2:$certId".toByteArray(Charsets.UTF_8)
