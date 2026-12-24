package md.moldsign.app

import android.app.Activity
import android.app.Instrumentation
import android.os.Bundle

/** Dispatches native suites; fixtures and scenario behavior belong to their own providers. */
class FileProtectionInstrumentation : Instrumentation() {
    private var phase: String? = null
    private var suite: String? = null
    private var edgeCase: String = "default"

    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        phase = arguments?.getString("phase")
        suite = arguments?.getString("suite")
        edgeCase = arguments?.getString("case") ?: "default"
        start()
    }

    override fun onStart() {
        // Instrumentation can start while Application.onCreate is still building the app graph.
        waitForIdleSync()
        val result = Bundle()
        try {
            require(suite == null || suite == "journeys" || suite == "protection" || suite == "browser-locale" || suite == "bridge-name" || suite == "browser-identity" || suite == "nfc-preparation" || suite == "saved-identities" || suite == "identity-portrait" || suite == "identity-rotation" || suite == "identity-scan" || suite == "browser-authentication" || suite == "edge-to-edge") { "Unknown integration suite: $suite" }
            require(suite == null || phase == null) { "A journey suite cannot select a persistence phase" }
            val message = when {
                suite == "edge-to-edge" -> EdgeToEdgeUIIntegration(this).run(edgeCase)
                suite == "browser-authentication" -> BrowserAuthenticationUIIntegration(this).run()
                suite == "saved-identities" -> SavedIdentityRemovalIntegration(this).run()
                suite == "identity-rotation" -> IdentityRotationIntegration(this).run()
                suite == "identity-scan" -> IdentityScanIntegration(targetContext).run()
                suite == "identity-portrait" -> IdentityPortraitIntegration(targetContext).run()
                suite == "nfc-preparation" -> NfcPreparationIntegration(this).run()
                suite == "journeys" -> JourneyAutomation(this).run()
                suite == "browser-locale" -> BrowserLocaleIntegration(this).run()
                suite == "bridge-name" -> BridgeNameRouteIntegration(this).run()
                suite == "browser-identity" -> BrowserIdentityIntegration(this).run()
                phase != null -> ProtectionPersistenceIntegration(targetContext).run(requireNotNull(phase))
                else -> ProtectionStorageIntegration(targetContext).run()
            }
            result.putString("result", message)
            finish(Activity.RESULT_OK, result)
        } catch (error: Throwable) {
            result.putString("result", "FAIL: ${error.javaClass.simpleName}: ${error.message}")
            result.putString("stack", error.stackTraceToString())
            finish(Activity.RESULT_CANCELED, result)
        }
    }
}

/** Instrumentation.runOnMainSync rethrows failures on the UI looper, killing the process.
 * Propagate them on the instrumentation thread so onStart reports FAIL with the original stack. */
internal fun Instrumentation.checkedOnMain(block: () -> Unit) {
    var failure: Throwable? = null
    runOnMainSync { try { block() } catch (error: Throwable) { failure = error } }
    failure?.let { throw it }
}
