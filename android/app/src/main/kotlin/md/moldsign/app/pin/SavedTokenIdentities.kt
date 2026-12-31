package md.moldsign.app.pin

import android.content.Context
import android.util.Base64
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import md.moldsign.core.CertificateSummary
import org.json.JSONObject

/** Public USB identity metadata for managing a saved PIN while disconnected. Never an NFC identity. */
internal class SavedTokenIdentities(context: Context) {
    private val preferences = context.getSharedPreferences("saved_token_identities", Context.MODE_PRIVATE)
    private val _cards = MutableStateFlow(read())
    val cards = _cards.asStateFlow()

    private fun read(): List<CertificateSummary> = preferences.all.mapNotNull { (id, encoded) ->
        if (encoded !is String || encoded.length > 16384) return@mapNotNull null
        runCatching {
            val record = JSONObject(encoded)
            val family = record.getString("family")
            require(family == "epass2003" || family == "idprime")
            val role = record.getString("role")
            require(role == "user" || family == "idprime" && role == "signature")
            val der = Base64.decode(record.getString("certificate"), Base64.NO_WRAP)
            require(der.size in 1..8192)
            CertificateSummary.parse(der).copy(isEPass2003 = family == "epass2003", isIDPrime = family == "idprime",
                usesSignaturePin = role == "signature").takeIf { it.pinAccountId == id }
        }.getOrNull()
    }.sortedBy { it.pinAccountId }

    @Synchronized fun save(certificate: CertificateSummary) {
        if (!certificate.isUsbToken) return
        val id = certificate.pinAccountId ?: return
        val der = certificate.der?.takeIf { it.size in 1..8192 } ?: return
        // Validate the exact DER before recording its presentation. No PIN is stored here.
        if (runCatching { CertificateSummary.parse(der).sha1Hex }.getOrNull() != certificate.sha1Hex) return
        val record = JSONObject().put("family", if (certificate.isEPass2003) "epass2003" else "idprime")
            .put("role", if (certificate.usesSignaturePin) "signature" else "user")
            .put("certificate", Base64.encodeToString(der, Base64.NO_WRAP))
        preferences.edit().putString(id, record.toString()).apply()
        _cards.value = read()
    }

    @Synchronized fun delete(id: String) {
        preferences.edit().remove(id).apply()
        _cards.value = read()
    }

    @Synchronized fun deleteAll() {
        preferences.edit().clear().apply()
        _cards.value = emptyList()
    }
}
