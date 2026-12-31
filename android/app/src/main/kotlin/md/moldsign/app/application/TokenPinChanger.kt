package md.moldsign.app.application

import android.util.Log
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import md.moldsign.app.infrastructure.demo.DemoSigningService
import md.moldsign.app.pin.TokenPinIdentity
import md.moldsign.app.pin.pinAccountId
import md.moldsign.core.CardError
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ReaderSlot
import md.moldsign.core.SigningService
import md.moldsign.core.TokenPinChangeOutcome
import md.moldsign.core.TokenPinChangeResult
import md.moldsign.core.TokenPinChangeResultKind
import md.moldsign.core.TokenPinChangeStep
import md.moldsign.core.TokenPinChangeStop
import md.moldsign.core.TokenPinInputIssue
import md.moldsign.core.TokenPinRetries
import md.moldsign.core.TokenPinVaultImpact
import md.moldsign.core.WalletCard
import java.util.concurrent.atomic.AtomicReference

/** One insertion of a token and the certificate whose user PIN is meant. Another insertion is another target. */
data class TokenPinTarget(val card: WalletCard, val certificate: CertificateSummary)

/** Whether "Change PIN" can be used, and why not. */
enum class TokenPinChangeAvailability { Available, SignaturePin, NotConnected, Unsupported }

/** How a token PIN change ended. Never carries a PIN. */
sealed class TokenPinChangeEnd {
    /** The token was asked: see the kind. [savedRemoved]: a PIN saved on this device was deleted before that. */
    data class Finished(val result: TokenPinChangeResult, val savedRemoved: Boolean) : TokenPinChangeEnd()
    /** The core or the token's public state stopped it before a PIN was sent. */
    data class Stopped(val reason: TokenPinChangeStop) : TokenPinChangeEnd()
    /** The PIN saved on this device could not be deleted, so none was sent. */
    object SavedPinNotRemoved : TokenPinChangeEnd()
    /** The holder closed the sheet before a PIN was sent. */
    object Cancelled : TokenPinChangeEnd()
    /** The reader or the token failed before a PIN was sent. */
    data class Failed(val error: Exception) : TokenPinChangeEnd()
    /** Not this insertion any more, or the reader is busy. */
    object Unavailable : TokenPinChangeEnd()

    val changed: Boolean get() = this is Finished && result.kind in CONFIRMED

    /** False while the holder may correct a field and ask for a new change. */
    val isFinal: Boolean get() = when (this) {
        is Finished -> result.kind !in setOf(TokenPinChangeResultKind.WRONG_CURRENT, TokenPinChangeResultKind.POLICY_REFUSED_UNCHANGED)
        is Stopped -> reason !is TokenPinChangeStop.Input
        SavedPinNotRemoved, Cancelled -> false
        is Failed, Unavailable -> true
    }

    companion object {
        internal val CONFIRMED = setOf(TokenPinChangeResultKind.CHANGED, TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE)
    }
}

/**
 * The PIN change of a native USB token in a reader of this phone (spec/token-pin-change.md). One change per request
 * and nothing is retried. A PIN saved for the token's user role is deleted before the new one can be sent, so a lost
 * answer never leaves an old PIN to be offered; the new one is saved only when the holder asks for it afterwards.
 */
