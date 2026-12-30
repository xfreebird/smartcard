package md.moldsign.app.ui

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isRoot
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.lifecycle.ViewModelProvider
import kotlinx.coroutines.runBlocking
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.pin.CardUnlockSession
import md.moldsign.app.pin.SavedTokenIdentities
import md.moldsign.app.pin.identityStore
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.pinStore
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.core.CertificateSummary
import md.moldsign.core.IdentityDocument
import md.moldsign.core.ReaderSlot
import md.moldsign.core.SigningService
import md.moldsign.core.TestEidCard
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNfcAdapter
import java.io.ByteArrayOutputStream
import java.io.File

/** The card area of the Sign page with fictional cards and tokens: it keeps its place, its photo and its open forms. */
@Config(qualifiers = "ro-rRO-w411dp-h891dp-xhdpi")
class CardAreaUiTest : AppUiTest() {
    private val card = CertificateSummary.parse(TestEidCard("POPESCU ION").certificate)
    private val other = CertificateSummary.parse(TestEidCard("RUSU ANA").certificate)
    private val token = CertificateSummary.parse(TestEidCard("MUNTEAN ION").certificate).copy(isIDPrime = true)
    private var inserted = listOf(card)
    private val signer = FakeSigningService(card)
    private val service = object : SigningService by signer {
        override fun certificates(reader: String?) = inserted
        override fun certificate(reader: String?) = inserted.first()
    }
    private var slots = FakeReaderGateway(emptyList())
    private var generation = 1L

    @Before @After fun clear() {
        listOf("saved_card_identities", "saved_token_identities").forEach { app.getSharedPreferences(it, Context.MODE_PRIVATE).edit().clear().commit() }
        runBlocking {
            app.identityStore.edit { it.clear() }
            app.pinStore.edit { it.clear() }
        }
        app.getSharedPreferences("settings", 0).edit().remove("app_theme").commit()
    }

    private fun install(vararg saved: CertificateSummary) {
        ShadowNfcAdapter.setNfcHardwareExists(false)
        slots = FakeReaderGateway(emptyList())
        installContainer(AppContainer(app, signingFactory = { service }, readerFactory = { _, _ -> slots }))
        app.container.nativeTokensEnabled = true
        saved.forEach { assertTrue(app.container.savedCardIdentities.save(it)) }
    }

    private fun savePin(certificate: CertificateSummary) = runBlocking {
        app.pinStore.edit { it[stringPreferencesKey("pin_v2_${certificate.pinAccountId}")] = "opaque fixture ciphertext" }
    }

    private fun insert(vararg certificates: CertificateSummary) {
        inserted = certificates.toList()
        slots.readers.value = listOf(ReaderSlot("usb", "Test reader", ReaderSlot.State.Card, ++generation))
        until("${certificates.size} certificates of the inserted device") {
            app.container.wallet.value.selectedCard?.let { it.generation == generation && it.certificates.size == certificates.size } == true
        }
        settle()
    }

    private fun remove(state: ReaderSlot.State? = null) {
        slots.readers.value = listOfNotNull(state?.let { ReaderSlot("usb", "Test reader", it, ++generation) })
        until("no card in the wallet") { app.container.wallet.value.selectedCard?.certificate == null }
        settle()
    }

    private fun model(scenario: androidx.test.core.app.ActivityScenario<md.moldsign.app.MainActivity>): MainViewModel {
        lateinit var vm: MainViewModel
        scenario.onActivity { vm = ViewModelProvider(it)[MainViewModel::class.java] }
        return vm
    }

    @Test fun theOptionsStandOnTheCardOnAPhone() = optionsOnTheFace()
    @Test @Config(qualifiers = "ru-rRU-w320dp-h720dp-xhdpi") fun theOptionsStandOnTheCardOnANarrowPhone() = optionsOnTheFace()
    @Test @Config(qualifiers = "en-rUS-w800dp-h1120dp-mdpi") fun theOptionsStandOnTheCardOnATablet() = optionsOnTheFace()

