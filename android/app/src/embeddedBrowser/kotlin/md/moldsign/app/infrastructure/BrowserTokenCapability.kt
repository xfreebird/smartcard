package md.moldsign.app.infrastructure

import md.moldsign.core.WalletState
import md.moldsign.core.ReaderSlot
import java.util.Date

/** Presentation capability only. The bridge still binds the live certificate, PIN role and requested algorithm. */
internal object BrowserTokenCapability {
    fun available(wallet: WalletState, readerMethod: Boolean, nativeEnabled: Boolean, demo: Boolean,
                  now: Date = Date()): Boolean {
        if (!readerMethod || !nativeEnabled || demo) return false
        val selected = wallet.selectedCard?.takeIf { it.isReady && it.generation > 0 } ?: return false
        if (wallet.readers.none { it.id == selected.readerId && it.state == ReaderSlot.State.Card &&
                it.generation == selected.generation }) return false
        val certificate = selected.certificate ?: return false
        if (certificate.der?.isNotEmpty() != true || now.before(certificate.notBefore) || now.after(certificate.notAfter)) return false
        return when {
            certificate.isEPass2003 && !certificate.isIDPrime -> !certificate.usesSignaturePin
            certificate.isIDPrime && !certificate.isEPass2003 -> true
            else -> false
        }
    }
}
