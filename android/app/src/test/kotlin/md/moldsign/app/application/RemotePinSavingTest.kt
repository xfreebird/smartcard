package md.moldsign.app.application

import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import md.moldsign.app.pin.PinSaveRevocations
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.infrastructure.demo.DemoFixtures
import md.moldsign.core.*
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** In-memory requests only; publication is a candidate for the existing protected vault, never a vault write. */
class RemotePinSavingTest {
    private val eid = DemoFixtures.certificates.first().copy(der = ChainCerts.chain.first())
    private val identities = listOf(eid, eid.copy(isEPass2003 = true), eid.copy(isIDPrime = true),
        eid.copy(isIDPrime = true, usesSignaturePin = true))
    private fun request(certificate: CertificateSummary, requester: String = "https://mpass.gov.md") =
        PinRequest(requester, listOf("fictional-document.xml"), "XAdES-T", certificate)

    private fun answer(broker: ConsentBroker, action: () -> Unit) {
        val executor = Executors.newSingleThreadExecutor()
        try {
            val work = executor.submit { action() }
            val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
            assertTrue(prompt.rememberAvailable)
            prompt.answer(ConsentResult.Pin(CharArray(6) { '7' }), rememberPin = true)
            work.get(2, TimeUnit.SECONDS)
        } finally { broker.cancelPending(); executor.shutdownNow() }
    }

