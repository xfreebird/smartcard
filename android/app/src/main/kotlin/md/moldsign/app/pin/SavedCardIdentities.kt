package md.moldsign.app.pin

import android.content.Context
import android.util.Base64
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import md.moldsign.core.CertificateSummary

/**
 * Same file and account IDs as the released PIN-only app. A certificate is the card's public
 * identity across NFC and USB. The encrypted portrait and the PIN are independent, optional
 * attributes. Keeping their existing accounts avoids a destructive migration on first launch.
 */
class SavedCardIdentities(context: Context) {
    private val preferences = context.getSharedPreferences("saved_card_identities", Context.MODE_PRIVATE)
    private fun profileKey(id: String) = "profile.$id"
    private fun profile(card: CertificateSummary) = if (card.isRomanianCEI) "ro.cei.2025" else "md.cosmox"
    private val defaultKey = "default_card"

    private val _cards = MutableStateFlow(read())
    val cards = _cards.asStateFlow()
    private val _defaultId = MutableStateFlow(defaultId(_cards.value))
    val defaultCardId = _defaultId.asStateFlow()

    @Synchronized
    fun reload() {
        _cards.value = read()
        _defaultId.value = defaultId(_cards.value)
    }

    private fun decode(id: String, value: Any?, tag: Any?): CertificateSummary? {
        if (id == defaultKey || id.startsWith("profile.") || value !is String || value.length > 8192) return null
        return runCatching {
            val der = Base64.decode(value, Base64.NO_WRAP)
            require(der.size <= 4096)
            // Only legacy registrations have no profile. Inconsistent metadata cannot select a PIN role.
            CertificateSummary.eid(der).takeIf { it.sha1Hex == id && (tag == null || tag == profile(it)) }
        }.getOrNull()
    }

    fun read(): List<CertificateSummary> {
        val snapshot = preferences.all
        return snapshot.mapNotNull { (id, value) ->
            decode(id, value, snapshot[profileKey(id)])
        }.sortedBy { it.sha1Hex }
    }

    private fun defaultId(cards: List<CertificateSummary>): String? {
        val preferred = preferences.all[defaultKey] as? String
        // Several cards from a previous app version have no recorded preference.
        // Never choose a person by hash order.
        return cards.firstOrNull { it.sha1Hex == preferred }?.sha1Hex ?: cards.singleOrNull()?.sha1Hex
    }

    @Synchronized
    fun selectDefault(id: String) {
        if (cards.value.none { it.sha1Hex == id }) return
        preferences.edit().putString(defaultKey, id).apply()
        _defaultId.value = id
    }

    @Synchronized
    fun save(certificate: CertificateSummary): Boolean {
        // This directory also offers each identity over NFC. USB-only tokens stay in the live wallet.
        if (certificate.isUsbToken) return false
        val der = certificate.der ?: return false
        if (cards.value.any { it.sha1Hex == certificate.sha1Hex && der.contentEquals(it.der) } &&
            preferences.all[profileKey(certificate.sha1Hex)] == profile(certificate)) return true
        val id = certificate.sha1Hex
        if (der.size > 4096) return false
        val encoded = Base64.encodeToString(der, Base64.NO_WRAP)
        if (decode(id, encoded, profile(certificate)) == null) return false
        // An unreadable legacy entry can be repaired from the exact account's certificate.
        // A valid registration must never be reassigned to different certificate bytes.
        val previous = decode(id, preferences.all[id], null)
        if (previous != null && !der.contentEquals(previous.der)) return false
        val selected = preferences.all[defaultKey] as? String
        val edit = preferences.edit().putString(id, encoded).putString(profileKey(id), profile(certificate))
        if (selected == null || !preferences.contains(selected)) {
            val registered = read()
            edit.putString(defaultKey, if (registered.isEmpty()) id else defaultId(registered))
        }
        edit.apply()
        reload()
        return true
    }

    @Synchronized
    fun delete(id: String) {
        val edit = preferences.edit().remove(id).remove(profileKey(id))
        val remaining = read().filterNot { it.sha1Hex == id }
        edit.putString(defaultKey, defaultId(remaining)).apply()
        reload()
    }
}
