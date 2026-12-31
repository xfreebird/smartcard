package md.moldsign.app.pin

import md.moldsign.core.CardError
import md.moldsign.core.CertificateSummary
import md.moldsign.core.Sha
import md.moldsign.core.toHex

/** eID accounts stay shared by reader/NFC; USB PINs belong to exact certificate bytes, family and role. */
internal val CertificateSummary.pinAccountId: String?
    get() {
        if (!isUsbToken) return sha1Hex
        val family = when {
            isEPass2003 && !isIDPrime && !usesSignaturePin -> "epass2003"
            isIDPrime && !isEPass2003 -> "idprime"
            else -> return null
        }
        val certificate = der?.takeIf { it.isNotEmpty() } ?: return null
        val role = if (usesSignaturePin) "signature" else "user"
        return "token-v1:$family:$role:${Sha.sha256(certificate).toHex().lowercase()}"
    }

/** Public account fields only, used to manage records whose certificate metadata is unavailable. */
internal data class TokenPinIdentity(val family: String, val role: String, val certificateSha256: String) {
    companion object {
        fun parse(account: String): TokenPinIdentity? {
            val parts = account.split(':')
            if (parts.size != 4 || parts[0] != "token-v1" ||
                parts[1] !in setOf("epass2003", "idprime") || parts[2] !in setOf("user", "signature") ||
                (parts[1] == "epass2003" && parts[2] != "user") ||
                parts[3].length != 64 || parts[3].any { it !in '0'..'9' && it !in 'a'..'f' }) return null
            return TokenPinIdentity(parts[1], parts[2], parts[3])
        }
    }
}

/** A rejected or uncertain PIN must never be offered from the vault for another attempt. */
internal val Throwable.invalidatesSavedPin: Boolean
    get() = this is CardError.WrongPin || this is CardError.PinBlocked || this is CardError.TokenPinOutcomeUnknown
