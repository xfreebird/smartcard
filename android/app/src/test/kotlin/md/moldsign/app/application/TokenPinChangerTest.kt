package md.moldsign.app.application

import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.fragment.app.FragmentActivity
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.pinStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.core.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

/** Fictional tokens and opaque saved records. Every PIN here is made up and reaches only a fake. */
@RunWith(RobolectricTestRunner::class)
class TokenPinChangerTest {
    private val app = ApplicationProvider.getApplicationContext<android.app.Application>()
    private val signer = FakeSigningService.withSigningCertificate()
    private lateinit var container: AppContainer

    @Before fun prepare() { runBlocking { app.pinStore.edit { it.clear() } } }
    @After fun clear() { runBlocking { app.pinStore.edit { it.clear() } } }

    private fun present(safeNet: Boolean, signature: Boolean = false): TokenPinTarget {
        signer.certificate = signer.certificate.copy(isIDPrime = safeNet, isEPass2003 = !safeNet, usesSignaturePin = signature)
        container = AppContainer(app, signingFactory = { signer }, readerFactory = { _, _ -> FakeReaderGateway() })
        container.nativeTokensEnabled = true
        container.start()
        awaitMain { container.wallet.value.selectedCard?.certificate?.pinAccountId == signer.certificate.pinAccountId }
        val card = container.wallet.value.selectedCard!!
        return TokenPinTarget(card, card.certificate!!)
    }

    private fun save(certificate: CertificateSummary) = runBlocking {
        app.pinStore.edit { it[stringPreferencesKey("pin_v2_${certificate.pinAccountId}")] = "opaque fixture ciphertext" }
    }
    private fun saved() = runBlocking { container.pinVault.accounts.first() }

    private fun change(target: TokenPinTarget, changer: TokenPinChanger = container.tokenPins, current: String = "12345678",
                       new: String = "87654321", repeated: String = new): TokenPinChangeEnd {
        val typed = listOf(current, new, repeated).map { it.toCharArray() }
        return runBlocking { changer.change(target, typed[0], typed[1], typed[2]) }.also {
            assertTrue("Typed PINs are wiped", typed.all { chars -> chars.all { c -> c == '\u0000' } })
        }
    }

    @Test fun everyAnswerIsReportedOnceAndTheSavedPinIsGoneBeforeThePinIsSent() {
        val answers = mapOf(TokenPinChangeResultKind.CHANGED to true, TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE to true,
            TokenPinChangeResultKind.WRONG_CURRENT to false, TokenPinChangeResultKind.BLOCKED to true,
            TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN to true)
        for (safeNet in listOf(true, false)) for ((kind, final) in answers) {
            val target = present(safeNet)
            save(target.certificate)
            signer.tokenPinChanges.clear()
            var savedAtDispatch: Set<String>? = null
            signer.onTokenPinSent = { savedAtDispatch = saved() }
            signer.tokenPinAnswer = { TokenPinChangeResult(kind, if (kind == TokenPinChangeResultKind.WRONG_CURRENT) 4 else null) }
            val end = change(target) as TokenPinChangeEnd.Finished
            assertEquals(kind, end.result.kind)
            assertEquals("$kind", final, end.isFinal)
            assertTrue(end.savedRemoved)
            assertEquals("$kind: removed before dispatch", emptySet<String>(), savedAtDispatch)
            assertEquals(listOf("${if (safeNet) "safenet" else "epass"}:usb-1:${target.card.generation}"), signer.tokenPinChanges)
            assertNull(container.tokenPins.step.value)
            assertFalse(container.busy.value)
        }
    }

    @Test fun aLostAnswerIsAnUnknownOutcomeAndNeverSentAgain() {
        val target = present(safeNet = true)
        save(target.certificate)
        signer.tokenPinAnswer = { throw CardError.NoReader() }
        val end = change(target) as TokenPinChangeEnd.Finished
        assertEquals(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN, end.result.kind)
        assertTrue(end.isFinal)
        assertEquals(1, signer.tokenPinChanges.size)
        assertTrue(saved().isEmpty())
    }

    @Test fun nothingIsSentWhenTheSavedPinCannotBeRemoved() {
        val target = present(safeNet = true)
        save(target.certificate)
        val changer = TokenPinChanger(container, removeSaved = { throw java.io.IOException("storage") })
        assertSame(TokenPinChangeEnd.SavedPinNotRemoved, change(target, changer))
        assertTrue(signer.tokenPinChanges.isEmpty())
        assertTrue(target.certificate.pinAccountId in saved())
    }

