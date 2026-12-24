package md.moldsign.app

import android.app.Instrumentation
import android.content.Intent
import android.os.Build
import androidx.lifecycle.ViewModelProvider
import kotlinx.coroutines.flow.MutableStateFlow
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.core.CertificateSummary
import md.moldsign.core.WalletState

/** Exercise the actual browser sheet with a fictional identity and no physical NFC capability. */
internal class BrowserAuthenticationUIIntegration(private val runner: Instrumentation) {
    fun run(): String {
        check(BuildConfig.DEBUG && Build.HARDWARE in setOf("ranchu", "goldfish")) { "Use a dedicated emulator" }
        val app = runner.targetContext.applicationContext as MoldSignApp
        check(!app.demoModeEnabled) { "Start from the normal app composition; the Debug intent supplies the isolated fixture" }
        val accessibility = runner.uiAutomation.serviceInfo
        accessibility.flags = accessibility.flags or android.accessibilityservice.AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
        runner.uiAutomation.serviceInfo = accessibility
        val ui = NativeJourneyDriver(runner)
        val disclosureState = FirstLaunchAutomation(runner)
        // MainActivity obtains its ViewModel before DemoMode.apply handles the intent. Start
        // with an isolated wallet so the model never binds real card storage or the emulator's
        // reader-only preference. The "one" fixture below then supplies its actual demo card.
        runner.checkedOnMain {
            app.container.showDemo(WalletState()) { checkNotNull(it.certificate) }
        }
        val previousBrowserMethod = app.container.browserNfc.enabled.value
        val activity = runner.startActivitySync(Intent(runner.targetContext, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            .putExtra("demo", "one").putExtra("demo_page", "browser").putExtra("store_capture", true)) as MainActivity
        try {
            lateinit var card: CertificateSummary
            lateinit var vm: MainViewModel
            runner.checkedOnMain {
                val container = app.container
                check(container.isDemo && !container.userDemoMode)
                card = checkNotNull(container.wallet.value.selectedCard?.certificate)
                vm = ViewModelProvider(activity)[MainViewModel::class.java]
                // The isolated demo model starts with NFC selected and no stored user records.
                // Duplicate metadata plus the active certificate must still render as one identity.
                check(vm.signingMethod.value == MainViewModel.SigningMethod.NFC) { "Expected NFC in the isolated wallet" }
                (vm.knownCards as MutableStateFlow<List<CertificateSummary>>).value = listOf(card, card)
                vm.browserNfc.choose(card)
            }
            val authentication = "browser.authentication"
            val disclosure = activity.getString(R.string.government_independence_title)
            ui.await("browser entry or first-launch notice") { ui.id(authentication) != null || ui.text(disclosure) != null }
            if (ui.text(disclosure) != null) {
                ui.clickTextAndAwait(activity.getString(R.string.government_notice_continue), "acknowledged first-launch notice") {
                    ui.id(authentication) != null
                }
            }
            ui.await("browser authentication entry") { ui.id(authentication) != null }
            ui.await("both browser destinations available") {
                ui.id("browser.embedded")?.isEnabled == true && ui.id("browser.external")?.isEnabled == true
            }
            val serial = "${activity.getString(R.string.card_serial)}: ${card.serialHex}"
            val choices = activity.getString(R.string.browser_nfc_saved_cards)
            ui.clickIdAndAwait(authentication, "known-card choices") { ui.text(choices) != null }
            ui.reveal("certificate serial number") { ui.text(serial) }
            check(ui.textCount(card.commonName) == 1) { "A certificate must appear once: ${ui.describe()}" }
            val reader = activity.getString(R.string.browser_nfc_reader)
            ui.reveal("card reader method") { ui.text(reader) }
            ui.clickTextAndAwait(reader, "reader method") {
                vm.signingMethod.value == MainViewModel.SigningMethod.Reader && ui.text(choices) == null
            }
            val close = activity.getString(R.string.action_close)
            ui.reveal("close authentication sheet") { ui.text(close) }
            ui.clickTextAndAwait(close, "closed authentication sheet") { ui.id(authentication) != null }
            check(vm.signingMethod.value == MainViewModel.SigningMethod.Reader)
            check(app.container.browserNfc.enabled.value == previousBrowserMethod) { "Demo changed the device's browser preference" }
            check(app.container.consentBroker.pending.value == null && app.container.nfc.phase.value == null)
            return "PASS: browser-authentication. One row per certificate, a serial number, method switching and sheet dismissal passed without NFC or PIN entry."
        } finally {
            runner.checkedOnMain { activity.finish() }
            runner.waitForIdleSync()
            disclosureState.restore()
        }
    }
}
