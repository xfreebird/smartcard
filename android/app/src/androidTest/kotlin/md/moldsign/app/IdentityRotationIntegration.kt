package md.moldsign.app

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.Instrumentation
import android.app.UiAutomation
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.Surface
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.compose.setContent
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.cancel
import md.moldsign.app.application.AppContainer
import md.moldsign.app.infrastructure.demo.DemoReaderGateway
import md.moldsign.app.infrastructure.demo.DemoSigningService
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.ui.MoldSignRoot
import md.moldsign.app.ui.theme.MoldSignTheme

/** A single open dialog crosses both Sign layouts. Never request NFC, USB, a PIN or a real identity. */
internal class IdentityRotationIntegration(private val runner: Instrumentation) {
    private val ui = NativeJourneyDriver(runner)
    private val automation get() = runner.uiAutomation

    fun run(): String {
        check(BuildConfig.DEBUG && Build.HARDWARE in setOf("ranchu", "goldfish"))
        val service = automation.serviceInfo
        service.flags = service.flags or AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
        automation.serviceInfo = service
        val disclosure = FirstLaunchAutomation(runner)
        try {
            exercise(view = false)
            exercise(view = true)
            return "PASS: identity-rotation. Manual entry and card preview survived both rotations."
        } finally {
            automation.setRotation(UiAutomation.ROTATION_UNFREEZE)
            disclosure.restore()
        }
    }

    private fun exercise(view: Boolean) {
        val app = runner.targetContext.applicationContext as MoldSignApp
        val container = AppContainer(app, userDemoMode = view, readerFactory = { _, _ -> DemoReaderGateway() },
            signingFactory = { DemoSigningService() })
        automation.setRotation(Surface.ROTATION_0)
        val activity = runner.startActivitySync(Intent(app, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)) as MainActivity
        lateinit var vm: MainViewModel
        try {
            runner.checkedOnMain {
                container.start()
                vm = MainViewModel(app, container = container)
                // User demo mode starts with example documents. Exercise empty Sign instead.
                if (view) vm.removeGroup()
                activity.setContent { MoldSignTheme { MoldSignRoot(vm) } }
            }
            val notice = activity.getString(R.string.government_independence_title)
            ui.await("card or notice") { ui.id("sign.identity") != null || ui.text(notice) != null }
            if (ui.text(notice) != null) ui.clickText(activity.getString(R.string.government_notice_continue))
            ui.await("card details action") { ui.id("sign.identity")?.isEnabled == true }
            ui.clickId("sign.identity")
            val title = activity.getString(if (view) R.string.card_details_title else R.string.eidui_title)
            ui.await("open dialog") { ui.text(title) != null }
            val draft = "ZZ1234567"
            if (!view) {
                val manual = activity.getString(R.string.eidui_manual)
                ui.reveal(manual) { ui.text(manual) }
                ui.clickText(manual)
                ui.reveal("document number") { ui.firstEditable() }
                check(ui.firstEditable()!!.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
                    putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, draft)
                }))
                ui.await("entered document number") { ui.text(draft) != null }
            }
            for (rotation in listOf(Surface.ROTATION_90, Surface.ROTATION_0)) {
                check(automation.setRotation(rotation))
                ui.await("display rotation") { activity.window.decorView.display?.rotation == rotation }
                automation.waitForIdle(400, 5_000)
                ui.await("same dialog after rotation") { ui.text(title) != null }
            }
            if (!view) ui.reveal("original document number") { ui.text(draft) }
            ui.clickText(activity.getString(if (view) R.string.eidui_close else R.string.action_cancel))
            ui.await("back on Sign") { ui.id("sign.identity")?.isEnabled == true }
        } finally {
            runner.checkedOnMain { activity.finish() }
            runner.waitForIdleSync()
            vm.viewModelScope.cancel()
            container.stop()
        }
    }
}
