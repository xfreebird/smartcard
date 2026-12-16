package md.moldsign.app

import android.app.Instrumentation

/** The AppGallery edition has no in-app browser, so its locale script has nothing to run in. */
internal class BrowserLocaleIntegration(@Suppress("UNUSED_PARAMETER") runner: Instrumentation) {
    fun run(): String = error("The AppGallery edition has no in-app browser")
}
