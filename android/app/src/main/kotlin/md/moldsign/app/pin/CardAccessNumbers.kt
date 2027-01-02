package md.moldsign.app.pin

import android.content.Context
import md.moldsign.app.phonesigner.KeystoreSeal
import md.moldsign.app.phonesigner.PhoneSignerSeal
import md.moldsign.core.RomanianCEI
import md.moldsign.core.Sha
import md.moldsign.core.toHex
import java.io.File

/**
 * The card access number (CAN) of a Romanian identity card, kept with the saved card after the card accepted it
 * over NFC, so that the next signature asks for the PIN only (spec/country-profiles.md). It is printed on the
 * card and opens the NFC channel; it is not a PIN and signs nothing. It is sealed with a key of this device's
 * Android Keystore, stays out of backups, and is never written to a log or a diagnostic report.
 */
class CardAccessNumbers internal constructor(private val directory: File, private val seal: PhoneSignerSeal) {
    constructor(context: Context) : this(File(context.noBackupFilesDir, "card-access-numbers"), KeystoreSeal("card_access_numbers_v1"))

    private fun account(certificate: ByteArray) = Sha.sha256(certificate).toHex().lowercase()
    private fun file(certificate: ByteArray) = File(directory, account(certificate))
    private fun purpose(certificate: ByteArray) = "card-access-number.v1:" + account(certificate)

    /** The number kept for exactly this certificate, or null. Anything unreadable is the same as nothing kept. */
    @Synchronized fun number(certificate: ByteArray?): String? {
        certificate ?: return null
        val file = file(certificate)
        val sealed = runCatching { file.takeIf { it.length() in 1..MAX_BYTES }?.readBytes() }.getOrNull() ?: return null
        val plain = runCatching { seal.open(sealed, purpose(certificate)) }.getOrNull()
        val number = plain?.let { String(it, Charsets.US_ASCII) }?.takeIf(RomanianCEI::accepts)
        if (number == null) runCatching { file.delete() }
        return number
    }

    /** After the card accepted [number]. False when it could not be kept: it is then asked for again. */
    @Synchronized fun save(number: String, certificate: ByteArray?): Boolean {
        if (certificate == null || !RomanianCEI.accepts(number) || !RomanianCEI.issued(certificate)) return false
        return runCatching {
            directory.mkdirs()
            val target = file(certificate)
            val pending = File(directory, target.name + ".new")
            pending.writeBytes(seal.seal(number.toByteArray(Charsets.US_ASCII), purpose(certificate)))
            if (!pending.renameTo(target)) { pending.delete(); false } else true
        }.getOrDefault(false)
    }

    /** The card refused the number, or the saved card was removed. */
    @Synchronized fun forget(certificate: ByteArray?) {
        certificate ?: return
        runCatching { file(certificate).delete() }
    }

    private companion object {
        const val MAX_BYTES = 256L
    }
}
