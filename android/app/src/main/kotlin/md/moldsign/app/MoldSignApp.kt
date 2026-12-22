package md.moldsign.app

import md.moldsign.app.application.AppContainer

import android.app.Application
import android.content.Context
import android.content.Intent
import md.moldsign.app.bridge.BridgeService
import md.moldsign.app.infrastructure.LeftoverBrowserData
import md.moldsign.app.ui.screens.embeddedBrowser
import kotlin.concurrent.thread

/** Android composition root; feature coordination lives in application/AppContainer. */
class MoldSignApp : Application() {
    lateinit var container: AppContainer
        private set
    val demoModeEnabled: Boolean get() = getSharedPreferences("settings", Context.MODE_PRIVATE).getBoolean("demo_mode", false)

    fun changeDemoMode(enabled: Boolean): Boolean {
        if (container.busy.value || container.consentBroker.pending.value != null || container.stampBroker.pending.value != null) return false
        if (!getSharedPreferences("settings", Context.MODE_PRIVATE).edit().putBoolean("demo_mode", enabled).commit()) return false
        stopService(Intent(this, BridgeService::class.java))
        container.stop()
        container = AppContainer(this, userDemoMode = enabled)
        container.start()
        return true
    }

    /** Instrumentation replaces the entire graph before launching a fresh activity. Release always rejects it. */
    internal fun installTestContainer(replacement: AppContainer) {
        check(BuildConfig.DEBUG && replacement.userDemoMode)
        check(!container.busy.value && container.consentBroker.pending.value == null && container.stampBroker.pending.value == null)
        stopService(Intent(this, BridgeService::class.java))
        container.stop()
        container = replacement
        container.start()
    }

    /**
     * The AppGallery edition has no in-app browser (D-20): what the browser of an earlier build stored is removed
     * at every start, off the main thread (D-21). The standard edition keeps its browser's data.
     */
    internal fun removeLeftoverBrowserData(): Thread? =
        if (embeddedBrowser == null) thread(name = "leftover-browser-data") { LeftoverBrowserData.remove(this) } else null

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this, userDemoMode = demoModeEnabled)
        // Before the readers are watched: a log left on also holds this start's first card events.
        container.diagnostics.startIfWanted()
        container.start()
        removeLeftoverBrowserData()
    }
}
