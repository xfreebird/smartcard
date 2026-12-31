package md.moldsign.app.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ActivityScenario
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import md.moldsign.app.MainActivity
import md.moldsign.app.R
import md.moldsign.app.nfc.FakeIsoDep
import md.moldsign.app.nfc.FakeNfcRadio
import md.moldsign.app.nfc.FakeTag
import md.moldsign.app.nfc.NfcSigningController
import md.moldsign.app.application.AppContainer
import md.moldsign.app.phonesigner.ComputerSide
import md.moldsign.app.phonesigner.FakeRadio
import md.moldsign.app.phonesigner.PhoneSignerAvailability
import md.moldsign.app.phonesigner.PhoneSignerKeyStore
import md.moldsign.app.phonesigner.TestCardReader
import md.moldsign.app.phonesigner.TestSeal
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.core.DigestInfo
import md.moldsign.core.TestEidCard
import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import md.moldsign.core.phonesigner.PhoneSignerFailure
import md.moldsign.core.phonesigner.PhoneSignerFailureCode
import md.moldsign.core.phonesigner.PhoneSignerMessage
import md.moldsign.core.phonesigner.PhoneSignerSignRequest
import md.moldsign.core.phonesigner.TestComputer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import java.io.File
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

/**
 * "Sign on a computer" on screen, in the real (non-demo) app with a computer that follows the contract on the other
 * end of an in-memory link: connecting from a scanned code to the typed digits, the Bluetooth and camera
 * explanations before each system question, and a computer's request through the PIN sheet.
 */
class ComputerSigningUiTest : AppUiTest() {
    private val card = TestEidCard("Ana Semnatar")
    private val reader = TestCardReader(card)
    private val office = TestComputer("Birou")
    private val store by lazy { PhoneSignerKeyStore(File(app.noBackupFilesDir, "phone-signer-ui").apply { deleteRecursively() }, TestSeal()) }
    @Volatile private var radio: FakeRadio? = null
    @Volatile private var bluetooth = PhoneSignerAvailability.Ready

    /**
     * The real app without a radio. [paired]: the phone already knows the computer, as the app reads its list of
     * computers when it starts.
     */
    private fun install(paired: Boolean = false, nfc: FakeNfcRadio? = null, signing: md.moldsign.core.SigningService = reader) {
        org.robolectric.shadows.ShadowNfcAdapter.setNfcHardwareExists(false)
        FakeMediaStore.install()
        if (paired) { store.identity(); store.save(listOf(office.peer(pairedAt = 1_700_000_000_000))) }
        installContainer(AppContainer(app, signingFactory = { signing }, readerFactory = { _, _ -> FakeReaderGateway() },
            nfcFactory = { if (nfc == null) NfcSigningController(it) else NfcSigningController(nfc, it) },
            phoneSignerStore = { store },
            phoneSignerRadio = { { availability, accepted -> FakeRadio(availability, accepted).also { it.state = bluetooth; radio = it } } }))
    }

    private fun allowBluetooth() = shadowOf(app).grantPermissions(Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT)

    /** The computer's part runs on its own thread; the screen keeps drawing meanwhile. */
    private fun <T> later(block: suspend () -> T): (String) -> T {
        val done = AtomicReference<Result<T>?>()
        thread { done.set(runCatching { runBlocking { withTimeout(60_000) { block() } } }) }
        return { what -> until(what) { done.get() != null }; done.get()!!.getOrThrow() }
    }

    private fun <T> computer(what: String, block: suspend () -> T): T = later(block)(what)

    private fun openPage() {
        navigate("settings")
        clickTag("settings.computer")
        awaitTag("computer.screen")
    }

    @Test fun computerReadOpensAddCardBeforePairingAndWaitsForAnExplicitRead() {
        val nfc = FakeNfcRadio()
        install(nfc = nfc)
        launch(capture = false).use {
            openPage()
            clickTag("computer.readCard")
            awaitTag("identity.manual")
            assertTrue(showsTag("identity.camera"))
            assertTrue(showsTag("identity.choose"))
            clickTag("identity.manual")
            awaitTag("identity.read")
            assertTrue(shows(string(R.string.eidui_entry_nfc)))
            assertFalse(showsTag("identity.save"))
            assertFalse("enable" in nfc.calls)
            tag("identity.input.1").performTextReplacement("AA1111111")
            tag("identity.input.2").performTextReplacement("01031999")
            tag("identity.input.3").performTextReplacement("01092033")
            nfc.cardOnEnable = FakeTag("lost", FakeIsoDep { throw java.io.IOException("lost") })
            clickTag("identity.read")
            awaitText(string(R.string.eidui_nfc_lost))
            assertTrue(showsTag("identity.read"))
            assertTrue(app.container.savedCardIdentities.read().isEmpty())
            clickText(string(R.string.action_cancel))
            until("return to the computer screen") { !showsTag("identity.read") && showsTag("computer.readCard") }
            assertTrue(shows(string(R.string.computer_card_none)))
            assertEquals(0, card.pinAttempts)
        }
    }

