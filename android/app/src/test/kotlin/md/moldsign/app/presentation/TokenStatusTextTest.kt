package md.moldsign.app.presentation

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.R
import md.moldsign.app.application.AppStatus
import md.moldsign.app.infrastructure.demo.DemoFixtures
import md.moldsign.core.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Public fake device metadata only; a USB token never acquires a card label. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class TokenStatusTextTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val eid = DemoFixtures.certificates.first()
    private val token = eid.copy(isIDPrime = true, organization = "Fictional long organization")

    @Test fun readyTokenAndItsNotificationUseTokenWordingWithTheFullHolder() {
        val wallet = WalletState(cards = listOf(WalletCard("usb", "SafeNet eToken", 1, token)))
        assertEquals(app.appString(R.string.token_light_ready, token.signingHolder), statusLabel(app, AppStatus(StatusLight.Ready, wallet, false)))
        assertEquals(app.appString(R.string.token_tray_connected, token.signingHolder), trayText(app, wallet))
    }

    @Test fun unreadAndMultiCredentialTokenNotificationsNeverSayCardConnected() {
        val slot = ReaderSlot("usb", "Fictional USB token", ReaderSlot.State.Card, 1, dedicatedToken = true)
        val reading = WalletState(readers = listOf(slot), cards = listOf(WalletCard("usb", slot.name, 1)))
        assertEquals(app.appString(R.string.token_reading), statusLabel(app, AppStatus(StatusLight.Reader, reading, false)))
        assertEquals(app.appString(R.string.token_tray_connected, slot.name), trayText(app, reading))
        val choose = reading.copy(cards = listOf(WalletCard("usb", slot.name, 1, choices = listOf(token, token.copy(usesSignaturePin = true)))))
        assertEquals(app.appString(R.string.token_tray_connected, slot.name), trayText(app, choose))
        assertEquals(app.appString(R.string.token_choose_certificate), statusLabel(app, AppStatus(StatusLight.Reader, choose, false)))
    }

    @Test fun genuineEidKeepsItsCardLabelsAndMixedDevicesAreNotCountedAsCards() {
        val card = WalletCard("eid", "Fictional reader", 1, eid)
        val wallet = WalletState(cards = listOf(card))
        assertEquals(app.appString(R.string.tray_connected, eid.commonName), trayText(app, wallet))
        assertEquals(app.appString(R.string.light_ready, eid.commonName), statusLabel(app, AppStatus(StatusLight.Ready, wallet, false)))
        val mixed = wallet.copy(cards = listOf(card, WalletCard("usb", "SafeNet eToken", 1, token)))
        assertEquals(app.appString(R.string.light_ready, eid.commonName), statusLabel(app, AppStatus(StatusLight.Ready, mixed, false)))
    }
}
