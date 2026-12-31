package md.moldsign.app.application

import md.moldsign.core.CardError
import md.moldsign.core.ConsentRequest
import md.moldsign.core.SignResult
import java.util.Collections
import java.util.WeakHashMap
import java.util.concurrent.atomic.AtomicBoolean

/** Wrap the existing bound browser consent path; no alternate provider or PIN retry is introduced. */
class BrowserPinSaving(private val broker: ConsentBroker, private val publish: (PinToSave) -> Unit,
                       private val stillCurrent: () -> Boolean) : AutoCloseable {
    private val stopped = AtomicBoolean(false)
    private val scopes = Collections.synchronizedMap(WeakHashMap<PinSaveOperation, Boolean>())
    fun sign(request: ConsentRequest, operation: () -> SignResult): SignResult {
        val worker = Thread.currentThread()
        val signing = AtomicBoolean(true)
        val scope = broker.beginPinSaving(PinRequest(request.requester, request.documentNames, request.format, request.certificate)) {
            // The request's thread counts only until the login is signed. It goes back to a pool afterwards, and an
            // interrupt it receives there must not take back the save the holder asked for.
            !stopped.get() && !(signing.get() && worker.isInterrupted) && stillCurrent()
        }
        scopes[scope] = true
        try {
            val result = broker.withPinSaving(scope, operation)
            if (stopped.get() || worker.isInterrupted || !stillCurrent()) throw CardError.Cancelled()
            request.certificate.requireSameCard(result.certificate)
            if (result.format != request.format) throw CardError.Cancelled()
            signing.set(false)
            scope.afterSuccess(result.certificate)?.let(publish)
            return result
        } catch (error: Throwable) { scope.cancel(); throw error }
        finally { scope.close() }
    }

    override fun close() {
        stopped.set(true)
        synchronized(scopes) { scopes.keys.toList().forEach(PinSaveOperation::cancel); scopes.clear() }
    }
}