    @Test fun namedBrowserAndComputerScopesOfferSavingForEverySupportedIdentity() {
        for (identity in identities) for (name in listOf("https://mpass.gov.md", "Synthetic computer · https://example.test")) {
            val broker = ConsentBroker()
            val req = request(identity, name)
            val operation = broker.beginPinSaving(req)
            answer(broker) { broker.withPinSaving(operation) {
                (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000')
            } }
            val candidate = checkNotNull(operation.afterSuccess(identity))
            operation.close() // A normally finished request may complete its protected save afterwards.
            assertTrue(candidate.approval(requireNotNull(identity.pinAccountId)))
            assertTrue(candidate.pin.all { it == '7' })
            assertNull(broker.afterSuccess(identity)) // Never leaks into the local signing candidate.
            assertNull(operation.afterSuccess(identity))
            assertTrue(candidate.approval(requireNotNull(identity.pinAccountId)))
            candidate.pin.fill('\u0000')
        }
    }

    @Test fun deletionBeforeEntryDuringSigningOrBeforeProtectionRevokesTheOriginalScope() {
        for (identity in identities) for (all in listOf(false, true)) for (stage in 0..2) {
            val revocations = PinSaveRevocations()
            val broker = ConsentBroker(revocations::authorize)
            val req = request(identity)
            val account = requireNotNull(identity.pinAccountId)
            val operation = broker.beginPinSaving(req)
            fun revoke() { if (all) revocations.revokeAll() else revocations.revoke(account) }
            if (stage == 0) {
                revoke()
                assertSame(ConsentResult.Cancelled, broker.withPinSaving(operation) { broker.obtainPin(req, 1) })
            } else answer(broker) { broker.withPinSaving(operation) { (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000') } }
            if (stage == 1) revoke()
            val candidate = operation.afterSuccess(identity)
            if (stage < 2) assertNull(candidate) else {
                assertNotNull(candidate); revoke()
                assertFalse(candidate!!.approval(account)); candidate.pin.fill('\u0000')
            }
            operation.close()
            val fresh = broker.beginPinSaving(req)
            answer(broker) { broker.withPinSaving(fresh) { (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000') } }
            val saved = checkNotNull(fresh.afterSuccess(identity))
            assertTrue(saved.approval(account)); saved.pin.fill('\u0000'); fresh.close()
        }
    }

    @Test fun exactRequestRoleAndResultCannotBeReplacedByALateOperation() {
        val broker = ConsentBroker()
        val user = eid.copy(isIDPrime = true)
        val req = request(user)
        val old = broker.beginPinSaving(req)
        val otherRequests = listOf(req.copy(requester = "https://other.test"), req.copy(documentNames = listOf("other.xml")),
            req.copy(format = "PAdES-T"), req.copy(certificate = user.copy(usesSignaturePin = true)),
            req.copy(certificate = user.copy(isIDPrime = false, isEPass2003 = true)))
        for (other in otherRequests) assertSame(ConsentResult.Cancelled, broker.withPinSaving(old) { broker.obtainPin(other, 1) })
        answer(broker) { broker.withPinSaving(old) { (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000') } }
        old.cancel()
        val fresh = broker.beginPinSaving(req)
        answer(broker) { broker.withPinSaving(fresh) { (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000') } }
        assertNull(old.afterSuccess(user))
        assertNull(fresh.afterSuccess(user.copy(usesSignaturePin = true)))
        assertNull(fresh.afterSuccess(user))
    }

    @Test fun browserPublishesOnlyMatchingSuccessfulCurrentResults() {
        for (identity in identities) for (scenario in listOf("success", "wrong", "unknown", "cancel", "late", "role", "format")) {
            val broker = ConsentBroker()
            val current = AtomicBoolean(true)
            val published = mutableListOf<PinToSave>()
            val req = request(identity)
            val host = BrowserPinSaving(broker, published::add, current::get)
            answer(broker) { runCatching {
                host.sign(ConsentRequest(req.requester, req.documentNames, req.format, identity)) {
                    (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000')
                    when (scenario) {
                        "wrong" -> throw CardError.WrongPin(2)
                        "unknown" -> throw CardError.TokenPinOutcomeUnknown()
                        "cancel" -> throw CardError.Cancelled()
                        "late" -> current.set(false)
                    }
                    SignResult(byteArrayOf(1), if (scenario == "role") identity.copy(usesSignaturePin = !identity.usesSignaturePin) else identity,
                        if (scenario == "format") "PAdES-T" else req.format)
                }
            } }
            assertEquals(scenario, if (scenario == "success") 1 else 0, published.size)
            published.forEach { candidate ->
                assertTrue(candidate.approval(requireNotNull(identity.pinAccountId)))
                current.set(false)
                assertFalse(candidate.approval(requireNotNull(identity.pinAccountId)))
                candidate.pin.fill('\u0000')
            }
            host.close()
        }
    }

    @Test fun stoppingBrowserBeforeProtectedStorageInvalidatesAndErasesItsPublishedPin() {
        val broker = ConsentBroker()
        val req = request(eid.copy(isEPass2003 = true))
        val selected = requireNotNull(req.certificate)
        val published = mutableListOf<PinToSave>()
        val host = BrowserPinSaving(broker, published::add) { true }
        answer(broker) { host.sign(ConsentRequest(req.requester, req.documentNames, req.format, selected)) {
            (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000')
            SignResult(byteArrayOf(1), selected, req.format)
        } }
        val candidate = published.single()
        assertTrue(candidate.approval(requireNotNull(req.certificate?.pinAccountId)))
        host.close()
        assertFalse(candidate.approval(requireNotNull(req.certificate?.pinAccountId)))
        assertTrue(candidate.pin.all { it == '\u0000' })
    }

    /** The thread of a finished login goes back to its pool; an interrupt there must not undo the holder's choice. */
    @Test fun anInterruptAfterASafeNetMPassLoginKeepsTheSaveUnderTheTokenAccount() {
        val token = eid.copy(isIDPrime = true)
        val broker = ConsentBroker()
        val req = request(token)
        val published = mutableListOf<PinToSave>()
        val host = BrowserPinSaving(broker, published::add) { true }
        answer(broker) {
            host.sign(ConsentRequest(req.requester, req.documentNames, req.format, token)) {
                (broker.obtainPin(req) as ConsentResult.Pin).pin.fill('\u0000')
                SignResult(byteArrayOf(1), token, req.format)
            }
            Thread.currentThread().interrupt()
        }
        val candidate = published.single()
        assertEquals(token.pinAccountId, candidate.certificate.pinAccountId)
        assertNotEquals("Never the account of an ID card", eid.pinAccountId, candidate.certificate.pinAccountId)
        assertTrue(candidate.approval(requireNotNull(token.pinAccountId)))
        assertFalse(candidate.approval(requireNotNull(token.copy(usesSignaturePin = true).pinAccountId)))
        candidate.pin.fill('\u0000')
        host.close()
    }
}