    @Test fun computerReadWithAConnectedReaderOpensTheSameForm() {
        install(paired = true)
        launch(capture = false).use {
            openPage()
            clickTag("computer.readCard")
            awaitTag("identity.manual")
            clickTag("identity.manual")
            awaitTag("identity.read")
            assertTrue(shows(string(R.string.eidui_entry_reader)))
            assertFalse(showsTag("pin.field"))
            assertEquals(0, card.pinAttempts)
        }
    }

    /** Answers the system's permission question the screen just asked. */
    private fun answerSystemQuestion(scenario: ActivityScenario<MainActivity>, allow: Boolean): List<String> {
        var asked = emptyList<String>()
        scenario.onActivity { activity ->
            val request = shadowOf(activity).lastRequestedPermission
            asked = request.requestedPermissions.toList()
            if (allow) shadowOf(app).grantPermissions(*request.requestedPermissions)
            activity.onRequestPermissionsResult(request.requestCode, request.requestedPermissions,
                IntArray(request.requestedPermissions.size) { if (allow) PackageManager.PERMISSION_GRANTED else PackageManager.PERMISSION_DENIED })
        }
        settle()
        return asked
    }

    @Test fun aScannedCodeConnectsAComputerAfterItsDigitsAreTyped() {
        install()
        allowBluetooth()
        val pairing = office.pairing()
        // The phone's Camera opened the code: the app starts with the link.
        launch(capture = false) { action = Intent.ACTION_VIEW; data = Uri.parse(pairing.url) }.use {
            awaitTag("pairing.sheet")
            assertTrue(shows(string(R.string.computer_pair_title, "Birou")))
            assertTrue(shows(string(R.string.computer_pair_warning)))
            drawAll()
            assertNull(radio)
            clickTag("pairing.connect")
            until("the phone looking for the computer") { shows(string(R.string.computer_pair_waiting_title)) && radio?.started == true }
            drawAll()

            val (answer, side) = computer("the computer's handshake") {
                val link = radio!!.connect()
                link.send(pairing.offer)
                val answer = pairing.finish(link.receive())
                val side = ComputerSide(link, answer.channel)
                side.send(PhoneSignerMessage.Pair("Birou"))
                answer to side
            }
            until("the six boxes") { showsTag("pairing.code") }
            assertTrue(shows(string(R.string.computer_pair_code_title, "Birou")))
            drawAll()

            // A wrong code: the computer says how many tries are left.
            val wrong = if (answer.code == "000000") "000001" else "000000"
            tag("pairing.code").performTextReplacement(wrong)
            assertEquals(wrong, (computer("the typed code") { side.next() } as PhoneSignerMessage.PairingCode).code)
            computer("the refusal") { side.send(PhoneSignerMessage.Failure("pair", PhoneSignerFailure(PhoneSignerFailureCode.WrongCode, 2))) }
            until("the remaining tries") { showsTag("pairing.wrong") }
            assertTrue(shows(string(R.string.computer_pair_code_wrong, 2)))
            drawAll()

            tag("pairing.code").performTextReplacement(answer.code)
            computer("the confirmation") {
                assertEquals(answer.code, (side.next() as PhoneSignerMessage.PairingCode).code)
                side.send(PhoneSignerMessage.Paired(pairing.nonce))
                side.next()
            }
            until("the connected sheet") { shows(string(R.string.computer_pair_done_body)) }
            assertTrue(shows(string(R.string.computer_status_connected, "Birou")))
            drawAll()
            clickTag("pairing.close")
            until("the sheet closing") { !showsTag("pairing.sheet") }
            assertEquals(listOf("Birou"), store.peers.map { it.name })

            // The page lists the computer; once it says hello it is shown as connected.
            openPage()
            assertTrue(showsTag("computer.status"))
            assertTrue(shows(string(R.string.computer_status_ready)))
            assertTrue(shows("Birou"))
            computer("the computer's hello") { side.send(PhoneSignerMessage.Hello("Birou", 1)); side.next() }
            until("the connected status") { shows(string(R.string.computer_status_connected, "Birou")) && shows(string(R.string.computer_connected_badge)) }
            drawAll()

            // Forgetting it asks first, then ends its link and brings the three steps back.
            clickTag("computer.forget.0")
            assertTrue(shows(string(R.string.computer_forget_title, "Birou")))
            drawAll()
            clickText(string(R.string.action_cancel))
            assertEquals(1, store.peers.size)
            clickTag("computer.forget.0")
            clickTag("computer.forget.confirm")
            until("the empty page") { !showsTag("computer.status") && shows(string(R.string.computer_step_scan)) }
            assertTrue(store.peers.isEmpty())
            assertFalse(radio!!.started)
        }
    }

