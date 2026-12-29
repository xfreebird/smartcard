package md.moldsign.app.application

import md.moldsign.app.pin.pinAccountId
import md.moldsign.core.CertificateSummary

/** One request's opt-in, never a reusable browser/phone PIN or approval session. */
class PinSaveOperation internal constructor(request: PinRequest, private val authority: (String) -> Boolean,
                                          private val stillCurrent: () -> Boolean) : AutoCloseable {
    private val expected = request.copy(documentNames = request.documentNames.toList(),
        certificate = request.certificate?.let { it.copy(der = it.der?.copyOf()) })
    private var pin: CharArray? = null
    private var handedOff: CharArray? = null
    private enum class State { ACTIVE, SUCCEEDED, CANCELLED }
    private var state = State.ACTIVE

    private fun current(account: String): Boolean = runCatching {
        authority(account) && stillCurrent()
    }.getOrDefault(false)

    private fun same(certificate: CertificateSummary?): Boolean {
        val selected = expected.certificate ?: return false
        if (certificate == null || selected.pinAccountId == null || selected.pinAccountId != certificate.pinAccountId) return false
        return runCatching { selected.requireSameCard(certificate); true }.getOrDefault(false)
    }

    @Synchronized internal fun matches(request: PinRequest): Boolean =
        expected.requester == request.requester && expected.documentNames == request.documentNames &&
            expected.format == request.format && same(request.certificate)

    @Synchronized internal fun mayRemember(request: PinRequest): Boolean = state == State.ACTIVE && matches(request) &&
        expected.certificate?.pinAccountId?.let(::current) == true

    @Synchronized internal fun permits(account: String): Boolean = state == State.ACTIVE &&
        expected.certificate?.pinAccountId == account && current(account)

    @Synchronized internal fun remember(request: PinRequest, entered: CharArray) {
        pin?.fill('\u0000'); pin = null
        if (mayRemember(request)) pin = entered.copyOf()
    }

    /** Called only after the bound signing result succeeds; a mismatch consumes the candidate. */
    @Synchronized fun afterSuccess(certificate: CertificateSummary): PinToSave? {
        if (state != State.ACTIVE) return null
        val account = certificate.pinAccountId
        if (account == null || !same(certificate) || !current(account)) { cancel(); return null }
        val entered = pin ?: return null
        pin = null
        handedOff = entered
        state = State.SUCCEEDED
        val frozen = certificate.copy(der = certificate.der?.copyOf())
        return PinToSave(frozen, entered) { requested -> synchronized(this) {
            state == State.SUCCEEDED && requested == account && current(requested)
        } }
    }

    @Synchronized fun cancel() { state = State.CANCELLED; pin?.fill('\u0000'); handedOff?.fill('\u0000'); pin = null; handedOff = null }
    @Synchronized override fun close() { if (state == State.ACTIVE) cancel() }
}
