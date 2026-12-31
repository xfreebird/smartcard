package md.moldsign.app.application

import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import md.moldsign.app.infrastructure.demo.DemoFixtures
import md.moldsign.core.ConsentRequest
import md.moldsign.core.ConsentResult
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.PinSaveRevocations
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class ConsentBrokerTest {
    private val request = ConsentRequest(null, listOf("fixture.pdf"), "PAdES-T", DemoFixtures.certificates.first().copy(der = md.moldsign.core.ChainCerts.chain.first()))

    @Test fun nativeTokenPinCanBeRememberedOnlyForItsExactCredentialAfterSuccess() {
        val broker = ConsentBroker()
        val executor = Executors.newSingleThreadExecutor()
        val tokens = listOf(request.certificate.copy(isEPass2003 = true),
            request.certificate.copy(isIDPrime = true), request.certificate.copy(isIDPrime = true, usesSignaturePin = true))
        try {
            for (token in tokens) {
                val result = executor.submit<ConsentResult> { broker.obtain(request.copy(certificate = token)) }
                val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
                assertTrue(prompt.request.isUsbToken)
                val entered = CharArray(6) { '7' }
                prompt.answer(ConsentResult.Pin(entered), rememberPin = true)
                assertSame(entered, (result.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin)
                entered.fill('\u0000')
                val saved = checkNotNull(broker.afterSuccess(token))
                assertEquals(token.pinAccountId, saved.certificate.pinAccountId)
                assertTrue(saved.pin.all { it == '7' })
                saved.pin.fill('\u0000')
                assertNull(broker.afterSuccess(token))
            }
        } finally { broker.cancelPending(); broker.discardRemembered(); executor.shutdownNow() }
    }

    @Test fun deletingWhileThePinDialogIsOpenCannotGiveALateRememberAnswerFreshAuthority() {
        val tokens = listOf(request.certificate.copy(isEPass2003 = true), request.certificate.copy(isIDPrime = true),
            request.certificate.copy(isIDPrime = true, usesSignaturePin = true))
        for (token in tokens) for (deleteAll in listOf(false, true)) {
            val revocations = PinSaveRevocations()
            val broker = ConsentBroker(revocations::authorize)
            val account = requireNotNull(token.pinAccountId)
            val executor = Executors.newSingleThreadExecutor()
            try {
                val older = executor.submit<ConsentResult> { broker.obtain(request.copy(certificate = token)) }
                val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
                if (deleteAll) revocations.revokeAll() else revocations.revoke(account)
                prompt.answer(ConsentResult.Pin(CharArray(6) { '7' }), rememberPin = true)
                (older.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin.fill('\u0000')
                assertNull("An already open PIN dialog cannot restore a deleted credential", broker.afterSuccess(token))

                val fresh = executor.submit<ConsentResult> { broker.obtain(request.copy(certificate = token)) }
                val newPrompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
                assertNotSame(prompt, newPrompt)
                newPrompt.answer(ConsentResult.Pin(CharArray(6) { '8' }), rememberPin = true)
                (fresh.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin.fill('\u0000')
                val saved = checkNotNull(broker.afterSuccess(token))
                assertTrue(saved.approval(account))
                saved.pin.fill('\u0000')
            } finally { broker.cancelPending(); broker.discardRemembered(); executor.shutdownNow() }
        }
    }

    @Test fun deletedSavedPinsCannotBeDeliveredByOlderLocalBrowserOrComputerDialogs() {
        val tokens = listOf(request.certificate.copy(isEPass2003 = true), request.certificate.copy(isIDPrime = true),
            request.certificate.copy(isIDPrime = true, usesSignaturePin = true))
        for (token in tokens) for (requester in listOf(null, "https://mpass.gov.md", "Synthetic computer"))
            for (deleteAll in listOf(false, true)) {
                val revocations = PinSaveRevocations()
                val broker = ConsentBroker(revocations::authorize)
                val account = requireNotNull(token.pinAccountId)
                val executor = Executors.newSingleThreadExecutor()
                try {
                    val older = executor.submit<ConsentResult> { broker.obtain(request.copy(requester = requester, certificate = token)) }
                    val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
                    assertTrue(prompt.permitsSavedPin(account))
                    if (deleteAll) revocations.revokeAll() else revocations.revoke(account)
                    assertFalse(prompt.permitsSavedPin(account))
                    val lateBiometricPin = CharArray(6) { '7' }
                    assertFalse(prompt.answerSaved(lateBiometricPin))
                    assertTrue(lateBiometricPin.all { it == '\u0000' })
                    assertFalse("A rejected saved PIN cannot answer the pending card operation", older.isDone)
                    prompt.answer(ConsentResult.Cancelled)
                    assertSame(ConsentResult.Cancelled, older.get(2, TimeUnit.SECONDS))

                    val fresh = executor.submit<ConsentResult> { broker.obtain(request.copy(requester = requester, certificate = token)) }
                    val newPrompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
                    assertTrue(newPrompt.permitsSavedPin(account))
                    val newPin = CharArray(6) { '8' }
                    assertTrue(newPrompt.answerSaved(newPin))
                    assertSame(newPin, (fresh.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin)
                    newPin.fill('\u0000')
                    assertNull(broker.afterSuccess(token))
                } finally { broker.cancelPending(); broker.discardRemembered(); executor.shutdownNow() }
            }
    }

    @Test fun forgettingDuringSigningOrBeforeBiometricsRevokesTheRememberApproval() {
        for (deleteAll in listOf(false, true)) for (beforeSuccess in listOf(false, true)) {
            val revocations = PinSaveRevocations()
            val broker = ConsentBroker(revocations::authorize)
            val token = request.certificate.copy(isIDPrime = true, usesSignaturePin = true)
            val account = requireNotNull(token.pinAccountId)
            val executor = Executors.newSingleThreadExecutor()
            try {
                val result = executor.submit<ConsentResult> { broker.obtain(request.copy(certificate = token)) }
                val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
                prompt.answer(ConsentResult.Pin(CharArray(6) { '7' }), rememberPin = true)
                (result.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin.fill('\u0000')
                val pending = if (beforeSuccess) null else checkNotNull(broker.afterSuccess(token))
                if (deleteAll) revocations.revokeAll() else revocations.revoke(account)
                if (beforeSuccess) assertNull(broker.afterSuccess(token))
                else {
                    assertFalse(checkNotNull(pending).approval(account))
                    pending.pin.fill('\u0000')
                }
                assertNull(broker.afterSuccess(token))
            } finally { broker.cancelPending(); broker.discardRemembered(); executor.shutdownNow() }
        }
    }

    @Test fun sameCertificateCannotMoveRememberedPinBetweenFamiliesOrPinRoles() {
        val token = request.certificate.copy(isIDPrime = true)
        val changed = listOf(request.certificate, token.copy(usesSignaturePin = true),
            token.copy(isIDPrime = false, isEPass2003 = true), token.copy(der = byteArrayOf(1, 2, 3)))
        for (replacement in changed) {
            val broker = ConsentBroker()
            val executor = Executors.newSingleThreadExecutor()
            try {
                val result = executor.submit<ConsentResult> { broker.obtain(request.copy(certificate = token)) }
                val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
                prompt.answer(ConsentResult.Pin(CharArray(6) { '7' }), rememberPin = true)
                (result.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin.fill('\u0000')
                assertNull(broker.afterSuccess(replacement))
                assertNull(broker.afterSuccess(token))
            } finally { broker.cancelPending(); broker.discardRemembered(); executor.shutdownNow() }
        }
    }

    @Test fun unknownNfcPinIsSavedOnlyAfterAnIdentifiedSuccess() {
        val broker = ConsentBroker()
        val executor = Executors.newSingleThreadExecutor()
        try {
            val result = executor.submit<ConsentResult> { broker.obtainPin(PinRequest(null, request.documentNames, request.format, null)) }
            val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
            assertNull(prompt.request.certificate)
            val entered = "123456".toCharArray()
            prompt.answer(ConsentResult.Pin(entered), rememberPin = true)
            (result.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin.fill('\u0000')
            val saved = checkNotNull(broker.afterSuccess(request.certificate))
            assertEquals(request.certificate.sha1Hex, saved.certificate.sha1Hex)
            assertArrayEquals("123456".toCharArray(), saved.pin)
            saved.pin.fill('\u0000')
            assertNull(broker.afterSuccess(request.certificate))
        } finally { broker.cancelPending(); broker.discardRemembered(); executor.shutdownNow() }
    }

    @Test fun rememberedPinCannotBeSavedForAnotherCard() {
        val broker = ConsentBroker()
        val executor = Executors.newSingleThreadExecutor()
        try {
            val result = executor.submit<ConsentResult> { broker.obtain(request) }
            val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
            prompt.answer(ConsentResult.Pin("123456".toCharArray()), rememberPin = true)
            (result.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin.fill('\u0000')
            assertNull(broker.afterSuccess(request.certificate.copy(sha1Hex = "different")))
            assertNull(broker.afterSuccess(request.certificate))
        } finally { broker.cancelPending(); broker.discardRemembered(); executor.shutdownNow() }
    }

    @Test fun overlappingRequestCannotReplaceFirstAndCancellationReleasesWorker() {
        val broker = ConsentBroker()
        val executor = Executors.newSingleThreadExecutor()
        try {
            val first = executor.submit<ConsentResult> { broker.obtain(request) }
            val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
            assertSame(ConsentResult.Cancelled, broker.obtain(request))
            assertSame(prompt, broker.pending.value)
            broker.cancelPending()
            assertSame(ConsentResult.Cancelled, first.get(2, TimeUnit.SECONDS))
            assertNull(broker.pending.value)
            val late = CharArray(4) { '7' }
            prompt.answer(ConsentResult.Pin(late))
            assertTrue(late.all { it == '\u0000' })
        } finally { broker.cancelPending(); executor.shutdownNow() }
    }

    @Test fun consumedPinSurvivesWhileDuplicateAnswerIsCleared() {
        val broker = ConsentBroker()
        val executor = Executors.newSingleThreadExecutor()
        try {
            val result = executor.submit<ConsentResult> { broker.obtain(request) }
            val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
            val accepted = CharArray(4) { '7' }
            prompt.answer(ConsentResult.Pin(accepted))
            assertSame(accepted, (result.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin)
            val duplicate = CharArray(4) { '8' }
            prompt.answer(ConsentResult.Pin(duplicate))
            prompt.answer(ConsentResult.Pin(accepted)) // Repeated UI callback must not erase the consumed array.
            assertTrue(duplicate.all { it == '\u0000' })
            assertTrue(accepted.all { it == '7' })
            accepted.fill('\u0000')
        } finally { broker.cancelPending(); executor.shutdownNow() }
    }

    @Test fun duplicateSavedPinCallbacksDoNotEraseTheArrayAlreadyDeliveredToTheCardOperation() {
        val broker = ConsentBroker()
        val executor = Executors.newSingleThreadExecutor()
        try {
            val token = request.certificate.copy(isIDPrime = true, usesSignaturePin = true)
            val result = executor.submit<ConsentResult> { broker.obtain(request.copy(certificate = token)) }
            val prompt = runBlocking { withTimeout(2_000) { broker.pending.filterNotNull().first() } }
            val accepted = CharArray(6) { '7' }
            assertTrue(prompt.answerSaved(accepted))
            assertSame(accepted, (result.get(2, TimeUnit.SECONDS) as ConsentResult.Pin).pin)
            val duplicate = CharArray(6) { '8' }
            assertFalse(prompt.answerSaved(duplicate))
            assertFalse(prompt.answerSaved(accepted))
            assertTrue(duplicate.all { it == '\u0000' })
            assertTrue(accepted.all { it == '7' })
            accepted.fill('\u0000')
        } finally { broker.cancelPending(); executor.shutdownNow() }
    }

    @Test fun unansweredPromptTimesOutAndDoesNotBlockNextRequest() {
        val broker = ConsentBroker()
        assertSame(ConsentResult.Cancelled, broker.obtain(request, timeoutMs = 1))
        assertNull(broker.pending.value)
        assertSame(ConsentResult.Cancelled, broker.obtain(request, timeoutMs = 1))
    }
}
