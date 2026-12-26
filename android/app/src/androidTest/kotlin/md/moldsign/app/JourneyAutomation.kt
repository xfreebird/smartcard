package md.moldsign.app

import android.app.Instrumentation
import android.content.Intent
import android.os.Build
import md.moldsign.app.application.AppContainer
import md.moldsign.app.application.DocumentOutputStore
import md.moldsign.app.application.SignDocuments
import md.moldsign.app.infrastructure.demo.DemoDataProvider
import md.moldsign.core.Consent
import md.moldsign.core.ConsentResult

/** Native accessibility interactions. Run only on a dedicated emulator, never a working phone. */
internal class JourneyAutomation(private val runner: Instrumentation) {
    private val ui = NativeJourneyDriver(runner)
    fun run(): String {
        check(Build.FINGERPRINT.contains("generic") || Build.MODEL.contains("sdk", true) || Build.HARDWARE in listOf("ranchu", "goldfish")) {
            "A dedicated emulator is required"
        }
        check(BuildConfig.DEBUG) { "Debug build required" }
        val accessibility = runner.uiAutomation.serviceInfo
        accessibility.flags = accessibility.flags or android.accessibilityservice.AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
        runner.uiAutomation.serviceInfo = accessibility
        val app = runner.targetContext.applicationContext as MoldSignApp
        val originalDemo = app.demoModeEnabled
        val results = mutableListOf<String>()
        val firstLaunch = FirstLaunchAutomation(runner)
        runner.checkedOnMain { check(app.changeDemoMode(true)) }
        try {
            results += firstLaunch.run()
            for ((scenario, verdict) in listOf(
                "verify-valid" to R.string.verdict_valid,
                "verify-invalid" to R.string.verdict_invalid,
                "verify-unconfirmed" to R.string.verdict_unconfirmed,
                "verify-none" to R.string.verdict_none,
                "verify-xml-missing" to R.string.verdict_unconfirmed,
                "verify-xml-complete" to R.string.verdict_valid,
            )) {
                val activity = runner.startActivitySync(Intent(runner.targetContext, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                    .putExtra("demo", scenario).putExtra("demo_page", "verify").putExtra("store_capture", true))
                try {
                    val title = activity.getString(verdict)
                    ui.await(title) { ui.text(title) != null }
                    val clear = activity.getString(R.string.clear_results)
                    ui.await("navigation-bar clear action") { ui.id("verify.clearResults") != null }
                    val actionBounds = android.graphics.Rect().also { ui.id("verify.clearResults")!!.getBoundsInScreen(it) }
                    // The navigation rail can repeat the title, including in translated layouts.
                    // Measure the toolbar title itself rather than the first matching label.
                    val titleBounds = android.graphics.Rect().also { ui.id("navigation.title")!!.getBoundsInScreen(it) }
                    check(kotlin.math.abs(actionBounds.centerY() - titleBounds.centerY()) <= 24 * activity.resources.displayMetrics.density) {
                        "Clear results must be beside the navigation-bar title: action=$actionBounds title=$titleBounds"
                    }
                    // These scenarios run in user demo mode. Clearing a fixture must return
                    // to the sample action, never to the system document picker.
                    ui.clickIdAndAwait("verify.clearResults", "cleared verdict and available sample preview") {
                        ui.text(title) == null && ui.text(clear) == null &&
                            ui.id("verify.pickFiles")?.isEnabled == true &&
                            ui.text(activity.getString(R.string.demo_verify_sample)) != null &&
                            ui.text(activity.getString(R.string.demo_verify_sample_hint)) != null
                    }
                    check(ui.text(activity.getString(R.string.action_choose_document)) == null)
                    if (scenario == "verify-valid") {
                        ui.clickIdAndAwait("verify.pickFiles", "simulated verification without a trust verdict") {
                            ui.text(activity.getString(R.string.demo_verify_success)) != null &&
                                ui.text(activity.getString(R.string.demo_verify_description)) != null &&
                                ui.text(title) == null && ui.text(activity.getString(R.string.verdict_valid_body)) == null
                        }
                    }
                    results += "$scenario:pass"
                } finally {
                    runner.checkedOnMain { activity.finish() }
                    runner.waitForIdleSync()
                }
            }
            for ((scenario, expected) in listOf(
                "noreader" to R.string.wallet_connect_title,
                "empty" to R.string.wallet_insert_title,
                "reading" to R.string.wallet_reading_description,
                "permission" to R.string.usb_permission_title,
            )) {
                val activity = runner.startActivitySync(Intent(runner.targetContext, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                    .putExtra("demo", scenario).putExtra("demo_page", "sign").putExtra("store_capture", true))
                try {
                    ui.clickIdAndAwait("sign.method", "Signing method menu") { ui.text(activity.getString(R.string.guided_reader)) != null }
                    val readerState = if (scenario == "reading") {
                        val card = app.container.status.value.wallet.cards.single()
                        check(card.isReading)
                        activity.getString(expected, card.readerName, 1, 1)
                    } else activity.getString(expected)
                    ui.clickTextAndAwait(activity.getString(R.string.guided_reader), "reader state $scenario") {
                        ui.id("reader.cards") != null && ui.text(readerState) != null
                    }
                    if (scenario == "reading") {
                        // The card is still being read. Neither signing nor opening details is available yet.
                        check(ui.text(readerState)?.isClickable == false)
                        check(ui.id("sign.identity") == null)
                    }
                    check(app.container.consentBroker.pending.value == null)
                    check(!app.container.signingService.progress.value.toString().contains("Signing"))
                    results += "$scenario:pass"
                } finally { runner.checkedOnMain { activity.finish() }; runner.waitForIdleSync() }
            }
            val activity = runner.startActivitySync(Intent(runner.targetContext, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                .putExtra("demo", "results").putExtra("demo_page", "sign").putExtra("store_capture", true))
            try {
                val clear = activity.getString(R.string.results_clear)
                ui.clickTextAndAwait(clear, "hidden completed results") { ui.text(clear) == null }
                check(app.container.consentBroker.pending.value == null)
                results += "hide-signing-results:pass"
            } finally { runner.checkedOnMain { activity.finish() }; runner.waitForIdleSync() }
            verifyDemoWorkflow(app)
            results += "demo-sign-storage-integration:pass"
            results += SigningWorkflowIntegration.run()
            results += ProtectionWorkflowIntegration.run()
            results += DocumentImportIntegration.run()
            results += MockWorkflowAutomation(runner, app).run()
        } finally {
            try { firstLaunch.restore() }
            finally { runner.checkedOnMain { check(app.changeDemoMode(originalDemo)) } }
        }
        return results.joinToString("\n")
    }

    private fun verifyDemoWorkflow(app: MoldSignApp) {
        val container = AppContainer(app, userDemoMode = true)
        val data = DemoDataProvider()
        val outputs = mutableListOf<ByteArray>()
        val events = mutableListOf<SignDocuments.Event>()
        val workflow = SignDocuments(container.signingService, data, DocumentOutputStore { _, _, bytes ->
            outputs += bytes.copyOf()
            android.net.Uri.parse("demo://output/${outputs.size}")
        })
        try {
            workflow.execute(data.inputs().map { md.moldsign.app.application.SignItem(it) }, "preview-1", "fixture",
                Consent { error("Demo must never ask for a PIN") }, events::add)
            check(outputs.size == 2)
            check(events.count { it is SignDocuments.Event.Saved } == 2)
            check(events.none { it is SignDocuments.Event.Failed })
            check(outputs.all { String(it).contains("DEMO ONLY - NOT SIGNED") })
            check(!container.busy.value)
        } finally { container.stop() }
    }

}
