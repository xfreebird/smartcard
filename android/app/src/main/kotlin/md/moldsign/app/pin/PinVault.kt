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
import java.nio.ByteBuffer
import java.nio.CharBuffer
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec

/** One DataStore per process for the vault file (internal for the record-handling tests). */
internal val Context.pinStore by preferencesDataStore(name = "pin_vault")

/**
 * PinVault (docs/09 §3.5, AND-06): the PIN QSCD encrypted with an AES-256-GCM key that lives in the
 * Android Keystore and needs user authentication for EVERY use (BiometricPrompt + CryptoObject).
 * Only the ciphertext (IV ‖ ct, Base64) is stored, in DataStore, keyed by the card certificate SHA-1,
 * so another card never receives this card's PIN. The PIN is never logged.
 *
 * Local reader/NFC signing uses [save] after a successful document signature, [load] from the shared
 * consent dialog and [delete] on CardError.WrongPin. Device-credential fallback remains future work.
 */
class PinVault(context: Context) {
    private val appContext = context.applicationContext

    private val key = AuthenticatedKey(appContext, KEY_ALIAS)

    fun isAvailable(): Boolean = key.isAvailable()

    /** Account keys are available even if the reader is unplugged or older certificate metadata is missing. */
    val accounts = appContext.pinStore.data.map { records ->
        records.asMap().keys.mapNotNull { key ->
            key.name.takeIf { it.startsWith(PIN_PREFIX) }?.removePrefix(PIN_PREFIX)
        }.toSet()
    }

    /** Encrypts and stores [pin] after a biometric confirmation. Returns false if the user cancelled. */
    suspend fun save(activity: FragmentActivity, certId: String, pin: CharArray, title: String, subtitle: String): Boolean {
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key.getOrCreate()) }
        val authed = key.authenticate(activity, cipher, title, subtitle) ?: return false
        authed.updateAAD(pinRecordBinding(certId))
        val plain = encodeUtf8(pin)
        try {
            val ct = authed.doFinal(plain)
            val blob = authed.iv + ct
            appContext.pinStore.edit {
                it[prefKey(certId)] = Base64.encodeToString(blob, Base64.NO_WRAP)
                it.remove(stringPreferencesKey("pin_$certId"))
            }
            return true
        } finally {
            plain.fill(0)
        }
    }

    /** Decrypts the stored PIN after a biometric confirmation; null if none, cancelled, or the key was invalidated. */
    suspend fun load(activity: FragmentActivity, certId: String, title: String, subtitle: String): CharArray? {
        val stored = appContext.pinStore.data.first()[prefKey(certId)] ?: return null
        val blob = try { Base64.decode(stored, Base64.NO_WRAP) } catch (_: IllegalArgumentException) {
            delete(certId)
            return null
        }
        if (blob.size < IV_SIZE + 16) {
            delete(certId)
            return null
        }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        try {
            cipher.init(Cipher.DECRYPT_MODE, key.getOrCreate(), GCMParameterSpec(128, blob, 0, IV_SIZE))
        } catch (e: KeyPermanentlyInvalidatedException) {
            // New biometric enrolled: the key is gone for good, so are the stored PINs.
            deleteAll()
            return null
        }
        val authed = key.authenticate(activity, cipher, title, subtitle) ?: return null
        authed.updateAAD(pinRecordBinding(certId))
        val plain = try {
            authed.doFinal(blob, IV_SIZE, blob.size - IV_SIZE)
        } catch (_: javax.crypto.AEADBadTagException) {
            // Corrupted or moved records must never become a PIN attempt on another card.
            delete(certId)
            return null
        }
        return try {
            decodeUtf8(plain)
        } finally {
            plain.fill(0)
        }
    }

    suspend fun delete(certId: String) {
        appContext.pinStore.edit {
            it.remove(prefKey(certId))
            it.remove(stringPreferencesKey("pin_$certId"))
        }
    }

    suspend fun deleteAll() {
        appContext.pinStore.edit { it.clear() }
        key.delete()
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
        const val PIN_PREFIX = "pin_v2_"
        const val KEY_ALIAS = "moldsign.pinvault.v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_SIZE = 12
    }
}

/** Authenticated context binds the ciphertext to both its format and target card. */
internal fun pinRecordBinding(certId: String) = "moldsign.pinvault.v2:$certId".toByteArray(Charsets.UTF_8)
