package md.moldsign.app

import md.moldsign.app.application.AppContainer
import md.moldsign.app.presentation.MainViewModel

import android.content.Intent

/** Release builds have no demo mode: the fake cards live only in the debug source set (src/debug). */
internal object DemoMode {
    const val supportsResultPreview = false
    const val stampPreview = false
    const val showsRememberPin = false
    @Suppress("UNUSED_PARAMETER")
    fun screenshotCapture(intent: Intent?): Boolean = false
    /** Fictional signatures and the scanner's still picture exist only in the debug source set. */
    @Suppress("UNUSED_PARAMETER")
    fun signatureReports(name: String): List<md.moldsign.core.ValidationReport>? = null
    fun scannerStill(): android.graphics.Bitmap? = null
    @Suppress("UNUSED_PARAMETER")
    fun apply(container: AppContainer, intent: Intent?, viewModel: MainViewModel) = Unit
}
