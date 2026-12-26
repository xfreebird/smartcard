package md.moldsign.app.ui

import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import md.moldsign.app.MainActivity
import md.moldsign.app.R
import md.moldsign.app.application.AppContainer
import md.moldsign.app.infrastructure.ActivityLog
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.UiMessage
import md.moldsign.app.testing.FakeDocumentAccess
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.app.testing.mainViewModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Owner rule: demo-only UI ("not a valid signature" notices, DEMO output names, fictional
 * cards) appears only while demo mode is on, never in real NFC/reader signing, results, documents,
 * settings or notifications.
 */
class DemoIsolationTest : AppUiTest() {
    private val destinations = listOf("sign", "verify", "activity", "browser", "settings")
    private val demoNotices get() = listOf(
        string(R.string.demo_mode_disclaimer), string(R.string.demo_mode_result), string(R.string.demo_card_source),
        string(R.string.demo_verify_success), string(R.string.demo_verify_description),
        string(R.string.demo_verify_sample), string(R.string.demo_verify_sample_hint),
        string(R.string.demo_browser_title), string(R.string.demo_browser_description),
        "DEMO", "NOT-SIGNED", "NOT A VALID SIGNATURE",
    )

    @Before fun mediaStore() = FakeMediaStore.install()

    private fun assertNoDemoText(where: String) {
        val screen = dump()
        demoNotices.forEach { notice -> assertFalse("$where shows demo text '$notice': $screen", screen.contains(notice)) }
    }

    @Test fun realModeShowsNoDemoNoticeOnAnyDestination() {
        assertFalse(app.demoModeEnabled)
        launch(capture = false).use {
            assertFalse(app.container.isDemo)
            destinations.forEach { navigate(it); drawAll(); assertNoDemoText(it) }
            // The settings switch that enters demo mode is the only demo entry point, and it is off.
            assertTrue(shows(string(R.string.demo_mode_title)))
            assertFalse(viewModel(it).demoMode)
        }
    }

    @Test fun builtInDemoCanInspectFictionalCardsWithoutReadingOrSavingCredentials() {
        assertTrue(app.changeDemoMode(true))
        launch(capture = false).use { scenario ->
            val model = viewModel(scenario)
            md.moldsign.app.testing.awaitReadyCard(app.container)
            navigate("settings")
            assertTrue(shows(string(R.string.demo_mode_description)))
            clickTag("card.savedPins")
            awaitTag("saved_card_${"1".repeat(40)}")
            clickTag("saved_card_${"1".repeat(40)}")
            awaitText("EA000001")
            awaitText(string(R.string.demo_card_source))
            awaitText("TEST-01")
            clickText(string(R.string.eidui_certificate_heading))
            awaitText("DEMO ONLY")
            assertFalse(showsTag("saved_card_remove"))
            assertFalse(showsTag("identity.save"))
            assertTrue(model.savedDetailIds.value.isEmpty())
            assertTrue(model.unlockedDetails.value.isEmpty())
            assertTrue(model.savedPinIds.value.isEmpty())
            clickTag("demo.identity.close")
        }
        assertTrue(app.changeDemoMode(false))
        launch(capture = false).use {
            navigate("settings")
            clickTag("card.savedPins")
            assertFalse(showsTag("saved_card_${"1".repeat(40)}"))
            assertNoDemoText("real saved cards")
        }
    }

    @Test fun demoVerificationIsClearlySimulatedAndDoesNotOpenOrValidateFiles() {
        assertTrue(app.changeDemoMode(true))
        launch(capture = false).use { scenario ->
            val vm = viewModel(scenario)
            navigate("verify")
            awaitText(string(R.string.demo_verify_sample))
            awaitText(string(R.string.demo_verify_sample_hint))
            clickTag("verify.pickFiles")
            awaitText(string(R.string.demo_verify_success))
            awaitText(string(R.string.demo_verify_description))
            assertFalse(shows(string(R.string.verdict_valid)))
            assertFalse(shows(string(R.string.verdict_valid_body)))
            assertFalse(shows(string(R.string.sig_chain)))
            assertTrue(requireNotNull(vm.verifyOutcome.value).reports.isEmpty())
            val external = android.net.Uri.parse("content://unreadable/private.pdf")
            vm.pickMultipleForVerify(listOf(external))
            assertEquals("contract.pdf", vm.verifyDoc.value?.name)
            assertTrue(requireNotNull(vm.verifyOutcome.value).simulated)
            assertTrue(kotlinx.coroutines.runBlocking { vm.inspectSavedDocument(external) }.simulated)
            assertTrue(app.container.activity.entries.value.isEmpty())
            navigate("browser")
            awaitText(string(R.string.demo_browser_title))
            awaitText(string(R.string.demo_browser_description))
            assertFalse(shows(string(R.string.browser_service_disclosure)))
            assertFalse(vm.bridgeRunning.value)
        }
    }

