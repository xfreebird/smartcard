package md.moldsign.app.pin

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class SavedTokenIdentitiesTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val certificate = md.moldsign.core.CertificateSummary.parse(md.moldsign.core.ChainCerts.chain.first())

    @Before fun clear() {
        app.getSharedPreferences("saved_token_identities", 0).edit().clear().commit()
        app.getSharedPreferences("saved_card_identities", 0).edit().clear().commit()
    }

    @Test fun disconnectedTokensRetainTheirExactFamilyAndRoleWithoutJoiningNfcCards() {
        val store = SavedTokenIdentities(app)
        val identities = listOf(certificate.copy(isEPass2003 = true), certificate.copy(isIDPrime = true),
            certificate.copy(isIDPrime = true, usesSignaturePin = true))
        identities.forEach(store::save)
        assertEquals(identities.map { it.pinAccountId }.toSet(), SavedTokenIdentities(app).cards.value.map { it.pinAccountId }.toSet())
        assertTrue(SavedCardIdentities(app).cards.value.isEmpty())
        assertEquals(3, store.cards.value.size)
        for (card in store.cards.value) assertArrayEquals(certificate.der, card.der)
    }

    @Test fun deletionRemovesOnlyItsOwnCredentialAndBadBindingsAreIgnored() = runBlocking {
        val first = certificate.copy(isIDPrime = true)
        val second = first.copy(usesSignaturePin = true)
        val store = SavedTokenIdentities(app)
        store.save(first)
        store.save(second)
        val prefs = app.getSharedPreferences("saved_token_identities", 0)
        prefs.edit().putString("moved", prefs.getString(first.pinAccountId, null)).putString("broken", "{").commit()
        assertEquals(2, SavedTokenIdentities(app).cards.value.size)
        val vault = PinVault(app)
        vault.delete(requireNotNull(first.pinAccountId))
        assertEquals(listOf(second.pinAccountId), vault.tokens.value.map { it.pinAccountId })
        assertEquals(listOf(second.pinAccountId), SavedTokenIdentities(app).cards.value.map { it.pinAccountId })
    }
}
