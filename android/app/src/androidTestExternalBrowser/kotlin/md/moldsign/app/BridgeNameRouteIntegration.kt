package md.moldsign.app

import android.app.Instrumentation

/** The AppGallery edition has no in-app browser, so there is no page to give the relay to. */
internal class BridgeNameRouteIntegration(@Suppress("UNUSED_PARAMETER") runner: Instrumentation) {
    fun run(): String = error("The AppGallery edition has no in-app browser")
}