    @Test fun demoModeLabelsOutputsWithoutPersistentBanners() {
        assertTrue(app.changeDemoMode(true))
        launch(capture = false).use { scenario ->
            destinations.forEach { navigate(it); assertFalse("$it shows a persistent demo banner", shows(string(R.string.demo_mode_disclaimer))) }
            navigate("sign")
            val vm = viewModel(scenario)
            assertEquals(listOf("contract.pdf", "note.txt"), vm.signItems.value.map { it.doc.name })
            md.moldsign.app.testing.awaitReadyCard(app.container)
            vm.sign()
            awaitMain(30_000) { !vm.working.value && vm.signedResults.value.isNotEmpty() }
            assertTrue(vm.signedResults.value.all { (name, _) -> name.startsWith("DEMO-") && name.endsWith("-NOT-SIGNED.pdf") })
            assertTrue(app.container.activity.entries.value.all { it.subtitle == string(R.string.demo_mode_result) })
            assertEquals(R.string.demo_mode_result, (vm.message.value as? UiMessage.Saved)?.res)
            // Demo outputs stay private: nothing joins the real signed documents in Downloads/eSemnBun.
            assertTrue(FakeMediaStore.names().isEmpty())
            assertTrue(vm.signedResults.value.all { (_, uri) -> uri.authority == "${app.packageName}.protected-files" })
        }
        // Leaving demo mode leaves none of its documents, history or notices behind.
        assertTrue(app.changeDemoMode(false))
        assertFalse(app.container.isDemo)
        assertTrue(app.container.activity.entries.value.isEmpty())
        assertTrue(app.container.activity.signedDocuments.value.isEmpty())
        launch(capture = false).use {
            destinations.forEach { navigate(it); drawAll(); assertNoDemoText("after demo: $it") }
        }
    }

    @Test fun realSigningUsesRealNamesAndNotices() {
        val signing = FakeSigningService()
        val readers = FakeReaderGateway()
        val container = AppContainer(app, signingFactory = { signing }, readerFactory = { _, _ -> readers })
        val models = ViewModelStore()
        container.start()
        try {
            md.moldsign.app.testing.awaitReadyCard(container)
            val documents = FakeDocumentAccess()
            val vm = models.mainViewModel(app, documents, container)
            vm.selectSigningMethod(MainViewModel.SigningMethod.Reader)
            vm.addForSigning(listOf(documents.add("contract.pdf"), documents.add("note.txt", "note".toByteArray())))
            awaitMain { vm.signItems.value.size == 2 }
            vm.sign()
            awaitMain(30_000) { !vm.working.value && vm.signedResults.value.size == 2 }

            assertEquals(listOf("contract-semnat.pdf", "note-semnat.xml"), vm.signedResults.value.map { it.first })
            assertEquals(listOf("contract-semnat.pdf", "note-semnat.xml"), FakeMediaStore.names())
            assertTrue(FakeMediaStore.items.values.all { !it.pending && it.relativePath == "Download/eSemnBun" })
            val subtitles = container.activity.entries.value.map { it.subtitle }.toSet()
            assertEquals(setOf(string(R.string.activity_signed, "PAdES-T"), string(R.string.activity_signed, "XAdES-T")), subtitles)
            val saved = vm.message.value as UiMessage.Saved
            assertEquals(R.string.signed_saved, saved.res)
            assertNotNull(saved.uri)
            val visible = (vm.signedResults.value.map { it.first } + container.activity.entries.value.flatMap { listOf(it.title, it.subtitle) })
            visible.forEach { text -> demoNotices.forEach { assertFalse("'$text' contains '$it'", text.contains(it)) } }
            assertFalse(container.isDemo)
        } finally {
            models.clear()
            container.stop()
        }
    }

    @Test fun screenshotFixturesNeverReplaceThePersistedHistory() {
        val real = ActivityLog(app, app.container.scope)
        real.browser("msign.gov.md", ok = true, subtitle = "real request")
        launch("cards", "activity").use {
            // The fixture is on screen for this process only.
            assertTrue(app.container.activity.entries.value.any { it.title == "contract-semnat.pdf" })
        }
        val reloaded = ActivityLog(app, app.container.scope)
        assertEquals(listOf("real request"), reloaded.entries.value.map { it.subtitle })
        assertTrue(reloaded.signedDocuments.value.isEmpty())
    }

    private fun viewModel(scenario: androidx.test.core.app.ActivityScenario<MainActivity>): MainViewModel {
        var vm: MainViewModel? = null
        scenario.onActivity { vm = ViewModelProvider(it)[MainViewModel::class.java] }
        return requireNotNull(vm)
    }
}
