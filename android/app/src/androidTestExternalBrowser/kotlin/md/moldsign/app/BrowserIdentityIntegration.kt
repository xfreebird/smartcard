package md.moldsign.app

import android.app.Instrumentation

/** The AppGallery edition has no in-app browser, so it has no desktop mode to check. */
internal class BrowserIdentityIntegration(@Suppress("UNUSED_PARAMETER") runner: Instrumentation) {
    fun run(): String = error("The AppGallery edition has no in-app browser")
}