    @Test fun theOwnerCanDeclineOrLoseTheConnection() {
        install()
        allowBluetooth()
        launch(capture = false).use { scenario ->
            // "Not now" on a scanned code.
            scenario.onActivity { assertTrue(androidx.lifecycle.ViewModelProvider(it)[md.moldsign.app.presentation.MainViewModel::class.java].receivePairingLink(office.pairing().url)) }
            awaitTag("pairing.sheet")
            clickTag("pairing.close")
            until("the sheet closing") { !showsTag("pairing.sheet") }
            assertNull(radio)

            // A damaged code says so.
            scenario.onActivity { app.container.phoneSigner.receive("esemnbun://pair?v=1&k=AAAA&s=AAAA&n=x") }
            until("the failure") { shows(string(R.string.computer_pair_failed_title)) }
            drawAll()
            clickTag("pairing.close")

            // The computer goes away while the owner types.
            val pairing = office.pairing()
            scenario.onActivity { app.container.phoneSigner.receive(pairing.url) }
            awaitTag("pairing.connect")
            clickTag("pairing.connect")
            until("the radio") { radio?.started == true }
            val side = computer("the computer's handshake") {
                val link = radio!!.connect()
                link.send(pairing.offer)
                ComputerSide(link, pairing.finish(link.receive()).channel).also { it.send(PhoneSignerMessage.Pair("Birou")) }
            }
            until("the six boxes") { showsTag("pairing.code") }
            side.link.close()
            until("the failure") { shows(string(R.string.computer_pair_failed_body)) }
            clickTag("pairing.close")
            until("the sheet closing") { !showsTag("pairing.sheet") }
            assertTrue(store.peers.isEmpty())
        }
    }