    private fun optionsOnTheFace() {
        launch("one", "sign").use {
            awaitTag("sign.cardOptions")
            fun box(tag: String) = tag(tag).fetchSemanticsNode().boundsInRoot
            val options = box("sign.cardOptions")
            assertTrue("on the card, not under it", options.bottom <= box("sign.cardDots").top)
            assertFalse("clear of the details button", options.overlaps(box("sign.identity")))
            clickTag("sign.cardOptions")
            awaitTag("sign.cardDetails")
        }
    }

    @Test fun nothingBelowTheCardMovesOnAPhone() = steady()
    @Test @Config(qualifiers = "ru-rRU-w320dp-h720dp-xhdpi") fun nothingBelowTheCardMovesOnANarrowPhone() = steady()
    @Test @Config(qualifiers = "en-rUS-w800dp-h1120dp-mdpi") fun nothingBelowTheCardMovesOnATablet() = steady()
    @Test fun nothingBelowTheCardMovesWithLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(1.5f)
        try { steady() } finally { org.robolectric.RuntimeEnvironment.setFontScale(1f) }
    }

    private fun steady() {
        for (saved in listOf(emptyArray(), arrayOf(other), arrayOf(other, card))) {
            clear()
            install(*saved)
            launch(capture = false).use { scenario ->
                val vm = model(scenario)
                val places = linkedMapOf<String, Float>()
                fun note(state: String) {
                    drawAll()
                    val top = tag("sign.method").fetchSemanticsNode().positionInRoot.y + scrolled()
                    places["$state, ${saved.size} saved"] = top
                    if (saved.size == 1) shot("home-$state")
                }
                note("no-reader")
                remove(ReaderSlot.State.Empty); note("empty-reader")
                remove(ReaderSlot.State.PermissionRequired); note("permission")
                insert(card); note("id-card")
                insert(token); note("token")
                insert(token, token.copy(usesSignaturePin = true, sha1Hex = other.sha1Hex, der = other.der)); note("token-choice")
                if (vm.signCards.value.pages.size > 1) {
                    compose.runOnIdle { vm.selectSigningCard(vm.signCards.value.pages.last()) }
                    until("the saved card page") { vm.signCards.value.waitingForCard }
                    settle(); note("saved-card")
                }
                remove(); note("removed")
                assertEquals("$places", 1, places.values.map { Math.round(it) }.toSet().size)
            }
        }
    }

    private fun scrolled(): Float {
        var node = tag("sign.method").fetchSemanticsNode().parent
        while (node != null) {
            node.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.VerticalScrollAxisRange)?.let { return it.value() }
            node = node.parent
        }
        return 0f
    }

    private fun jpeg(color: Int) = ByteArrayOutputStream().also {
        Bitmap.createBitmap(120, 160, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }.compress(Bitmap.CompressFormat.JPEG, 100, it)
    }.toByteArray()

    private fun document() = IdentityDocument("T00000001", "POPESCU", "ION", "MDA", "MDA", "M", "900101", "330901", jpeg(Color.MAGENTA))

    /** What a finished biometric unlock leaves in memory. */
    private fun unlock(vm: MainViewModel, id: String): Boolean = MainViewModel::class.java.getDeclaredField("unlockSession")
        .apply { isAccessible = true }.get(vm).let { (it as CardUnlockSession).cache(id, document(), it.generation.value) }

    /** The portrait's own colour on the drawn face. */
    private fun showsPortrait(): Boolean {
        drawAll()
        val node = compose.onAllNodes(androidx.compose.ui.test.hasTestTag("sign.savedFace"), useUnmergedTree = true).fetchSemanticsNodes().firstOrNull() ?: return false
        return compose.runOnIdle {
            val view = (node.root as ViewRootForTest).view.rootView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            val b = node.boundsInRoot
            var found = 0
            for (x in b.left.toInt() until b.right.toInt() step 4) for (y in b.top.toInt() until b.bottom.toInt() step 4) {
                val p = bitmap.getPixel(x.coerceIn(0, bitmap.width - 1), y.coerceIn(0, bitmap.height - 1))
                if (Color.red(p) > 200 && Color.green(p) < 70 && Color.blue(p) > 200) found++
            }
            bitmap.recycle()
            found > 50
        }
    }

    @Test fun anUnlockedSavedCardShowsItsPhotoWithoutTheCardUntilTheDeviceLocks() {
        runBlocking { app.identityStore.edit { it[stringPreferencesKey(card.sha1Hex)] = "AA==" } }
        install(card)
        launch(capture = false).use { scenario ->
            val vm = model(scenario)
            awaitTag("sign.savedFace")
            until("the saved copy is known") { card.sha1Hex in vm.savedDetailIds.value }
            settle()
            assertTrue(shows(string(R.string.home_card_short_unlock)))
            assertFalse(showsPortrait())
            shot("saved-id-locked")
            assertTrue(unlock(vm, card.sha1Hex))
            until("the photo on the card face") { showsPortrait() }
            assertFalse(shows(string(R.string.home_card_short_unlock)))
            shot("saved-id-unlocked")
            app.sendBroadcast(Intent(Intent.ACTION_SCREEN_OFF))
            until("the locked face") { !showsPortrait() && shows(string(R.string.home_card_short_unlock)) }
            assertTrue(vm.unlockedDetails.value.isEmpty())
        }
    }

    @Test fun anotherCertificateNeverShowsTheUnlockedPhoto() {
        runBlocking { app.identityStore.edit { it[stringPreferencesKey(other.sha1Hex)] = "AA==" } }
        install(card)
        launch(capture = false).use { scenario ->
            val vm = model(scenario)
            awaitTag("sign.savedFace")
            assertTrue(unlock(vm, other.sha1Hex))
            settle()
            assertFalse(showsPortrait())
        }
    }

    @Test fun theFirstTapOnUnlockOpensThatCard() {
        runBlocking { app.identityStore.edit { it[stringPreferencesKey(card.sha1Hex)] = "AA==" } }
        install(card)
        launch(capture = false).use { scenario ->
            val vm = model(scenario)
            until("the saved copy is known") { card.sha1Hex in vm.savedDetailIds.value }
            settle()
            clickTag("sign.identity")
            until("the details of the tapped card") {
                compose.onAllNodes(androidx.compose.ui.test.hasText(card.commonName, substring = true) and hasAnyAncestor(isDialog()), useUnmergedTree = true)
                    .fetchSemanticsNodes().isNotEmpty()
            }
        }
    }

    @Test fun anOpenChangeFormOutlivesItsSavedRowAndPager() {
        savePin(token)
        SavedTokenIdentities(app).save(token)
        install(card)
        launch(capture = false).use { scenario ->
            insert(token)
            clickTag("sign.cardOptions")
            clickTag("token.changePin")
            awaitTag("pinChange.fingerprint")
            // Another saved card rebuilds the pager.
            assertTrue(app.container.savedCardIdentities.save(other))
            settle()
            assertTrue(showsTag("pinChange.fingerprint"))
            clickTag("settings.close")
            until("the form is closed") { !showsTag("pinChange.fingerprint") }

            navigate("settings")
            clickTag("settings.usbTokens")
            awaitTag("saved_token_${token.pinAccountId}")
            clickTag("token_change_pin_${token.pinAccountId}")
            awaitTag("pinChange.fingerprint")
            runBlocking { app.container.pinVault.delete(requireNotNull(token.pinAccountId)) }
            until("the saved row is gone") { !showsTag("saved_token_${token.pinAccountId}") }
            remove()
            assertTrue("The page owns the form", showsTag("pinChange.fingerprint"))
        }
    }

    private fun shot(name: String) {
        val path = System.getenv("MSIGN_UI_AUDIT_DIR") ?: return
        drawAll()
        val size = "${app.resources.configuration.screenWidthDp}" + if (app.resources.configuration.fontScale > 1) "-large" else ""
        compose.runOnIdle {
            val view = (compose.onAllNodes(isRoot()).fetchSemanticsNodes().last().root as ViewRootForTest).view.rootView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            File(File(path).apply { mkdirs() }, "$name-$size.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }
}
