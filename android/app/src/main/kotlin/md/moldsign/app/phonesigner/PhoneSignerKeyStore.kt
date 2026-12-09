package md.moldsign.app.phonesigner

import android.content.Context
import md.moldsign.core.phonesigner.PhoneSignerIdentityKey
import md.moldsign.core.phonesigner.PhoneSignerPeer
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Base64

/** Seals the store's files with a key that cannot leave this device. */
internal interface PhoneSignerSeal {
    fun seal(plain: ByteArray, purpose: String): ByteArray

    /** Null when the bytes were not sealed here for [purpose]; throws when the key cannot be used right now. */
    fun open(sealed: ByteArray, purpose: String): ByteArray?

    fun discard()
}

/**
 * This phone's phone-signer identity and the computers it is paired with (spec/phone-signer.md §3).
 *
 * The private key authenticates the phone to its computers; it never signs documents and gives no access to a
 * card or a PIN. Both files are sealed with a Keystore key and live in the no-backup directory, so they exist on
 * this phone only. The list of computers decides who is answered: a list that does not open trusts nobody.
 */
class PhoneSignerKeyStore internal constructor(private val directory: File, private val seal: PhoneSignerSeal) {
    constructor(context: Context) : this(File(context.applicationContext.noBackupFilesDir, "phone-signer"), KeystoreSeal())

    private val identityFile = File(directory, "identity")
    private val computersFile = File(directory, "computers")

    /**
     * The stored identity, created on first use. Null when the Keystore cannot be used right now: pairing is then
     * unavailable. A key that paired computers depend on is never replaced because it could not be read; that
     * would silently undo every pairing.
     */
    @Synchronized fun identity(): PhoneSignerIdentityKey? = try {
        val stored = identityFile.takeIf { it.isFile }?.readBytes()?.let { seal.open(it, IDENTITY) }
        val known = stored?.takeIf { it.size == RAW_BYTES + POINT_BYTES }?.let {
            runCatching { PhoneSignerIdentityKey(it.copyOfRange(0, RAW_BYTES), it.copyOfRange(RAW_BYTES, it.size)) }.getOrNull()
        }
        stored?.fill(0)
        known ?: if (identityFile.isFile && stored().isNotEmpty()) null else PhoneSignerIdentityKey().also { fresh ->
            val raw = fresh.rawRepresentation
            try { write(identityFile, seal.seal(raw + fresh.publicKey, IDENTITY)) } finally { raw.fill(0) }
        }
    } catch (_: Exception) {
        null
    }

    val peers: List<PhoneSignerPeer>
        @Synchronized get() = try { stored() } catch (_: Exception) { emptyList() }

    /** Throws when the Keystore cannot be used right now, which is not the same as an empty list. */
    private fun stored(): List<PhoneSignerPeer> {
        val sealed = computersFile.takeIf { it.isFile }?.readBytes() ?: return emptyList()
        val text = seal.open(sealed, COMPUTERS)?.toString(Charsets.UTF_8) ?: return emptyList()
        return try {
            val list = JSONArray(text)
            (0 until list.length()).map { index ->
                val item = list.getJSONObject(index)
                // Strict Base64: android.util.Base64 skips characters outside the alphabet instead of refusing them.
                val key = Base64.getDecoder().decode(item.getString("key"))
                require(key.size == POINT_BYTES && (key[0].toInt() == 2 || key[0].toInt() == 3)) { "Not a compressed point" }
                PhoneSignerPeer(key, item.getString("name"), item.getLong("pairedAt"))
            }
        } catch (_: org.json.JSONException) {
            emptyList()
        } catch (_: IllegalArgumentException) {
            emptyList()
        }
    }

    /** False when the list could not be kept: the pairing then lasts only until the app is closed. */
    @Synchronized fun save(peers: List<PhoneSignerPeer>): Boolean = try {
        val list = JSONArray()
        for (peer in peers) {
            list.put(JSONObject().put("key", Base64.getEncoder().encodeToString(peer.key)).put("name", peer.name)
                .put("pairedAt", peer.pairedAt))
        }
        write(computersFile, seal.seal(list.toString().toByteArray(Charsets.UTF_8), COMPUTERS))
        true
    } catch (_: Exception) {
        false
    }

    /** Forgetting the last computer also drops the identity, so a later pairing starts from a fresh key. */
    @Synchronized fun reset() {
        identityFile.delete()
        computersFile.delete()
        seal.discard()
    }

    /** Whole files only: a crash while writing must not leave half a key or half a list. */
    private fun write(file: File, bytes: ByteArray) {
        directory.mkdirs()
        val pending = File(directory, file.name + ".new")
        pending.writeBytes(bytes)
        if (!pending.renameTo(file)) {
            file.delete()
            check(pending.renameTo(file)) { "The phone-signer store cannot be written" }
        }
    }

    private companion object {
        const val IDENTITY = "identity"
        const val COMPUTERS = "computers"
        const val RAW_BYTES = 32
        const val POINT_BYTES = 33
    }
}
