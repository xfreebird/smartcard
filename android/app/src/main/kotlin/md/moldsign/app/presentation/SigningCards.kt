package md.moldsign.app.presentation

import md.moldsign.core.CertificateSummary
import md.moldsign.core.WalletCard
import md.moldsign.core.WalletState

/** Sign has its own temporary selection. A saved profile is never a synthetic reader. */
internal data class SigningCard(
    val reader: WalletCard? = null,
    val saved: CertificateSummary? = null,
) {
    val certificate get() = reader?.takeIf { it.isReady }?.certificate ?: saved
    val key get() = when {
        saved != null -> "saved-${saved.sha1Hex}"
        reader != null -> "reader-${reader.readerId}-${reader.generation}"
        else -> "other"
    }

    fun matches(other: SigningCard): Boolean {
        // A USB credential belongs to its exact slot and insertion, even if a second
        // reader presents the same certificate. It cannot become a saved eID page.
        if (reader?.choices?.isNotEmpty() == true || certificate?.isEPass2003 == true ||
            other.reader?.choices?.isNotEmpty() == true || other.certificate?.isEPass2003 == true) return key == other.key
        val der = certificate?.der
        if (der != null) return der.contentEquals(other.certificate?.der)
        // A still-reading slot and a demo card have no DER. Never match by name or reader ID alone.
        return key == other.key
    }
}

internal data class SigningCards(val pages: List<SigningCard>, val index: Int, val nfc: Boolean) {
    val selected get() = pages[index]
    val waitingForCard get() = !nfc && selected.saved != null && selected.reader == null
    val canSign get() = nfc || selected.reader?.isReady == true
}

/**
 * Prefer the selected reader when the same certificate appears in multiple slots. A saved card
 * remains selectable without a stored PIN, portrait or connected reader. NFC only offers identities
 * registered for reuse and the explicit unbound scan, never an unregistered USB certificate.
 */
internal fun signingCards(
    wallet: WalletState,
    known: List<CertificateSummary>,
    preferred: CertificateSummary?,
    nfc: Boolean,
    choice: SigningCard?,
    demo: Boolean = false,
): SigningCards {
    val pages = mutableListOf<SigningCard>()
    // "Another card" is the first NFC page and the safe starting point with no chosen profile.
    if (nfc && !demo) pages.add(SigningCard())
    if (!nfc || demo) {
        for (slot in wallet.cards) {
            // A local choice lasts only for this particular discovery result. A reread
            // creates a fresh choices list even when the card was not unplugged.
            val reader = choice?.reader?.takeIf {
                it.readerId == slot.readerId && it.generation == slot.generation &&
                    slot.choices.isNotEmpty() && it.choices === slot.choices &&
                    it.certificate != null && slot.choices.any { candidate -> candidate === it.certificate }
            } ?: slot
            val der = reader.certificate?.der?.takeIf { reader.isReady }
            val saved = der?.takeUnless { reader.certificate?.isEPass2003 == true }
                ?.let { known.firstOrNull { der.contentEquals(it.der) } }
            val card = SigningCard(reader, saved)
            val duplicate = if (der != null) pages.indexOfFirst { it.matches(card) } else -1
            if (duplicate < 0) pages.add(card)
            else if (reader == wallet.selectedCard) pages[duplicate] = card
        }
    }
    for (profile in known) {
        if (!demo && profile.der == null) continue
        val page = SigningCard(saved = profile)
        if (pages.none { page.matches(it) }) pages.add(page)
    }
    val preferredIndex = pages.indexOfFirst { page ->
        if ((!nfc || demo) && wallet.selectedCard != null) page.reader == wallet.selectedCard
        else preferred?.der?.contentEquals(page.certificate?.der) == true
    }
    // Show reader setup only when neither a live slot nor a saved identity exists.
    if (pages.isEmpty()) pages.add(SigningCard())
    val chosen = choice?.let { wanted -> pages.indexOfFirst { wanted.matches(it) } } ?: -1
    val index = when {
        chosen >= 0 -> chosen
        preferredIndex >= 0 -> preferredIndex
        else -> 0
    }
    return SigningCards(pages, index, nfc)
}