class TokenPinChanger internal constructor(
    private val container: AppContainer,
    private val removeSaved: suspend (Set<String>) -> Unit = { accounts ->
        accounts.forEach { container.pinVault.delete(it) }
        check(container.pinVault.accounts.first().none { it in accounts }) { "saved PIN still present" }
    },
    private val writeSaved: suspend (FragmentActivity, CertificateSummary, CharArray, String, (String) -> Boolean) -> Boolean =
        { activity, certificate, pin, title, approval ->
            container.pinVault.save(activity, certificate, pin, title, certificate.commonName, approval)
        },
) {
    private enum class Phase { PREPARING, CANCELLED, REMOVING, SENT }
    private class SavedPinKept : Exception()

    private val _step = MutableStateFlow<TokenPinChangeStep?>(null)
    /** The step of a running change. */
    val step = _step.asStateFlow()

    private val running = AtomicReference<AtomicReference<Phase>?>()
    /** The account whose change the token just confirmed: the only one whose new PIN may be saved. */
    private val confirmed = AtomicReference<String?>()

    // A debug preview keeps the real signing service, which must never see its fictional readers.
    private val service: SigningService
        get() = if (container.isDemo && !container.userDemoMode) DemoSigningService() else container.signingService

    /** The insertion and certificate are still there. The monitor can be ahead of the wallet. */
    fun isCurrent(target: TokenPinTarget): Boolean {
        val (card, certificate) = target
        if (!certificate.isUsbToken || card.generation <= 0 || card.readerId.isBlank()) return false
        val wallet = container.wallet.value
        val der = certificate.der
        if (!container.isDemo && der?.isNotEmpty() != true) return false
        val slot = wallet.cards.firstOrNull { it.readerId == card.readerId && it.generation == card.generation } ?: return false
        if (slot.problem != null || slot.certificates.none { if (der == null) it == certificate else it.pinAccountId == certificate.pinAccountId && der.contentEquals(it.der) })
            return false
        val readers = if (container.isDemo) wallet.readers else container.readerMonitor.readers.value
        return readers.any { it.id == card.readerId && it.generation == card.generation && it.state == ReaderSlot.State.Card }
    }

    fun availability(target: TokenPinTarget): TokenPinChangeAvailability {
        val certificate = target.certificate
        return when {
            certificate.usesSignaturePin -> TokenPinChangeAvailability.SignaturePin
            !isCurrent(target) -> TokenPinChangeAvailability.NotConnected
            !container.nativeTokensEnabled || certificate.isIDPrime == certificate.isEPass2003 -> TokenPinChangeAvailability.Unsupported
            !(if (certificate.isIDPrime) service.safeNetPINChangeCapability() else service.ePassPINChangeCapability()).isAvailable ->
                TokenPinChangeAvailability.Unsupported
            else -> TokenPinChangeAvailability.Available
        }
    }

    fun validate(certificate: CertificateSummary, current: String, new: String, confirmation: String): TokenPinInputIssue? =
        if (certificate.isIDPrime) service.validateSafeNetPINChange(current, new, confirmation)
        else service.validateEPassPINChange(current, new, confirmation)

    /** The public attempt counter, read without a PIN. Null when the token did not say; the core checks again. */
    suspend fun attempts(target: TokenPinTarget): TokenPinRetries? {
        if (availability(target) != TokenPinChangeAvailability.Available || container.busy.value) return null
        val der = target.certificate.der ?: ByteArray(0)
        return try {
            container.whileBusy { withContext(Dispatchers.IO) {
                if (target.certificate.isIDPrime) service.safeNetUserPINStatus(target.card.readerId, der)
                else service.ePassUserPINLimit(target.card.readerId, der)
            } }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            Log.w(TAG, "token PIN status not read: ${error.javaClass.simpleName}")
            null
        }
    }

    /** Stops a running change. False when the PIN may already be on its way: the token then has the last word. */
    fun cancel(): Boolean = running.get()?.compareAndSet(Phase.PREPARING, Phase.CANCELLED) == true

    /** One change. The three arrays are wiped. Not cancellable once started, except through [cancel]. */
    suspend fun change(target: TokenPinTarget, current: CharArray, new: CharArray, confirmation: CharArray): TokenPinChangeEnd {
        val phase = AtomicReference(Phase.PREPARING)
        try {
            // The core's interface takes strings; they live only for this call.
            val typed = Triple(String(current), String(new), String(confirmation))
            validate(target.certificate, typed.first, typed.second, typed.third)?.let {
                return TokenPinChangeEnd.Stopped(TokenPinChangeStop.Input(it))
            }
            if (availability(target) != TokenPinChangeAvailability.Available || !container.tryBeginPinChange())
                return TokenPinChangeEnd.Unavailable
            running.set(phase)
            confirmed.set(null)
            try {
                _step.value = TokenPinChangeStep.CHECKING_CARD
                return withContext(NonCancellable + Dispatchers.IO) { run(target, typed, phase) }
            } finally {
                running.set(null)
                _step.value = null
                container.endPinChange()
            }
        } finally {
            current.fill('\u0000')
            new.fill('\u0000')
            confirmation.fill('\u0000')
        }
    }

    private suspend fun run(target: TokenPinTarget, typed: Triple<String, String, String>, phase: AtomicReference<Phase>): TokenPinChangeEnd {
        val (card, certificate) = target
        // Every certificate of this insertion that uses the same PIN; the token names any others in its answer.
        val accounts = (card.certificates + certificate).filter { it.isUsbToken && it.isIDPrime == certificate.isIDPrime && !it.usesSignaturePin }
            .mapNotNull { it.pinAccountId }.toSet()
        var savedRemoved = false
        val progress = { step: TokenPinChangeStep ->
            if (step == TokenPinChangeStep.CHANGING) {
                // The last moment before the PIN goes out. An exception here ends the core's session unsent.
                if (!phase.compareAndSet(Phase.PREPARING, Phase.REMOVING)) throw CardError.Cancelled()
                _step.value = step
                try {
                    savedRemoved = runBlocking { forget(accounts) }
                } catch (error: Exception) {
                    Log.w(TAG, "saved token PIN not removed: ${error.javaClass.simpleName}")
                    throw SavedPinKept()
                }
                phase.set(Phase.SENT)
            } else if (step != TokenPinChangeStep.DONE) _step.value = step
        }
        val outcome = try {
            if (!isCurrent(target)) return TokenPinChangeEnd.Unavailable
            val der = certificate.der ?: ByteArray(0)
            val insertion = card.generation.toString()
            if (certificate.isIDPrime) service.changeSafeNetUserPIN(typed.first, typed.second, typed.third, card.readerId, der, insertion, true, progress)
            else service.changeEPassUserPIN(typed.first, typed.second, typed.third, card.readerId, der, insertion, true, progress)
        } catch (_: SavedPinKept) {
            return TokenPinChangeEnd.SavedPinNotRemoved
        } catch (stop: TokenPinChangeStop) {
            return TokenPinChangeEnd.Stopped(stop)
        } catch (error: Exception) {
            // After the PIN may have been sent, an unexplained failure is an unknown outcome, never "nothing happened".
            if (phase.get() == Phase.SENT) TokenPinChangeOutcome(TokenPinChangeResult(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN), accounts)
            else if (phase.get() == Phase.CANCELLED) return TokenPinChangeEnd.Cancelled
            else {
                Log.w(TAG, "token PIN change failed: ${error.javaClass.simpleName}")
                return TokenPinChangeEnd.Failed(error)
            }
        }
        if (outcome.result.vaultImpact == TokenPinVaultImpact.INVALIDATE_AFFECTED) {
            val more = outcome.affectedAccounts - accounts
            if (more.isNotEmpty()) savedRemoved = runCatching { forget(more) }.getOrDefault(false) || savedRemoved
        }
        if (outcome.result.kind in TokenPinChangeEnd.CONFIRMED) confirmed.set(certificate.pinAccountId ?: DEMO_ACCOUNT)
        return TokenPinChangeEnd.Finished(outcome.result, savedRemoved)
    }

    /** Deletes saved PINs and every PIN still waiting to be saved for [accounts]. True when one had been saved. */
    private suspend fun forget(accounts: Set<String>): Boolean {
        if (container.isDemo) return false
        val saved = container.pinVault.accounts.first().any { it in accounts }
        removeSaved(accounts)
        container.consentBroker.discardRemembered()
        if (container.pendingPinSave.value?.certificate?.pinAccountId in accounts) container.discardPendingPinSave()
        return saved
    }

    /** Only right after a confirmed change of exactly this account, once, and only when the holder asks. Wipes [pin]. */
    suspend fun saveNew(activity: FragmentActivity, certificate: CertificateSummary, pin: CharArray, title: String): Boolean {
        try {
            val account = certificate.pinAccountId ?: DEMO_ACCOUNT
            if (confirmed.get() != account) return false
            val saved = container.isDemo || container.pinVault.save(activity, certificate, pin, title, certificate.commonName)
            if (saved) confirmed.compareAndSet(account, null)
            return saved
        } finally { pin.fill('\u0000') }
    }

    /** The holder stores a PIN without signing. It is checked for its format only and never sent to the token. */
    suspend fun saveTyped(activity: FragmentActivity, certificate: CertificateSummary, pin: CharArray, title: String,
                          approval: (String) -> Boolean): Boolean {
        try {
            val account = certificate.pinAccountId?.takeIf { TokenPinIdentity.parse(it) != null } ?: return false
            if (container.isDemo) return acceptsFormat(certificate, pin)
            if (!container.nativeTokensEnabled || !approval(account) || !acceptsFormat(certificate, pin)) return false
            return container.pinVault.save(activity, certificate, pin, title, certificate.commonName, approval)
        } finally { pin.fill('\u0000') }
    }

    /**
     * Writes over the PIN saved for exactly this certificate and role. The old value is not read and nothing goes to
     * the token. False when there is none to replace, the approval was withdrawn or the vault refused.
     */
    suspend fun replaceSaved(activity: FragmentActivity, certificate: CertificateSummary, pin: CharArray, title: String,
                             approval: (String) -> Boolean): Boolean {
        try {
            val account = certificate.pinAccountId?.takeIf { TokenPinIdentity.parse(it) != null } ?: return false
            if (container.busy.value || !acceptsFormat(certificate, pin) || !approval(account)) return false
            if (container.isDemo) return container.demoSavedTokens.value.orEmpty().any { it.pinAccountId == account }
            if (account !in container.pinVault.accounts.first()) return false
            return writeSaved(activity, certificate, pin, title, approval)
        } finally { pin.fill('\u0000') }
    }

    companion object {
        private const val TAG = "MoldSign"
        private const val DEMO_ACCOUNT = "demo"

        /** The format a token takes when it signs: 4–16 digits, or printable ASCII for ePass2003. */
        fun acceptsFormat(certificate: CertificateSummary, pin: CharArray): Boolean = pin.size in 4..16 &&
            pin.all { if (certificate.isEPass2003) it.code in 0x20..0x7E else it in '0'..'9' }
    }
}