    @Test fun bluetoothIsExplainedBeforeTheSystemAsks() {
        install()
        // A code was scanned on a phone that has not allowed "Nearby devices" yet.
        val pairing = office.pairing()
        launch(capture = false) { action = Intent.ACTION_VIEW; data = Uri.parse(pairing.url) }.use { scenario ->
            awaitTag("pairing.sheet")
            assertTrue(shows(string(R.string.computer_bluetooth_permission_hint)))
            drawAll()
            clickTag("pairing.connect")
            val asked = answerSystemQuestion(scenario, allow = false)
            assertEquals(setOf(Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT), asked.toSet())
            // Refused: nothing starts, and the way to the app's settings is offered.
            until("the refusal") { shows(string(R.string.computer_bluetooth_denied_hint)) }
            assertNull(radio)
            drawAll()
            clickText(string(R.string.computer_open_settings))
            assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, shadowOf(app).nextStartedActivity.action)
            clickTag("pairing.close")
        }
    }

    @Test fun thePageSaysWhyAComputerCannotReachThePhone() {
        bluetooth = PhoneSignerAvailability.NeedsPermission
        install(paired = true)
        launch(capture = false).use { scenario ->
            openPage()
            until("the permission note") { shows(string(R.string.computer_bluetooth_permission)) }
            assertTrue(shows(string(R.string.computer_bluetooth_permission_hint)))
            assertTrue(shows(string(R.string.computer_paired_on, java.text.DateFormat.getDateInstance(java.text.DateFormat.MEDIUM).format(java.util.Date(1_700_000_000_000)))))
            drawAll()
            // Allowed in the system's question: the phone starts listening.
            clickTag("computer.allowBluetooth")
            bluetooth = PhoneSignerAvailability.Ready
            radio!!.state = PhoneSignerAvailability.Ready
            answerSystemQuestion(scenario, allow = true)
            until("listening") { shows(string(R.string.computer_status_ready)) && radio!!.started }
            drawAll()

            // Bluetooth switched off, then a phone without it.
            radio!!.state = PhoneSignerAvailability.Off
            scenario.onActivity { app.container.phoneSigner.bluetoothChanged() }
            until("the Bluetooth note") { shows(string(R.string.computer_bluetooth_off)) }
            drawAll()
            clickText(string(R.string.computer_open_settings))
            assertEquals(Settings.ACTION_BLUETOOTH_SETTINGS, shadowOf(app).nextStartedActivity.action)
            radio!!.state = PhoneSignerAvailability.Unsupported
            scenario.onActivity { app.container.phoneSigner.bluetoothChanged() }
            until("the unsupported note") { shows(string(R.string.computer_bluetooth_unsupported)) }
            drawAll()
        }
    }

    @Test fun refusingBluetoothOnThePageOffersTheSettings() {
        bluetooth = PhoneSignerAvailability.NeedsPermission
        install(paired = true)
        launch(capture = false).use { scenario ->
            openPage()
            until("the permission note") { showsTag("computer.allowBluetooth") }
            clickTag("computer.allowBluetooth")
            answerSystemQuestion(scenario, allow = false)
            until("the refusal") { shows(string(R.string.computer_bluetooth_denied_hint)) }
            assertFalse(showsTag("computer.allowBluetooth"))
            clickText(string(R.string.computer_open_settings))
            assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, shadowOf(app).nextStartedActivity.action)
        }
    }

    @Test fun theScannerExplainsTheCameraAndCopesWithoutOne() {
        install()
        launch(capture = false).use { scenario ->
            openPage()
            // Nothing paired: the three steps, no status line, the card that would sign.
            assertFalse(showsTag("computer.status"))
            assertTrue(shows(string(R.string.computer_step_open)))
            until("the card in the reader") { shows("Ana Semnatar") }
            drawAll()

            // A phone without a camera: the phone's own Camera app is not there either; the page says so.
            clickTag("computer.connect")
            awaitTag("scanner.screen")
            assertTrue(showsTag("scanner.unavailable"))
            drawAll()
            clickTag("scanner.close")
            until("the scanner closing") { !showsTag("scanner.screen") }

            // With a camera: why it is needed, then the system's question; refused, the settings are offered.
            shadowOf(app.packageManager).setSystemFeature(PackageManager.FEATURE_CAMERA_ANY, true)
            clickTag("computer.connect")
            awaitTag("scanner.allow")
            assertTrue(shows(string(R.string.computer_scan_camera_hint)))
            drawAll()
            clickTag("scanner.allow")
            assertEquals(listOf(Manifest.permission.CAMERA), answerSystemQuestion(scenario, allow = false))
            until("the refusal") { shows(string(R.string.computer_scan_camera_denied)) }
            drawAll()
            clickText(string(R.string.computer_open_settings))
            assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, shadowOf(app).nextStartedActivity.action)
            clickTag("scanner.close")
            until("the scanner closing") { !showsTag("scanner.screen") }
        }
    }

    @Test fun aComputersRequestIsShownTypedAndSigned() {
        install(paired = true)
        allowBluetooth()
        launch(capture = false).use {
            until("the card and the radio") { app.container.status.value.wallet.selectedCard?.certificate != null && radio?.started == true }
            val (side, identity) = computer("the session") { radio!!.session(office, requireNotNull(store.identity()).publicKey) }
            assertArrayEquals(card.certificate, identity.certificate)

            val request = PhoneSignerSignRequest("1", "batch", 0, listOf("contract.pdf"), null,
                PhoneSignerDigestPolicy.certificateHash(card.certificate), DigestInfo.sha256("contract".toByteArray()))
            val answer = later { side.send(PhoneSignerMessage.Sign(request)); side.answer() }
            // The app's own sheet names the computer, document and exact card; no inferred document format.
            until("the PIN sheet") { app.container.consentBroker.pending.value != null && showsTag("pin.field") }
            settle()
            assertTrue(dump(), shows("Birou"))
            assertTrue(shows("contract.pdf"))
            assertTrue(shows("Ana Semnatar"))
            drawAll()
            tag("pin.field").performTextReplacement(card.pin)
            settle()
            clickTag("pin.confirm")
            val signed = answer("the signature") as PhoneSignerMessage.Signature
            assertTrue(PhoneSignerDigestPolicy.verify(signed.signature, request.digestInfo, card.certificate))
            until("the sheet closing") { !showsTag("pin.field") }

            // The phone's history shows what was signed and for whom.
            navigate("activity")
            clickTag("documents.historyTab")
            until("the history entry") { shows("contract.pdf") && shows(string(R.string.computer_activity_signed, "Birou")) }
            drawAll()
        }
    }

    @Test fun demoModeShowsThePageButConnectsNothing() {
        install()
        launch("cards", "settings").use {
            clickTag("settings.computer")
            awaitTag("computer.screen")
            assertTrue(shows(string(R.string.computer_intro_title)))
            assertTrue(shows(string(R.string.computer_card_none)))
            tag("computer.connect").assertIsNotEnabled()
            drawAll()
            assertNull(radio)
        }
    }

    @Test fun aConnectedTokenIsAChoiceAsClearAsACard() {
        val token = md.moldsign.app.testing.FakeSigningService.withSigningCertificate()
        token.certificate = token.certificate.copy(isIDPrime = true)
        install(paired = true, signing = token)
        app.container.nativeTokensEnabled = true
        launch(capture = false).use {
            openPage()
            awaitTag("computer.choice.0")
            assertTrue(shows(string(R.string.computer_choice_token)))
            assertTrue(shows("SafeNet"))
            assertTrue(shows(string(R.string.computer_ready)))
            assertFalse(shows(string(R.string.computer_card_none)))
            tag("computer.choice.0").assertIsSelected()
            assertFalse(showsTag("pin.field"))
        }
    }
}