    @Test fun stopsBeforeThePinKeepTheSavedOne() {
        val target = present(safeNet = true)
        save(target.certificate)
        signer.tokenPinStop = TokenPinChangeStop.RetryBudgetUnsafe(1)
        assertTrue((change(target) as TokenPinChangeEnd.Stopped).reason is TokenPinChangeStop.RetryBudgetUnsafe)
        signer.tokenPinStop = CardError.NoReader()
        assertTrue(change(target) is TokenPinChangeEnd.Failed)
        signer.tokenPinStop = null
        // Input that does not fit, and an insertion that is over.
        assertTrue(change(target, new = "1234567") is TokenPinChangeEnd.Stopped)
        assertTrue(change(target, repeated = "87654322") is TokenPinChangeEnd.Stopped)
        assertTrue(change(target, new = "12345678") is TokenPinChangeEnd.Stopped)
        assertSame(TokenPinChangeEnd.Unavailable, change(target.copy(card = target.card.copy(generation = target.card.generation + 1))))
        assertTrue(signer.tokenPinChanges.isEmpty())
        assertTrue(target.certificate.pinAccountId in saved())
    }

    @Test fun theSignatureRoleAndSwitchedOffSupportCannotChangeThePin() {
        val signature = present(safeNet = true, signature = true)
        assertEquals(TokenPinChangeAvailability.SignaturePin, container.tokenPins.availability(signature))
        assertSame(TokenPinChangeEnd.Unavailable, change(signature))
        val user = present(safeNet = true)
        assertEquals(TokenPinChangeAvailability.Available, container.tokenPins.availability(user))
        container.nativeTokensEnabled = false
        assertNotEquals(TokenPinChangeAvailability.Available, container.tokenPins.availability(user))
        assertSame(TokenPinChangeEnd.Unavailable, change(user))
        assertTrue(signer.tokenPinChanges.isEmpty())
    }

    @Test fun theNewPinCanBeSavedOnlyAfterAConfirmedChangeOfThatToken() {
        val activity = Robolectric.buildActivity(FragmentActivity::class.java).get()
        val target = present(safeNet = false)
        fun saveNew(certificate: CertificateSummary): Pair<Boolean, Boolean> {
            val pin = "87654321".toCharArray()
            // Past the gate the vault asks for biometrics, which this environment cannot give: it then throws.
            val reachedVault = runCatching { runBlocking { container.tokenPins.saveNew(activity, certificate, pin, "Save") } }.isFailure
            return reachedVault to pin.all { it == '\u0000' }
        }
        assertEquals("before any change", false to true, saveNew(target.certificate))
        for (kind in listOf(TokenPinChangeResultKind.WRONG_CURRENT, TokenPinChangeResultKind.BLOCKED, TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN)) {
            signer.tokenPinAnswer = { TokenPinChangeResult(kind) }
            change(target)
            assertEquals("$kind", false to true, saveNew(target.certificate))
        }
        signer.tokenPinAnswer = { TokenPinChangeResult(TokenPinChangeResultKind.CHANGED) }
        assertTrue(change(target).changed)
        assertTrue("Never saved by itself", saved().isEmpty())
        assertEquals("another token", false to true, saveNew(target.certificate.copy(isEPass2003 = false, isIDPrime = true)))
        assertEquals("the changed token", true to true, saveNew(target.certificate))
    }

    @Test fun replacingASavedPinWritesOnlyOverTheSameAccountAndNeverAsksTheToken() {
        val activity = Robolectric.buildActivity(FragmentActivity::class.java).get()
        val target = present(safeNet = true)
        val written = mutableListOf<Pair<String?, String>>()
        var answer = true
        val changer = TokenPinChanger(container, writeSaved = { _, certificate, pin, _, _ ->
            written += certificate.pinAccountId to String(pin)
            answer
        })
        fun replace(certificate: CertificateSummary = target.certificate, pin: String = "87654321", approved: Boolean = true): Boolean {
            val typed = pin.toCharArray()
            return runBlocking { changer.replaceSaved(activity, certificate, typed, "Save") { approved } }.also {
                assertTrue("The typed PIN is wiped", typed.all { it == '\u0000' })
            }
        }
        assertFalse("nothing is saved", replace())
        save(target.certificate)
        assertFalse("another role", replace(target.certificate.copy(usesSignaturePin = true)))
        assertFalse("another family", replace(target.certificate.copy(isIDPrime = false, isEPass2003 = true)))
        assertFalse("an ID card", replace(target.certificate.copy(isIDPrime = false)))
        assertFalse("approval withdrawn", replace(approved = false))
        assertFalse("too short", replace(pin = "1"))
        container.beginBusy()
        try { assertFalse("busy", replace()) } finally { container.endBusy() }
        assertTrue(written.isEmpty())
        container.nativeTokensEnabled = false
        assertTrue("works without the token", replace())
        assertEquals(listOf(target.certificate.pinAccountId to "87654321"), written)
        answer = false
        assertFalse("a failed write is reported", replace())
        assertTrue(signer.tokenPinChanges.isEmpty() && signer.signed.isEmpty())
    }
}
